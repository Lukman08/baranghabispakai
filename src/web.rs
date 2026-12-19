use axum::{
    body::Bytes,
    extract::{ConnectInfo, DefaultBodyLimit, Path as AxumPath, Query, Request, State},
    http::{header, HeaderMap, HeaderValue, Method, StatusCode},
    middleware::{self, Next},
    response::{IntoResponse, Response},
    routing::{delete, get, post},
    Router,
};
use chrono::Local;
use serde::Deserialize;
use std::collections::HashMap;
use std::fs;
use std::net::SocketAddr;
use std::path::Path;
use std::sync::Arc;
use std::time::Duration;

use crate::config::Config;
use crate::model::{is_valid_record_id, resolve_month_number, validate_and_convert, SaveConsumablePayload};
use crate::security::{
    constant_time_eq, create_backup, get_challenge_params, hmac_sha256_hex_from_key_bytes,
    list_backups, random_hex, sha256_hex, verify_database_integrity, AuditLogger, AuthState,
    SessionInfo,
};
use crate::storage::{
    compress_brotli, compress_gzip, file_mtime_nanos, parse_import_bytes, ConsumablesCacheEntry,
    CsvRepository,
};

#[derive(Clone)]
pub struct CachedAsset {
    pub content_type: &'static str,
    pub raw: Bytes,
    pub gzip: Option<Bytes>,
    pub brotli: Option<Bytes>,
    pub etag: HeaderValue,
    pub is_protected: bool,
}

pub struct AppState {
    pub cfg: Config,
    pub port: u16,
    pub auth: AuthState,
    pub audit: AuditLogger,
    pub repo: CsvRepository,
    login_html: String,
    index_html: String,
    assets: HashMap<String, CachedAsset>,
}

impl AppState {
    pub fn build(cfg: Config, port: u16) -> Result<Arc<Self>, String> {
        let web_dir = cfg.root_path.join("web");
        let login_html = fs::read_to_string(web_dir.join("login.html"))
            .map_err(|e| format!("Gagal memuat web/login.html: {}", e))?;
        let index_html = fs::read_to_string(web_dir.join("index.html"))
            .map_err(|e| format!("Gagal memuat web/index.html: {}", e))?;

        let canonical_web = fs::canonicalize(&web_dir)
            .map_err(|e| format!("Folder web/ tidak ditemukan: {}", e))?;
        let mut assets = HashMap::new();
        for &rel in &cfg.public_assets {
            assets.insert(rel.to_string(), load_asset(&canonical_web, rel, false)?);
        }
        for &rel in &cfg.protected_assets {
            assets.insert(rel.to_string(), load_asset(&canonical_web, rel, true)?);
        }

        let auth = AuthState::new(&cfg);
        let audit = AuditLogger::new(&cfg);
        let repo = CsvRepository::new(&cfg)?;

        Ok(Arc::new(Self {
            cfg,
            port,
            auth,
            audit,
            repo,
            login_html,
            index_html,
            assets,
        }))
    }

    fn render_html(&self, is_login: bool, nonce: &str, csrf_token: &str) -> String {
        let tpl = if is_login {
            &self.login_html
        } else {
            &self.index_html
        };
        let port_s = self.port.to_string();
        tpl.replace("{{CSP_NONCE}}", nonce)
            .replace("{{CSRF_TOKEN}}", csrf_token)
            .replace("{{APP_NAME}}", &self.cfg.app_name)
            .replace("{{APP_VERSION}}", &self.cfg.version)
            .replace("{{APP_PORT}}", &port_s)
    }
}

fn load_asset(canonical_web: &Path, rel: &str, is_protected: bool) -> Result<CachedAsset, String> {
    let full = canonical_web.join(rel.replace('/', std::path::MAIN_SEPARATOR_STR));
    let canonical = fs::canonicalize(&full)
        .map_err(|e| format!("Aset web/{} tidak ditemukan: {}", rel, e))?;
    if !canonical.starts_with(canonical_web) {
        return Err(format!("Path traversal ditolak untuk aset: {}", rel));
    }
    let bytes = fs::read(&canonical).map_err(|e| format!("Gagal membaca web/{}: {}", rel, e))?;
    let stamp = file_mtime_nanos(&canonical);
    let content_type = if rel.ends_with(".css") {
        "text/css; charset=utf-8"
    } else if rel.ends_with(".js") {
        "application/javascript; charset=utf-8"
    } else {
        "application/octet-stream"
    };
    let gzip = (bytes.len() >= 256).then(|| Bytes::from(compress_gzip(&bytes)));
    let brotli = (bytes.len() >= 256).then(|| Bytes::from(compress_brotli(&bytes)));
    let etag = HeaderValue::from_str(&format!("\"asset-{}-{}\"", stamp, bytes.len()))
        .unwrap_or_else(|_| HeaderValue::from_static("\"asset-0\""));
    Ok(CachedAsset {
        content_type,
        raw: Bytes::from(bytes),
        gzip,
        brotli,
        etag,
        is_protected,
    })
}

pub fn build_router(state: Arc<AppState>) -> Router {
    let max_body = state.cfg.max_body_bytes;
    Router::new()
        // Web pages & canonical redirects
        .route("/", get(login_page).head(login_page))
        .route("/login", get(login_page).head(login_page))
        .route("/login/", get(redirect_to_login))
        .route("/login.html", get(redirect_to_login))
        .route("/index", get(redirect_to_root))
        .route("/index.html", get(redirect_to_root))
        .route("/pengendalian", get(dashboard_page).head(dashboard_page))
        .route("/pengendalian/", get(redirect_to_dashboard))
        .route("/pengendalian.html", get(redirect_to_dashboard))
        .route("/assets/*path", get(serve_asset).head(serve_asset))
        // API routes
        .route("/api/health", get(health_check).head(health_check))
        .route("/api/server-info", get(health_check).head(health_check))
        .route("/api/auth/status", get(auth_status).head(auth_status))
        .route("/api/auth/challenge", post(auth_challenge))
        .route("/api/auth/login", post(auth_login))
        .route("/api/auth/logout", post(auth_logout))
        .route(
            "/api/consumables/items",
            get(list_consumables).head(list_consumables).post(save_consumable),
        )
        .route("/api/consumables/items/:id", delete(delete_consumable))
        .route(
            "/api/consumables/import",
            post(import_consumables).layer(DefaultBodyLimit::max(max_body)),
        )
        .route("/api/consumables/export", get(export_csv).head(export_csv))
        .route("/api/consumables/backups", get(get_backups).post(make_backup))
        .fallback(not_found_handler)
        .layer(middleware::from_fn_with_state(state.clone(), local_server_mw))
        .layer(middleware::from_fn(security_headers_mw))
        .with_state(state)
}

// ===== Global Middleware =====

async fn security_headers_mw(req: Request, next: Next) -> Response {
    let mut res = next.run(req).await;
    let h = res.headers_mut();
    if !h.contains_key(header::CONTENT_SECURITY_POLICY) {
        let nonce = random_hex(16);
        let csp = format!(
            "default-src 'self'; script-src 'self' 'nonce-{}'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'",
            nonce
        );
        if let Ok(v) = HeaderValue::from_str(&csp) {
            h.insert(header::CONTENT_SECURITY_POLICY, v);
        }
    }
    h.insert(header::X_CONTENT_TYPE_OPTIONS, HeaderValue::from_static("nosniff"));
    h.insert(header::X_FRAME_OPTIONS, HeaderValue::from_static("DENY"));
    h.insert(header::REFERRER_POLICY, HeaderValue::from_static("no-referrer"));
    h.insert(
        header::HeaderName::from_static("permissions-policy"),
        HeaderValue::from_static("camera=(), microphone=(), geolocation=(), payment=(), usb=()"),
    );
    h.insert(
        header::HeaderName::from_static("cross-origin-opener-policy"),
        HeaderValue::from_static("same-origin"),
    );
    h.insert(
        header::HeaderName::from_static("cross-origin-resource-policy"),
        HeaderValue::from_static("same-origin"),
    );
    h.insert(
        header::HeaderName::from_static("x-permitted-cross-domain-policies"),
        HeaderValue::from_static("none"),
    );
    res
}

async fn local_server_mw(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    req: Request,
    next: Next,
) -> Response {
    let ip = addr.ip();
    if !ip.is_loopback() {
        let ip_s = ip.to_string();
        state.audit.security("WARN", "NON_LOOPBACK", &ip_s, req.uri().path());
        return json_error(
            StatusCode::FORBIDDEN,
            "Akses hanya diizinkan dari komputer lokal (127.0.0.1).",
        );
    }
    let host_hdr = req
        .headers()
        .get(header::HOST)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    if !host_hdr.is_empty() {
        let host_only = strip_port(&host_hdr);
        if !state.cfg.allowed_hosts.iter().any(|h| h == host_only) {
            let ip_s = ip.to_string();
            state
                .audit
                .security("WARN", "HOST_REJECTED", &ip_s, &format!("Host={}", host_hdr));
            state.audit.log(
                "HOST_REJECTED",
                &ip_s,
                req.uri().path(),
                req.method().as_str(),
                403,
                serde_json::json!({ "host": host_hdr }),
            );
            return json_error(StatusCode::FORBIDDEN, "Host header tidak diizinkan.");
        }
    }
    next.run(req).await
}

// ===== Helper Utilities =====

fn strip_port(host: &str) -> &str {
    if let Some(rest) = host.strip_prefix('[') {
        if let Some(end) = rest.find(']') {
            return &host[..=end + 1];
        }
        return host;
    }
    match host.rfind(':') {
        Some(idx) => &host[..idx],
        None => host,
    }
}

fn get_header<'a>(headers: &'a HeaderMap, name: &str) -> &'a str {
    headers
        .get(name)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .trim()
}

fn get_cookie(headers: &HeaderMap, name: &str) -> String {
    let raw = get_header(headers, "cookie");
    for part in raw.split(';') {
        if let Some((k, v)) = part.trim().split_once('=') {
            if k.trim() == name {
                return v.trim().to_string();
            }
        }
    }
    String::new()
}

fn ua_hash(headers: &HeaderMap) -> String {
    sha256_hex(get_header(headers, "user-agent"))
}

fn valid_session(state: &AppState, headers: &HeaderMap, ip: &str) -> Option<SessionInfo> {
    let raw = get_cookie(headers, &state.cfg.session_cookie_name);
    if raw.is_empty() {
        return None;
    }
    state.auth.get_valid_session(&raw, ip, &ua_hash(headers))
}

fn check_rate(state: &AppState, bucket: &str, ip: &str, path: &str, method: &str) -> Option<Response> {
    if let Err(retry) = state.auth.check_rate_limit(bucket, ip) {
        state.audit.log(
            "RATE_LIMITED",
            ip,
            path,
            method,
            429,
            serde_json::json!({ "bucket": bucket, "retryAfter": retry }),
        );
        let mut res = json_value(
            StatusCode::TOO_MANY_REQUESTS,
            serde_json::json!({
                "error": format!("Terlalu banyak permintaan. Coba lagi dalam {} detik.", retry),
                "retryAfter": retry
            }),
        );
        if let Ok(v) = HeaderValue::from_str(&retry.to_string()) {
            res.headers_mut().insert(header::RETRY_AFTER, v);
        }
        return Some(res);
    }
    None
}

fn verify_csrf(
    state: &AppState,
    headers: &HeaderMap,
    ip: &str,
    path: &str,
    session: Option<&SessionInfo>,
) -> Option<Response> {
    let sfs = get_header(headers, "sec-fetch-site").to_ascii_lowercase();
    if !sfs.is_empty() && sfs != "same-origin" && sfs != "none" {
        state.audit.log("CSRF_REJECTED", ip, path, "POST", 403, serde_json::json!({ "reason": "sec_fetch_site", "value": sfs }));
        return Some(json_error(StatusCode::FORBIDDEN, "Permintaan lintas situs diblokir (Sec-Fetch-Site)."));
    }
    let host = get_header(headers, "host").to_ascii_lowercase();
    let origin = get_header(headers, "origin");
    if !origin.is_empty() {
        if origin == "null" {
            return Some(json_error(StatusCode::FORBIDDEN, "Origin tidak valid."));
        }
        let origin_host = origin
            .strip_prefix("http://")
            .or_else(|| origin.strip_prefix("https://"))
            .map(|r| r.split('/').next().unwrap_or("").to_ascii_lowercase());
        match origin_host {
            Some(oh) if host.is_empty() || oh == host => {}
            _ => {
                state.audit.log("CSRF_REJECTED", ip, path, "POST", 403, serde_json::json!({ "reason": "origin_mismatch" }));
                return Some(json_error(StatusCode::FORBIDDEN, "Origin tidak cocok dengan host server."));
            }
        }
    }
    if get_header(headers, "x-requested-with") != "XMLHttpRequest" {
        return Some(json_error(StatusCode::FORBIDDEN, "Header keamanan X-Requested-With tidak ditemukan."));
    }
    let header_tok = get_header(headers, "x-csrf-token");
    if let Some(sess) = session {
        if !constant_time_eq(&sess.csrf_token, header_tok) {
            state.audit.security("WARN", "CSRF_SESSION_FAIL", ip, path);
            state.audit.log("CSRF_REJECTED", ip, path, "POST", 403, serde_json::json!({ "reason": "session_token_mismatch" }));
            return Some(json_error(StatusCode::FORBIDDEN, "Token CSRF sesi tidak valid. Silakan muat ulang halaman."));
        }
    } else {
        let cookie_csrf = get_cookie(headers, &state.cfg.csrf_cookie_name);
        if !state.auth.verify_preauth_csrf(&cookie_csrf, header_tok) {
            state.audit.security("WARN", "CSRF_PREAUTH_FAIL", ip, path);
            state.audit.log("CSRF_REJECTED", ip, path, "POST", 403, serde_json::json!({ "reason": "preauth_token_mismatch" }));
            return Some(json_error(StatusCode::FORBIDDEN, "Token keamanan CSRF login tidak valid atau kedaluwarsa. Muat ulang halaman login."));
        }
    }
    None
}

fn json_value(status: StatusCode, value: serde_json::Value) -> Response {
    let body = serde_json::to_vec(&value).unwrap_or_else(|_| b"{}".to_vec());
    let mut res = (status, body).into_response();
    res.headers_mut().insert(
        header::CONTENT_TYPE,
        HeaderValue::from_static("application/json; charset=utf-8"),
    );
    res.headers_mut()
        .insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
    res
}

fn json_error(status: StatusCode, msg: &str) -> Response {
    json_value(status, serde_json::json!({ "error": msg }))
}

fn unauthorized_json() -> Response {
    json_error(
        StatusCode::UNAUTHORIZED,
        "Sesi tidak valid atau belum login. Silakan masukkan kode akses terlebih dahulu.",
    )
}

fn redirect_to(location: &'static str) -> Response {
    let mut res = StatusCode::FOUND.into_response();
    res.headers_mut()
        .insert(header::LOCATION, HeaderValue::from_static(location));
    res.headers_mut()
        .insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
    res
}

fn send_negotiated(
    headers: &HeaderMap,
    method: &Method,
    content_type: &'static str,
    cache_control: &'static str,
    etag: Option<&HeaderValue>,
    raw: &Bytes,
    gzip: Option<&Bytes>,
    brotli: Option<&Bytes>,
) -> Response {
    if let Some(tag) = etag {
        if let Some(inm) = headers.get(header::IF_NONE_MATCH).and_then(|v| v.to_str().ok()) {
            if inm.trim() == tag.to_str().unwrap_or("") {
                let mut res = StatusCode::NOT_MODIFIED.into_response();
                res.headers_mut().insert(header::ETAG, tag.clone());
                res.headers_mut()
                    .insert(header::CACHE_CONTROL, HeaderValue::from_static(cache_control));
                return res;
            }
        }
    }

    let ae = get_header(headers, "accept-encoding").to_ascii_lowercase();
    let (body_bytes, encoding): (Bytes, Option<&'static str>) = if ae.contains("br") {
        if let Some(b) = brotli {
            (b.clone(), Some("br"))
        } else if ae.contains("gzip") {
            if let Some(g) = gzip {
                (g.clone(), Some("gzip"))
            } else {
                (raw.clone(), None)
            }
        } else {
            (raw.clone(), None)
        }
    } else if ae.contains("gzip") {
        if let Some(g) = gzip {
            (g.clone(), Some("gzip"))
        } else {
            (raw.clone(), None)
        }
    } else {
        (raw.clone(), None)
    };

    let len = body_bytes.len();
    let mut res = if *method == Method::HEAD {
        StatusCode::OK.into_response()
    } else {
        (StatusCode::OK, body_bytes).into_response()
    };
    let h = res.headers_mut();
    h.insert(header::CONTENT_TYPE, HeaderValue::from_static(content_type));
    h.insert(header::CACHE_CONTROL, HeaderValue::from_static(cache_control));
    h.insert(header::VARY, HeaderValue::from_static("Accept-Encoding"));
    if let Ok(cl) = HeaderValue::from_str(&len.to_string()) {
        h.insert(header::CONTENT_LENGTH, cl);
    }
    if let Some(enc) = encoding {
        h.insert(header::CONTENT_ENCODING, HeaderValue::from_static(enc));
    }
    if let Some(tag) = etag {
        h.insert(header::ETAG, tag.clone());
    }
    res
}

fn send_html(headers: &HeaderMap, method: &Method, html: String, extra_cookie: Option<String>) -> Response {
    let raw = Bytes::from(html.into_bytes());
    let ae = get_header(headers, "accept-encoding").to_ascii_lowercase();
    let (br, gz) = if raw.len() >= 512 && ae.contains("br") {
        (Some(Bytes::from(compress_brotli(&raw))), None)
    } else if raw.len() >= 512 && ae.contains("gzip") {
        (None, Some(Bytes::from(compress_gzip(&raw))))
    } else {
        (None, None)
    };
    let mut res = send_negotiated(
        headers,
        method,
        "text/html; charset=utf-8",
        "no-store",
        None,
        &raw,
        gz.as_ref(),
        br.as_ref(),
    );
    if let Some(cookie) = extra_cookie {
        if let Ok(v) = HeaderValue::from_str(&cookie) {
            res.headers_mut().append(header::SET_COOKIE, v);
        }
    }
    res
}

// ===== Web Handlers =====

async fn redirect_to_login() -> Response {
    redirect_to("/login")
}
async fn redirect_to_root() -> Response {
    redirect_to("/")
}
async fn redirect_to_dashboard() -> Response {
    redirect_to("/pengendalian")
}

async fn login_page(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    Query(q): Query<HashMap<String, String>>,
    method: Method,
    headers: HeaderMap,
) -> Response {
    let ip = addr.ip().to_string();
    if valid_session(&state, &headers, &ip).is_some() && !q.contains_key("sleep") {
        return redirect_to("/pengendalian");
    }
    let nonce = random_hex(16);
    let (csrf_tok, csrf_cookie) = state.auth.new_preauth_csrf();
    let html = state.render_html(true, &nonce, &csrf_tok);
    let cookie_hdr = format!(
        "{}={}; Path=/; HttpOnly; SameSite=Strict",
        state.cfg.csrf_cookie_name, csrf_cookie
    );
    let mut res = send_html(&headers, &method, html, Some(cookie_hdr));
    let csp = format!(
        "default-src 'self'; script-src 'self' 'nonce-{}'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'",
        nonce
    );
    if let Ok(v) = HeaderValue::from_str(&csp) {
        res.headers_mut().insert(header::CONTENT_SECURITY_POLICY, v);
    }
    res
}

async fn dashboard_page(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    method: Method,
    headers: HeaderMap,
) -> Response {
    let ip = addr.ip().to_string();
    let Some(sess) = valid_session(&state, &headers, &ip) else {
        return redirect_to("/");
    };
    let nonce = random_hex(16);
    let html = state.render_html(false, &nonce, &sess.csrf_token);
    let mut res = send_html(&headers, &method, html, None);
    let csp = format!(
        "default-src 'self'; script-src 'self' 'nonce-{}'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'",
        nonce
    );
    if let Ok(v) = HeaderValue::from_str(&csp) {
        res.headers_mut().insert(header::CONTENT_SECURITY_POLICY, v);
    }
    res
}

async fn serve_asset(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    AxumPath(path): AxumPath<String>,
    method: Method,
    headers: HeaderMap,
) -> Response {
    let Some(asset) = state.assets.get(path.trim_start_matches('/')) else {
        return json_error(StatusCode::NOT_FOUND, "Aset tidak ditemukan.");
    };
    if asset.is_protected {
        let ip = addr.ip().to_string();
        if valid_session(&state, &headers, &ip).is_none() {
            return unauthorized_json();
        }
    }
    let cc = if asset.is_protected {
        "private, no-cache"
    } else {
        "public, max-age=300"
    };
    send_negotiated(
        &headers,
        &method,
        asset.content_type,
        cc,
        Some(&asset.etag),
        &asset.raw,
        asset.gzip.as_ref(),
        asset.brotli.as_ref(),
    )
}

async fn not_found_handler() -> Response {
    json_error(StatusCode::NOT_FOUND, "Halaman atau endpoint tidak ditemukan.")
}

// ===== API Handlers =====

async fn health_check(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
) -> Response {
    let ip = addr.ip().to_string();
    if let Some(r) = check_rate(&state, "api", &ip, "/api/health", "GET") {
        return r;
    }
    let p = state.port;
    json_value(
        StatusCode::OK,
        serde_json::json!({
            "ok": true,
            "runtime": "rust",
            "app": state.cfg.app_slug,
            "appName": state.cfg.app_name,
            "version": state.cfg.version,
            "apiVersion": state.cfg.api_version,
            "localOnly": true,
            "sleepTimeoutMinutes": state.cfg.session_idle_minutes,
            "serverIp": "127.0.0.1",
            "port": p,
            "localUrl": format!("http://localhost:{}", p)
        }),
    )
}

async fn auth_status(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
) -> Response {
    let ip = addr.ip().to_string();
    if let Some(r) = check_rate(&state, "api", &ip, "/api/auth/status", "GET") {
        return r;
    }
    if let Some(sess) = valid_session(&state, &headers, &ip) {
        json_value(
            StatusCode::OK,
            serde_json::json!({
                "authenticated": true,
                "profile": sess.profile,
                "localOnly": true,
                "csrfToken": sess.csrf_token
            }),
        )
    } else {
        json_value(
            StatusCode::OK,
            serde_json::json!({
                "authenticated": false,
                "profile": "",
                "localOnly": true
            }),
        )
    }
}

async fn auth_challenge(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
) -> Response {
    let ip = addr.ip().to_string();
    if let Some(r) = check_rate(&state, "auth", &ip, "/api/auth/challenge", "POST") {
        return r;
    }
    if let Some(r) = verify_csrf(&state, &headers, &ip, "/api/auth/challenge", None) {
        return r;
    }
    let lock_rem = state.auth.lock_remaining_sec(&ip);
    if lock_rem > 0 {
        return json_value(
            StatusCode::TOO_MANY_REQUESTS,
            serde_json::json!({
                "error": format!("Terlalu banyak percobaan salah. Coba lagi dalam {} detik.", lock_rem),
                "retryAfter": lock_rem
            }),
        );
    }
    let Some(params) = get_challenge_params(&state.cfg) else {
        return json_error(
            StatusCode::SERVICE_UNAVAILABLE,
            "Kode akses belum dikonfigurasi. Jalankan: baranghabispakai.exe set-code",
        );
    };
    let uah = ua_hash(&headers);
    let csrf_tok = get_header(&headers, "x-csrf-token");
    let ch = state.auth.new_challenge(&ip, &uah, csrf_tok, &params);
    json_value(StatusCode::OK, serde_json::to_value(ch).unwrap_or_default())
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct LoginPayload {
    #[serde(default)]
    challenge_id: Option<String>,
    #[serde(default)]
    proof: Option<String>,
    #[serde(default)]
    code: Option<String>,
}

async fn auth_login(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> Response {
    let ip = addr.ip().to_string();
    if let Some(r) = check_rate(&state, "auth", &ip, "/api/auth/login", "POST") {
        return r;
    }
    if let Some(r) = verify_csrf(&state, &headers, &ip, "/api/auth/login", None) {
        return r;
    }
    let lock_rem = state.auth.lock_remaining_sec(&ip);
    if lock_rem > 0 {
        state.audit.log("AUTH_LOCKOUT", &ip, "/api/auth/login", "POST", 429, serde_json::json!({ "retryAfter": lock_rem }));
        return json_value(
            StatusCode::TOO_MANY_REQUESTS,
            serde_json::json!({
                "error": format!("Terlalu banyak percobaan salah. Coba lagi dalam {} detik.", lock_rem),
                "retryAfter": lock_rem
            }),
        );
    }

    let Ok(payload) = serde_json::from_slice::<LoginPayload>(&body) else {
        return json_error(StatusCode::BAD_REQUEST, "Permintaan login tidak valid.");
    };

    if payload.code.as_deref().map(|s| !s.is_empty()).unwrap_or(false) {
        return json_error(
            StatusCode::BAD_REQUEST,
            "Protokol autentikasi tidak valid. Muat ulang halaman login.",
        );
    }
    let ch_id = payload.challenge_id.as_deref().unwrap_or("").trim();
    let proof = payload
        .proof
        .as_deref()
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    if ch_id.is_empty() || proof.is_empty() {
        return json_error(
            StatusCode::BAD_REQUEST,
            "Protokol autentikasi tidak valid. Muat ulang halaman login.",
        );
    }
    if ch_id.len() != 32
        || !ch_id.bytes().all(|b| b.is_ascii_hexdigit())
        || proof.len() != 64
        || !proof.bytes().all(|b| b.is_ascii_hexdigit())
    {
        return json_error(StatusCode::BAD_REQUEST, "Format bukti autentikasi tidak valid.");
    }

    let uah = ua_hash(&headers);
    let csrf_tok = get_header(&headers, "x-csrf-token");
    let Some(ch) = state.auth.consume_challenge(ch_id, &ip, &uah, csrf_tok) else {
        return json_error(
            StatusCode::UNAUTHORIZED,
            "Tantangan autentikasi kedaluwarsa atau sudah digunakan. Silakan coba lagi.",
        );
    };
    let Some(params) = get_challenge_params(&state.cfg) else {
        return json_error(
            StatusCode::SERVICE_UNAVAILABLE,
            "Kode akses belum dikonfigurasi. Jalankan: baranghabispakai.exe set-code",
        );
    };

    let expected =
        hmac_sha256_hex_from_key_bytes(&params.key_bytes, &format!("{}:{}", ch.nonce, csrf_tok));
    if constant_time_eq(&proof, &expected.to_ascii_lowercase()) {
        state.auth.clear_failure(&ip);
        let old_cookie = get_cookie(&headers, &state.cfg.session_cookie_name);
        if !old_cookie.is_empty() {
            state.auth.remove_session(&old_cookie);
        }
        let (sess, signed_cookie) = state.auth.new_session(&ip, &uah);
        let max_age = state.cfg.session_absolute_hours * 3600;
        let cookie_hdr = format!(
            "{}={}; Path=/; Max-Age={}; HttpOnly; SameSite=Strict",
            state.cfg.session_cookie_name, signed_cookie, max_age
        );
        state.audit.log(
            "AUTH_LOGIN_SUCCESS",
            &ip,
            "/api/auth/login",
            "POST",
            200,
            serde_json::json!({
                "sessionIdPrefix": &sess.session_id[..8],
                "challengeMode": params.mode
            }),
        );
        let mut res = json_value(
            StatusCode::OK,
            serde_json::json!({
                "ok": true,
                "profile": "pengendalian",
                "redirect": "/pengendalian",
                "csrfToken": sess.csrf_token
            }),
        );
        if let Ok(v) = HeaderValue::from_str(&cookie_hdr) {
            res.headers_mut().append(header::SET_COOKIE, v);
        }
        res
    } else {
        tokio::time::sleep(Duration::from_millis(350)).await;
        let fail = state.auth.register_failure(&ip);
        if fail.retry_after > 0 {
            state.audit.security(
                "WARN",
                "AUTH_LOCKOUT",
                &ip,
                &format!("Failures={} RetryAfter={}s", fail.count, fail.retry_after),
            );
            state.audit.log(
                "AUTH_LOCKOUT",
                &ip,
                "/api/auth/login",
                "POST",
                429,
                serde_json::json!({ "attempts": fail.count, "retryAfter": fail.retry_after }),
            );
            json_value(
                StatusCode::TOO_MANY_REQUESTS,
                serde_json::json!({
                    "error": format!("Terlalu banyak percobaan salah. Coba lagi dalam {} detik.", fail.retry_after),
                    "retryAfter": fail.retry_after
                }),
            )
        } else {
            state.audit.security(
                "WARN",
                "AUTH_FAILED",
                &ip,
                &format!("Failures={} Remaining={}", fail.count, fail.remaining),
            );
            state.audit.log(
                "AUTH_LOGIN_FAILED",
                &ip,
                "/api/auth/login",
                "POST",
                401,
                serde_json::json!({ "attempts": fail.count, "remaining": fail.remaining }),
            );
            json_value(
                StatusCode::UNAUTHORIZED,
                serde_json::json!({
                    "error": format!("Kode akses salah. Sisa percobaan: {}.", fail.remaining),
                    "remainingAttempts": fail.remaining
                }),
            )
        }
    }
}

async fn auth_logout(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
) -> Response {
    let ip = addr.ip().to_string();
    if let Some(r) = check_rate(&state, "api", &ip, "/api/auth/logout", "POST") {
        return r;
    }
    let Some(sess) = valid_session(&state, &headers, &ip) else {
        return unauthorized_json();
    };
    if let Some(r) = verify_csrf(&state, &headers, &ip, "/api/auth/logout", Some(&sess)) {
        return r;
    }
    let old_cookie = get_cookie(&headers, &state.cfg.session_cookie_name);
    state.auth.remove_session(&old_cookie);
    state.audit.log("AUTH_LOGOUT", &ip, "/api/auth/logout", "POST", 200, serde_json::json!({}));
    let clear = format!(
        "{}=; Path=/; Max-Age=0; HttpOnly; SameSite=Strict",
        state.cfg.session_cookie_name
    );
    let mut res = json_value(StatusCode::OK, serde_json::json!({ "ok": true }));
    if let Ok(v) = HeaderValue::from_str(&clear) {
        res.headers_mut().append(header::SET_COOKIE, v);
    }
    res
}

fn send_cache_entry(headers: &HeaderMap, method: &Method, entry: &ConsumablesCacheEntry) -> Response {
    send_negotiated(
        headers,
        method,
        "application/json; charset=utf-8",
        "private, no-cache",
        Some(&entry.etag),
        &entry.raw_json,
        entry.gzip_json.as_ref(),
        entry.brotli_json.as_ref(),
    )
}

async fn list_consumables(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    method: Method,
    headers: HeaderMap,
) -> Response {
    let ip = addr.ip().to_string();
    if let Some(r) = check_rate(&state, "api", &ip, "/api/consumables/items", "GET") {
        return r;
    }
    if valid_session(&state, &headers, &ip).is_none() {
        return unauthorized_json();
    }
    let entry = state.repo.get_cache_entry();
    send_cache_entry(&headers, &method, &entry)
}

async fn save_consumable(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> Response {
    let ip = addr.ip().to_string();
    if let Some(r) = check_rate(&state, "api", &ip, "/api/consumables/items", "POST") {
        return r;
    }
    let Some(sess) = valid_session(&state, &headers, &ip) else {
        return unauthorized_json();
    };
    if let Some(r) = verify_csrf(&state, &headers, &ip, "/api/consumables/items", Some(&sess)) {
        return r;
    }

    let Ok(payload) = serde_json::from_slice::<SaveConsumablePayload>(&body) else {
        return json_error(StatusCode::BAD_REQUEST, "Data JSON barang habis pakai tidak valid.");
    };
    let insert_after_id = payload
        .insert_after_id
        .as_deref()
        .unwrap_or("")
        .trim()
        .to_string();
    let rec = match validate_and_convert(&payload) {
        Ok(r) => r,
        Err(msg) => return json_error(StatusCode::BAD_REQUEST, &msg),
    };

    match state.repo.save_item(rec.clone(), &insert_after_id).await {
        Ok((entry, is_update)) => {
            state.audit.log(
                if is_update { "ITEM_UPDATED" } else { "ITEM_CREATED" },
                &ip,
                "/api/consumables/items",
                "POST",
                200,
                serde_json::json!({
                    "id": rec.id,
                    "sheet": rec.sheet_name,
                    "itemName": rec.item_name,
                    "roomUnit": rec.room_unit
                }),
            );
            send_cache_entry(&headers, &Method::POST, &entry)
        }
        Err(msg) => json_error(StatusCode::INTERNAL_SERVER_ERROR, &msg),
    }
}

async fn delete_consumable(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    AxumPath(id): AxumPath<String>,
    headers: HeaderMap,
) -> Response {
    let ip = addr.ip().to_string();
    if let Some(r) = check_rate(&state, "api", &ip, "/api/consumables/items", "DELETE") {
        return r;
    }
    let Some(sess) = valid_session(&state, &headers, &ip) else {
        return unauthorized_json();
    };
    if let Some(r) = verify_csrf(&state, &headers, &ip, "/api/consumables/items", Some(&sess)) {
        return r;
    }
    let clean_id = id.trim();
    if !is_valid_record_id(clean_id) {
        return json_error(StatusCode::BAD_REQUEST, "ID catatan tidak valid.");
    }
    match state.repo.delete_item(clean_id, &state.audit, &ip).await {
        Ok(Some((entry, deleted))) => {
            state.audit.log(
                "ITEM_DELETED",
                &ip,
                &format!("/api/consumables/items/{}", clean_id),
                "DELETE",
                200,
                serde_json::json!({
                    "id": clean_id,
                    "itemName": deleted.item_name,
                    "sheet": deleted.sheet_name
                }),
            );
            send_cache_entry(&headers, &Method::DELETE, &entry)
        }
        Ok(None) => json_error(
            StatusCode::NOT_FOUND,
            "Data tidak ditemukan di database pengendalianbaranghabispakai.csv.",
        ),
        Err(msg) => json_error(StatusCode::INTERNAL_SERVER_ERROR, &msg),
    }
}

async fn import_consumables(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    Query(q): Query<HashMap<String, String>>,
    headers: HeaderMap,
    body: Bytes,
) -> Response {
    let ip = addr.ip().to_string();
    if let Some(r) = check_rate(&state, "import", &ip, "/api/consumables/import", "POST") {
        return r;
    }
    let Some(sess) = valid_session(&state, &headers, &ip) else {
        return unauthorized_json();
    };
    if let Some(r) = verify_csrf(&state, &headers, &ip, "/api/consumables/import", Some(&sess)) {
        return r;
    }

    let q_year = q.get("year").and_then(|s| s.parse::<i32>().ok()).unwrap_or(0);
    let q_month = q.get("month").map(|s| resolve_month_number(s)).unwrap_or(0);
    let q_file = q.get("filename").map(|s| s.as_str()).unwrap_or("");

    let parsed = match parse_import_bytes(&state.cfg, &body, q_file, q_year, q_month) {
        Ok(p) => p,
        Err(msg) => return json_error(StatusCode::BAD_REQUEST, &msg),
    };

    match state.repo.merge_import(&parsed.entries, &state.audit, &ip).await {
        Ok((entry, added, skipped)) => {
            state.audit.log(
                "DATA_IMPORTED",
                &ip,
                "/api/consumables/import",
                "POST",
                200,
                serde_json::json!({
                    "file": q_file,
                    "added": added,
                    "skipped": skipped,
                    "total": entry.items.len()
                }),
            );
            let mut res = json_value(
                StatusCode::OK,
                serde_json::json!({
                    "items": entry.items.as_ref(),
                    "added": added,
                    "skipped": skipped,
                    "total": entry.items.len(),
                    "sheetsImported": parsed.sheets_imported
                }),
            );
            res.headers_mut().insert(header::ETAG, entry.etag.clone());
            res
        }
        Err(msg) => json_error(StatusCode::BAD_REQUEST, &msg),
    }
}

async fn export_csv(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    method: Method,
    headers: HeaderMap,
) -> Response {
    let ip = addr.ip().to_string();
    if let Some(r) = check_rate(&state, "api", &ip, "/api/consumables/export", "GET") {
        return r;
    }
    if valid_session(&state, &headers, &ip).is_none() {
        return unauthorized_json();
    }
    let body = state.repo.export_csv_bytes();
    let file_name = format!(
        "pengendalianbaranghabispakai-{}.csv",
        Local::now().format("%Y-%m-%d")
    );
    state.audit.log(
        "DATA_EXPORTED",
        &ip,
        "/api/consumables/export",
        "GET",
        200,
        serde_json::json!({ "format": "csv", "bytes": body.len() }),
    );
    let len = body.len();
    let mut res = if method == Method::HEAD {
        StatusCode::OK.into_response()
    } else {
        (StatusCode::OK, body).into_response()
    };
    let h = res.headers_mut();
    h.insert(header::CONTENT_TYPE, HeaderValue::from_static("text/csv; charset=utf-8"));
    h.insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
    if let Ok(v) = HeaderValue::from_str(&format!("attachment; filename=\"{}\"", file_name)) {
        h.insert(header::CONTENT_DISPOSITION, v);
    }
    if let Ok(cl) = HeaderValue::from_str(&len.to_string()) {
        h.insert(header::CONTENT_LENGTH, cl);
    }
    res
}

async fn get_backups(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
) -> Response {
    let ip = addr.ip().to_string();
    if let Some(r) = check_rate(&state, "api", &ip, "/api/consumables/backups", "GET") {
        return r;
    }
    if valid_session(&state, &headers, &ip).is_none() {
        return unauthorized_json();
    }
    let backups = list_backups(&state.cfg);
    let count = state.repo.get_cache_entry().items.len();
    let integrity = verify_database_integrity(&state.cfg, count);
    json_value(
        StatusCode::OK,
        serde_json::json!({
            "ok": true,
            "backups": backups,
            "integrity": integrity
        }),
    )
}

async fn make_backup(
    State(state): State<Arc<AppState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
) -> Response {
    let ip = addr.ip().to_string();
    if let Some(r) = check_rate(&state, "api", &ip, "/api/consumables/backups", "POST") {
        return r;
    }
    let Some(sess) = valid_session(&state, &headers, &ip) else {
        return unauthorized_json();
    };
    if let Some(r) = verify_csrf(&state, &headers, &ip, "/api/consumables/backups", Some(&sess)) {
        return r;
    }
    match create_backup(&state.cfg, &state.audit, "manual", &ip) {
        Ok(meta) => json_value(StatusCode::OK, serde_json::json!({ "ok": true, "backup": meta })),
        Err(msg) => json_error(StatusCode::INTERNAL_SERVER_ERROR, &msg),
    }
}
