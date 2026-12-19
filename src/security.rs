use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use chrono::{DateTime, Local, Utc};
use dashmap::DashMap;
use hmac::{Hmac, Mac};
use pbkdf2::pbkdf2_hmac;
use rand::RngCore;
use serde::{Deserialize, Serialize};
use serde_json::value::RawValue;
use sha2::{Digest, Sha256};
use std::collections::VecDeque;
use std::fs::{self, File, OpenOptions};
use std::io::{BufRead, BufReader, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Duration, Instant, UNIX_EPOCH};
use subtle::ConstantTimeEq;

use crate::config::Config;

type HmacSha256 = Hmac<Sha256>;

// ===== Crypto Helpers =====

pub fn random_bytes(len: usize) -> Vec<u8> {
    let mut buf = vec![0u8; len];
    rand::rngs::OsRng.fill_bytes(&mut buf);
    buf
}

pub fn random_hex(byte_count: usize) -> String {
    hex::encode(random_bytes(byte_count))
}

pub fn sha256_hex(text: &str) -> String {
    let mut h = Sha256::new();
    h.update(text.as_bytes());
    hex::encode(h.finalize())
}

pub fn file_sha256_hex(path: &Path) -> Result<String, String> {
    let mut f = File::open(path).map_err(|e| format!("Gagal membuka {}: {}", path.display(), e))?;
    let mut h = Sha256::new();
    let mut buf = [0u8; 65536];
    loop {
        let n = f
            .read(&mut buf)
            .map_err(|e| format!("Gagal membaca {}: {}", path.display(), e))?;
        if n == 0 {
            break;
        }
        h.update(&buf[..n]);
    }
    Ok(hex::encode(h.finalize()))
}

pub fn hmac_sha256_hex_from_key_bytes(key_bytes: &[u8], message: &str) -> String {
    if key_bytes.is_empty() {
        return String::new();
    }
    let Ok(mut mac) = HmacSha256::new_from_slice(key_bytes) else {
        return String::new();
    };
    mac.update(message.as_bytes());
    hex::encode(mac.finalize().into_bytes())
}

pub fn hmac_sha256_hex(key_hex: &str, message: &str) -> String {
    let trimmed = key_hex.trim();
    let key_bytes = if !trimmed.is_empty() && trimmed.len() % 2 == 0 {
        hex::decode(trimmed).unwrap_or_else(|_| trimmed.as_bytes().to_vec())
    } else {
        trimmed.as_bytes().to_vec()
    };
    hmac_sha256_hex_from_key_bytes(&key_bytes, message)
}

pub fn constant_time_eq(a: &str, b: &str) -> bool {
    a.as_bytes().ct_eq(b.as_bytes()).into()
}

pub fn new_pbkdf2_password_hash(password: &str, iterations: u32) -> String {
    let salt = random_bytes(16);
    let mut derived = [0u8; 32];
    pbkdf2_hmac::<Sha256>(password.as_bytes(), &salt, iterations, &mut derived);
    format!(
        "pbkdf2_sha256${}${}${}",
        iterations,
        B64.encode(&salt),
        B64.encode(derived)
    )
}

pub fn verify_pbkdf2_password_hash(password: &str, encoded: &str) -> bool {
    let parts: Vec<&str> = encoded.split('$').collect();
    if parts.len() != 4 || parts[0] != "pbkdf2_sha256" {
        return false;
    }
    let Ok(iter) = parts[1].parse::<u32>() else {
        return false;
    };
    if iter < 1000 {
        return false;
    }
    let Ok(salt) = B64.decode(parts[2]) else {
        return false;
    };
    let Ok(expected) = B64.decode(parts[3]) else {
        return false;
    };
    if expected.is_empty() {
        return false;
    }
    let mut actual = vec![0u8; expected.len()];
    pbkdf2_hmac::<Sha256>(password.as_bytes(), &salt, iter, &mut actual);
    actual.as_slice().ct_eq(expected.as_slice()).into()
}

pub fn new_signed_token(app_key: &str, payload: &str) -> String {
    format!("{}.{}", payload, hmac_sha256_hex(app_key, payload))
}

pub fn verify_signed_token(app_key: &str, token: &str) -> Option<String> {
    let dot = token.rfind('.')?;
    if dot == 0 || dot >= token.len() - 1 {
        return None;
    }
    let payload = &token[..dot];
    let sig = &token[dot + 1..];
    if sig.len() != 64 {
        return None;
    }
    let expected = hmac_sha256_hex(app_key, payload);
    if constant_time_eq(&sig.to_ascii_lowercase(), &expected.to_ascii_lowercase()) {
        Some(payload.to_string())
    } else {
        None
    }
}

// ===== Credential Store =====

#[derive(Clone, Debug)]
pub struct ChallengeParams {
    pub mode: String,
    pub iterations: u32,
    pub salt: String,
    pub key_bytes: Vec<u8>,
}

#[derive(Serialize, Deserialize)]
struct StoredCredential {
    algorithm: String,
    hash: String,
    #[serde(rename = "updatedAt")]
    updated_at: String,
}

pub fn set_access_code(cfg: &Config, new_code: &str) -> Result<String, String> {
    let trimmed = new_code.trim();
    if !(4..=128).contains(&trimmed.chars().count()) {
        return Err("Kode akses baru harus antara 4 hingga 128 karakter.".to_string());
    }
    let encoded = new_pbkdf2_password_hash(trimmed, cfg.pbkdf2_iterations);
    if let Some(parent) = cfg.credentials_path.parent() {
        fs::create_dir_all(parent)
            .map_err(|e| format!("Gagal membuat folder credentials: {}", e))?;
    }
    let obj = StoredCredential {
        algorithm: "pbkdf2_sha256".to_string(),
        hash: encoded.clone(),
        updated_at: Utc::now().to_rfc3339(),
    };
    let json = serde_json::to_string(&obj).map_err(|e| e.to_string())?;
    let tmp = cfg
        .credentials_path
        .with_extension(format!("{}.tmp", random_hex(6)));
    fs::write(&tmp, json.as_bytes()).map_err(|e| e.to_string())?;
    if cfg.credentials_path.is_file() {
        let _ = fs::remove_file(&cfg.credentials_path);
    }
    fs::rename(&tmp, &cfg.credentials_path).map_err(|e| e.to_string())?;
    Ok(encoded)
}

pub fn get_challenge_params(cfg: &Config) -> Option<ChallengeParams> {
    if cfg.credentials_path.is_file() {
        if let Ok(raw) = fs::read_to_string(&cfg.credentials_path) {
            if let Ok(cred) = serde_json::from_str::<StoredCredential>(raw.trim_start_matches('\u{feff}')) {
                let parts: Vec<&str> = cred.hash.split('$').collect();
                if parts.len() == 4 && parts[0] == "pbkdf2_sha256" {
                    if let (Ok(iter), Ok(key_bytes)) =
                        (parts[1].parse::<u32>(), B64.decode(parts[3]))
                    {
                        if iter >= 1000 && !key_bytes.is_empty() {
                            return Some(ChallengeParams {
                                mode: "pbkdf2".to_string(),
                                iterations: iter,
                                salt: parts[2].to_string(),
                                key_bytes,
                            });
                        }
                    }
                }
            }
        }
    }
    let legacy = cfg.legacy_sha256_hash.trim();
    if legacy.len() == 64 && legacy.bytes().all(|b| b.is_ascii_hexdigit()) {
        if let Ok(key_bytes) = hex::decode(legacy) {
            return Some(ChallengeParams {
                mode: "sha256".to_string(),
                iterations: 0,
                salt: String::new(),
                key_bytes,
            });
        }
    }
    None
}

// ===== Session, Challenge, Lockout & Rate Limiter =====

#[derive(Clone, Debug)]
pub struct SessionInfo {
    pub session_id: String,
    pub csrf_token: String,
    pub profile: String,
    pub client_ip: String,
    pub ua_hash: String,
    pub created_at: Instant,
    pub last_seen: Instant,
}

#[derive(Clone, Debug)]
pub struct AuthChallengeEntry {
    pub nonce: String,
    pub client_ip: String,
    pub ua_hash: String,
    pub csrf_token: String,
    pub created_at: Instant,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AuthChallengeResponse {
    pub challenge_id: String,
    pub challenge: String,
    pub mode: String,
    pub salt: String,
    pub iterations: u32,
}

#[derive(Clone, Debug)]
struct FailureEntry {
    count: u32,
    last_fail: Instant,
    lock_until: Option<Instant>,
}

pub struct FailureResult {
    pub count: u32,
    pub remaining: u32,
    pub retry_after: u64,
}

pub struct AuthState {
    app_key: String,
    idle_limit: Duration,
    abs_limit: Duration,
    max_concurrent: usize,
    lockout_tiers: Vec<(u32, u64)>,
    lockout_reset: Duration,
    rate_api: usize,
    rate_auth: usize,
    rate_import: usize,
    sessions: DashMap<String, SessionInfo>,
    challenges: DashMap<String, AuthChallengeEntry>,
    failures: DashMap<String, FailureEntry>,
    rate_windows: DashMap<String, VecDeque<Instant>>,
}

impl AuthState {
    pub fn new(cfg: &Config) -> Self {
        Self {
            app_key: cfg.app_key.clone(),
            idle_limit: Duration::from_secs(cfg.session_idle_minutes * 60),
            abs_limit: Duration::from_secs(cfg.session_absolute_hours * 3600),
            max_concurrent: cfg.max_concurrent_sessions,
            lockout_tiers: cfg.lockout_tiers.clone(),
            lockout_reset: Duration::from_secs(cfg.lockout_reset_minutes * 60),
            rate_api: cfg.rate_limit_api,
            rate_auth: cfg.rate_limit_auth,
            rate_import: cfg.rate_limit_import,
            sessions: DashMap::new(),
            challenges: DashMap::new(),
            failures: DashMap::new(),
            rate_windows: DashMap::new(),
        }
    }

    pub fn new_session(&self, client_ip: &str, ua_hash: &str) -> (SessionInfo, String) {
        let now = Instant::now();
        self.sessions.retain(|_, s| {
            now.duration_since(s.last_seen) <= self.idle_limit
                && now.duration_since(s.created_at) <= self.abs_limit
        });
        while self.sessions.len() >= self.max_concurrent {
            let oldest = self
                .sessions
                .iter()
                .min_by_key(|e| e.value().last_seen)
                .map(|e| e.key().clone());
            match oldest {
                Some(k) => {
                    self.sessions.remove(&k);
                }
                None => break,
            }
        }
        let session_id = random_hex(32);
        let csrf_token = random_hex(32);
        let info = SessionInfo {
            session_id: session_id.clone(),
            csrf_token,
            profile: "pengendalian".to_string(),
            client_ip: client_ip.to_string(),
            ua_hash: ua_hash.to_string(),
            created_at: now,
            last_seen: now,
        };
        self.sessions.insert(session_id.clone(), info.clone());
        (info, new_signed_token(&self.app_key, &session_id))
    }

    pub fn get_valid_session(
        &self,
        signed_cookie: &str,
        client_ip: &str,
        ua_hash: &str,
    ) -> Option<SessionInfo> {
        let sid = verify_signed_token(&self.app_key, signed_cookie)?;
        if sid.len() != 64 {
            return None;
        }
        let now = Instant::now();
        let mut entry = self.sessions.get_mut(&sid)?;
        if now.duration_since(entry.last_seen) > self.idle_limit
            || now.duration_since(entry.created_at) > self.abs_limit
        {
            drop(entry);
            self.sessions.remove(&sid);
            return None;
        }
        if !client_ip.is_empty() && entry.client_ip != client_ip {
            return None;
        }
        if !constant_time_eq(&entry.ua_hash, ua_hash) {
            return None;
        }
        entry.last_seen = now;
        Some(entry.clone())
    }

    pub fn remove_session(&self, signed_cookie: &str) {
        if let Some(sid) = verify_signed_token(&self.app_key, signed_cookie) {
            self.sessions.remove(&sid);
        }
    }

    pub fn new_preauth_csrf(&self) -> (String, String) {
        let raw = random_hex(32);
        let cookie = new_signed_token(&self.app_key, &raw);
        (raw, cookie)
    }

    pub fn verify_preauth_csrf(&self, cookie_val: &str, header_tok: &str) -> bool {
        if cookie_val.is_empty() || header_tok.is_empty() {
            return false;
        }
        let Some(verified) = verify_signed_token(&self.app_key, cookie_val) else {
            return false;
        };
        verified.len() == 64 && constant_time_eq(&verified, header_tok.trim())
    }

    pub fn new_challenge(
        &self,
        client_ip: &str,
        ua_hash: &str,
        csrf_token: &str,
        params: &ChallengeParams,
    ) -> AuthChallengeResponse {
        let now = Instant::now();
        let ttl = Duration::from_secs(60);
        self.challenges
            .retain(|_, c| now.duration_since(c.created_at) <= ttl);
        while self.challenges.len() >= 64 {
            let oldest = self
                .challenges
                .iter()
                .min_by_key(|e| e.value().created_at)
                .map(|e| e.key().clone());
            match oldest {
                Some(k) => {
                    self.challenges.remove(&k);
                }
                None => break,
            }
        }
        let challenge_id = random_hex(16);
        let nonce = random_hex(32);
        self.challenges.insert(
            challenge_id.clone(),
            AuthChallengeEntry {
                nonce: nonce.clone(),
                client_ip: client_ip.to_string(),
                ua_hash: ua_hash.to_string(),
                csrf_token: csrf_token.to_string(),
                created_at: now,
            },
        );
        AuthChallengeResponse {
            challenge_id,
            challenge: nonce,
            mode: params.mode.clone(),
            salt: params.salt.clone(),
            iterations: params.iterations,
        }
    }

    pub fn consume_challenge(
        &self,
        challenge_id: &str,
        client_ip: &str,
        ua_hash: &str,
        csrf_token: &str,
    ) -> Option<AuthChallengeEntry> {
        if challenge_id.is_empty() {
            return None;
        }
        let (_, ch) = self.challenges.remove(challenge_id)?;
        if Instant::now().duration_since(ch.created_at) > Duration::from_secs(60) {
            return None;
        }
        if !client_ip.is_empty() && ch.client_ip != client_ip {
            return None;
        }
        if !constant_time_eq(&ch.ua_hash, ua_hash) || !constant_time_eq(&ch.csrf_token, csrf_token) {
            return None;
        }
        Some(ch)
    }

    pub fn lock_remaining_sec(&self, client_ip: &str) -> u64 {
        if client_ip.is_empty() {
            return 0;
        }
        let now = Instant::now();
        let mut remove = false;
        let mut rem = 0u64;
        if let Some(mut e) = self.failures.get_mut(client_ip) {
            if let Some(until) = e.lock_until {
                if until > now {
                    rem = until.duration_since(now).as_secs_f64().ceil() as u64;
                } else if now.duration_since(e.last_fail) > self.lockout_reset {
                    remove = true;
                } else {
                    e.lock_until = None;
                }
            }
        }
        if remove {
            self.failures.remove(client_ip);
        }
        rem
    }

    pub fn register_failure(&self, client_ip: &str) -> FailureResult {
        let now = Instant::now();
        let mut count = 1u32;
        if let Some(prev) = self.failures.get(client_ip) {
            if now.duration_since(prev.last_fail) < self.lockout_reset {
                count = prev.count.saturating_add(1);
            }
        }
        let mut retry_after = 0u64;
        let mut lock_until = None;
        for (attempts, secs) in &self.lockout_tiers {
            if count >= *attempts {
                retry_after = *secs;
                lock_until = Some(now + Duration::from_secs(*secs));
                break;
            }
        }
        self.failures.insert(
            client_ip.to_string(),
            FailureEntry {
                count,
                last_fail: now,
                lock_until,
            },
        );
        FailureResult {
            count,
            remaining: 5u32.saturating_sub(count),
            retry_after,
        }
    }

    pub fn clear_failure(&self, client_ip: &str) {
        if !client_ip.is_empty() {
            self.failures.remove(client_ip);
        }
    }

    /// Returns Ok(()) if allowed, or Err(retry_after_secs) if rate-limited.
    pub fn check_rate_limit(&self, bucket: &str, client_ip: &str) -> Result<(), u64> {
        let limit = match bucket {
            "auth" => self.rate_auth,
            "import" => self.rate_import,
            _ => self.rate_api,
        };
        let window = Duration::from_secs(60);
        let now = Instant::now();
        let key = format!("{}:{}", bucket, client_ip);
        let mut dq = self.rate_windows.entry(key).or_default();
        while let Some(&front) = dq.front() {
            if now.duration_since(front) > window {
                dq.pop_front();
            } else {
                break;
            }
        }
        if dq.len() >= limit {
            let retry = dq
                .front()
                .map(|&f| window.saturating_sub(now.duration_since(f)).as_secs_f64().ceil() as u64)
                .unwrap_or(1)
                .max(1);
            return Err(retry);
        }
        dq.push_back(now);
        Ok(())
    }
}

// ===== Tamper-Evident Audit Logger =====

struct AuditChainState {
    seq: u64,
    last_hash: String,
}

pub struct AuditLogger {
    app_key: String,
    audit_path: PathBuf,
    security_path: PathBuf,
    error_path: PathBuf,
    state: Mutex<AuditChainState>,
}

#[derive(Serialize)]
struct AuditEntryOut<'a> {
    ts: &'a str,
    seq: u64,
    event: &'a str,
    ip: &'a str,
    method: &'a str,
    path: &'a str,
    status: u16,
    detail: &'a serde_json::Value,
    prev_hash: &'a str,
    hash: &'a str,
}

#[derive(Deserialize)]
struct AuditEntryVerify {
    ts: String,
    seq: u64,
    event: String,
    ip: String,
    method: String,
    path: String,
    status: u16,
    detail: Box<RawValue>,
    prev_hash: String,
    hash: String,
}

#[derive(Debug)]
pub struct AuditVerifyResult {
    pub valid: bool,
    pub entries: usize,
    pub message: String,
}

impl AuditLogger {
    pub fn new(cfg: &Config) -> Self {
        let (seq, last_hash) = read_last_audit_state(&cfg.audit_log_path);
        Self {
            app_key: cfg.app_key.clone(),
            audit_path: cfg.audit_log_path.clone(),
            security_path: cfg.security_log_path.clone(),
            error_path: cfg.error_log_path.clone(),
            state: Mutex::new(AuditChainState { seq, last_hash }),
        }
    }

    pub fn log(
        &self,
        event: &str,
        ip: &str,
        path: &str,
        method: &str,
        status: u16,
        detail: serde_json::Value,
    ) {
        let Ok(mut st) = self.state.lock() else {
            return;
        };
        if let Some(parent) = self.audit_path.parent() {
            let _ = fs::create_dir_all(parent);
        }
        let seq = st.seq + 1;
        let ts = Utc::now().format("%Y-%m-%dT%H:%M:%S%.3fZ").to_string();
        let prev_hash = if st.last_hash.is_empty() {
            "0".repeat(64)
        } else {
            st.last_hash.clone()
        };
        let detail_json = serde_json::to_string(&detail).unwrap_or_else(|_| "{}".to_string());
        let chain_input = format!(
            "{}|{}|{}|{}|{}|{}|{}|{}|{}",
            seq, ts, event, ip, method, path, status, prev_hash, detail_json
        );
        let hash = hmac_sha256_hex(&self.app_key, &chain_input);
        let entry = AuditEntryOut {
            ts: &ts,
            seq,
            event,
            ip,
            method,
            path,
            status,
            detail: &detail,
            prev_hash: &prev_hash,
            hash: &hash,
        };
        if let Ok(mut line) = serde_json::to_string(&entry) {
            line.push('\n');
            if let Ok(mut f) = OpenOptions::new()
                .create(true)
                .append(true)
                .open(&self.audit_path)
            {
                let _ = f.write_all(line.as_bytes());
            }
            st.seq = seq;
            st.last_hash = hash;
        }
    }

    pub fn security(&self, level: &str, code: &str, ip: &str, msg: &str) {
        if let Some(parent) = self.security_path.parent() {
            let _ = fs::create_dir_all(parent);
        }
        let ts = Utc::now().format("%Y-%m-%dT%H:%M:%S%.3fZ").to_string();
        let line = format!("[{}] [{}] [{}] ip={} msg={}\n", ts, level, code, ip, msg);
        if let Ok(mut f) = OpenOptions::new()
            .create(true)
            .append(true)
            .open(&self.security_path)
        {
            let _ = f.write_all(line.as_bytes());
        }
    }

    pub fn error(&self, context: &str, msg: &str) {
        if let Some(parent) = self.error_path.parent() {
            let _ = fs::create_dir_all(parent);
        }
        let ts = Utc::now().format("%Y-%m-%dT%H:%M:%S%.3fZ").to_string();
        let line = format!("[{}] [{}] {}\n", ts, context, msg);
        if let Ok(mut f) = OpenOptions::new()
            .create(true)
            .append(true)
            .open(&self.error_path)
        {
            let _ = f.write_all(line.as_bytes());
        }
    }

    pub fn verify(&self) -> AuditVerifyResult {
        if !self.audit_path.is_file() {
            return AuditVerifyResult {
                valid: true,
                entries: 0,
                message: "Belum ada file audit.log (bersih).".to_string(),
            };
        }
        let Ok(file) = File::open(&self.audit_path) else {
            return AuditVerifyResult {
                valid: false,
                entries: 0,
                message: "Gagal membuka audit.log.".to_string(),
            };
        };
        let reader = BufReader::new(file);
        let mut expected_prev = "0".repeat(64);
        let mut expected_seq = 1u64;
        let mut checked = 0usize;

        for (idx, line_res) in reader.lines().enumerate() {
            let Ok(raw) = line_res else {
                return AuditVerifyResult {
                    valid: false,
                    entries: checked,
                    message: format!("Gagal membaca baris {}.", idx + 1),
                };
            };
            let trimmed = raw.trim_start_matches('\u{feff}').trim();
            if trimmed.is_empty() {
                continue;
            }
            let entry: AuditEntryVerify = match serde_json::from_str(trimmed) {
                Ok(e) => e,
                Err(e) => {
                    return AuditVerifyResult {
                        valid: false,
                        entries: checked,
                        message: format!("JSON audit korup pada baris {}: {}", idx + 1, e),
                    }
                }
            };
            if entry.seq != expected_seq || !constant_time_eq(&entry.prev_hash, &expected_prev) {
                return AuditVerifyResult {
                    valid: false,
                    entries: checked,
                    message: format!("Rantai audit putus pada baris {} (seq={}).", idx + 1, entry.seq),
                };
            }
            let input = format!(
                "{}|{}|{}|{}|{}|{}|{}|{}|{}",
                entry.seq,
                entry.ts,
                entry.event,
                entry.ip,
                entry.method,
                entry.path,
                entry.status,
                entry.prev_hash,
                entry.detail.get()
            );
            let recomputed = hmac_sha256_hex(&self.app_key, &input);
            if !constant_time_eq(&entry.hash.to_ascii_lowercase(), &recomputed.to_ascii_lowercase()) {
                return AuditVerifyResult {
                    valid: false,
                    entries: checked,
                    message: format!("HMAC audit tidak valid pada baris {} (seq={}).", idx + 1, entry.seq),
                };
            }
            expected_prev = entry.hash;
            expected_seq += 1;
            checked += 1;
        }

        AuditVerifyResult {
            valid: true,
            entries: checked,
            message: format!("Seluruh {} entri audit log terverifikasi utuh.", checked),
        }
    }
}

fn read_last_audit_state(path: &Path) -> (u64, String) {
    let Ok(content) = fs::read_to_string(path) else {
        return (0, "0".repeat(64));
    };
    for raw in content.lines().rev() {
        let trimmed = raw.trim_start_matches('\u{feff}').trim();
        if trimmed.is_empty() {
            continue;
        }
        if let Ok(v) = serde_json::from_str::<serde_json::Value>(trimmed) {
            let seq = v.get("seq").and_then(|x| x.as_u64()).unwrap_or(0);
            let hash = v
                .get("hash")
                .and_then(|x| x.as_str())
                .filter(|s| !s.is_empty())
                .map(|s| s.to_string())
                .unwrap_or_else(|| "0".repeat(64));
            return (seq, hash);
        }
    }
    (0, "0".repeat(64))
}

// ===== Backup & CSV Integrity Manifest =====

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IntegrityManifest {
    pub file: String,
    pub sha256: String,
    pub bytes: u64,
    pub records: usize,
    pub updated_at: String,
    pub hmac: String,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct IntegrityCheckResult {
    pub valid: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub sha256: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub bytes: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub records: Option<usize>,
    pub message: String,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BackupMeta {
    pub file_name: String,
    pub bytes: u64,
    pub sha256: String,
    pub created_at: String,
}

pub fn update_integrity_manifest(cfg: &Config, record_count: usize) -> Result<IntegrityManifest, String> {
    if let Some(parent) = cfg.integrity_manifest_path.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let sha256 = file_sha256_hex(&cfg.csv_path)?;
    let bytes = fs::metadata(&cfg.csv_path).map_err(|e| e.to_string())?.len();
    let hmac = hmac_sha256_hex(&cfg.app_key, &format!("{}|{}|{}", sha256, bytes, record_count));
    let manifest = IntegrityManifest {
        file: cfg.db_file_name.clone(),
        sha256,
        bytes,
        records: record_count,
        updated_at: Utc::now().to_rfc3339(),
        hmac,
    };
    let json = serde_json::to_string(&manifest).map_err(|e| e.to_string())?;
    fs::write(&cfg.integrity_manifest_path, json.as_bytes()).map_err(|e| e.to_string())?;
    Ok(manifest)
}

pub fn verify_database_integrity(cfg: &Config, current_records: usize) -> IntegrityCheckResult {
    if !cfg.csv_path.is_file() {
        return IntegrityCheckResult {
            valid: false,
            sha256: None,
            bytes: None,
            records: None,
            message: format!("File database CSV tidak ditemukan: {}", cfg.csv_path.display()),
        };
    }
    let actual_sha = match file_sha256_hex(&cfg.csv_path) {
        Ok(s) => s,
        Err(e) => {
            return IntegrityCheckResult {
                valid: false,
                sha256: None,
                bytes: None,
                records: None,
                message: e,
            }
        }
    };
    let bytes = fs::metadata(&cfg.csv_path).map(|m| m.len()).unwrap_or(0);

    if !cfg.integrity_manifest_path.is_file() {
        let _ = update_integrity_manifest(cfg, current_records);
        return IntegrityCheckResult {
            valid: true,
            sha256: Some(actual_sha),
            bytes: Some(bytes),
            records: Some(current_records),
            message: format!("Manifest integritas baru dibuat ({} catatan).", current_records),
        };
    }

    let Ok(raw) = fs::read_to_string(&cfg.integrity_manifest_path) else {
        return IntegrityCheckResult {
            valid: false,
            sha256: Some(actual_sha),
            bytes: Some(bytes),
            records: Some(current_records),
            message: "Gagal membaca manifest integritas.".to_string(),
        };
    };
    let Ok(m) = serde_json::from_str::<IntegrityManifest>(raw.trim_start_matches('\u{feff}')) else {
        return IntegrityCheckResult {
            valid: false,
            sha256: Some(actual_sha),
            bytes: Some(bytes),
            records: Some(current_records),
            message: "Format manifest integritas tidak valid.".to_string(),
        };
    };
    let recomputed = hmac_sha256_hex(&cfg.app_key, &format!("{}|{}|{}", m.sha256, m.bytes, m.records));
    if !constant_time_eq(&m.hmac.to_ascii_lowercase(), &recomputed.to_ascii_lowercase()) {
        return IntegrityCheckResult {
            valid: false,
            sha256: Some(actual_sha),
            bytes: Some(bytes),
            records: Some(current_records),
            message: "PERINGATAN: Signature HMAC manifest integritas tidak valid.".to_string(),
        };
    }
    if !constant_time_eq(&actual_sha.to_ascii_lowercase(), &m.sha256.to_ascii_lowercase()) {
        return IntegrityCheckResult {
            valid: false,
            sha256: Some(actual_sha),
            bytes: Some(bytes),
            records: Some(current_records),
            message: format!(
                "PERINGATAN: File CSV berubah di luar aplikasi (catatan saat ini: {}, manifest: {}).",
                current_records, m.records
            ),
        };
    }

    IntegrityCheckResult {
        valid: true,
        sha256: Some(actual_sha),
        bytes: Some(bytes),
        records: Some(current_records),
        message: format!(
            "Integritas database CSV terverifikasi ({} catatan, SHA-256 cocok).",
            current_records
        ),
    }
}

pub fn create_backup(
    cfg: &Config,
    audit: &AuditLogger,
    reason: &str,
    actor_ip: &str,
) -> Result<BackupMeta, String> {
    if !cfg.csv_path.is_file() {
        return Err("File database CSV tidak ditemukan untuk dibackup.".to_string());
    }
    fs::create_dir_all(&cfg.backup_dir).map_err(|e| e.to_string())?;
    let mut safe_reason: String = reason
        .to_lowercase()
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_')
        .collect();
    if safe_reason.is_empty() {
        safe_reason = "manual".to_string();
    }
    let file_name = format!("bhp-{}-{}.csv", Local::now().format("%Y%m%d-%H%M%S-%3f"), safe_reason);
    let dest = cfg.backup_dir.join(&file_name);
    fs::copy(&cfg.csv_path, &dest).map_err(|e| e.to_string())?;
    let meta = fs::metadata(&dest).map_err(|e| e.to_string())?;
    let sha256 = file_sha256_hex(&dest)?;
    let bytes = meta.len();
    let created_at = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .and_then(|d| DateTime::from_timestamp(d.as_secs() as i64, d.subsec_nanos()))
        .map(|dt| dt.to_rfc3339())
        .unwrap_or_else(|| Utc::now().to_rfc3339());

    if let Ok(entries) = fs::read_dir(&cfg.backup_dir) {
        let mut files: Vec<(PathBuf, std::time::SystemTime)> = entries
            .flatten()
            .filter_map(|e| {
                let n = e.file_name().to_string_lossy().to_string();
                if n.starts_with("bhp-") && n.ends_with(".csv") {
                    let p = e.path();
                    let t = fs::metadata(&p).ok()?.modified().unwrap_or(UNIX_EPOCH);
                    Some((p, t))
                } else {
                    None
                }
            })
            .collect();
        files.sort_by(|a, b| b.1.cmp(&a.1));
        for (old, _) in files.into_iter().skip(cfg.max_backup_files) {
            let _ = fs::remove_file(old);
        }
    }

    audit.log(
        "BACKUP_CREATED",
        actor_ip,
        "/api/consumables/backups",
        "POST",
        200,
        serde_json::json!({ "file": file_name, "reason": safe_reason, "bytes": bytes, "sha256": sha256 }),
    );
    Ok(BackupMeta {
        file_name,
        bytes,
        sha256,
        created_at,
    })
}

pub fn list_backups(cfg: &Config) -> Vec<BackupMeta> {
    let Ok(entries) = fs::read_dir(&cfg.backup_dir) else {
        return Vec::new();
    };
    let mut out: Vec<(BackupMeta, std::time::SystemTime)> = entries
        .flatten()
        .filter_map(|e| {
            let name = e.file_name().to_string_lossy().to_string();
            if !(name.starts_with("bhp-") && name.ends_with(".csv")) {
                return None;
            }
            let p = e.path();
            let meta = fs::metadata(&p).ok()?;
            let t = meta.modified().unwrap_or(UNIX_EPOCH);
            let sha256 = file_sha256_hex(&p).unwrap_or_default();
            let created_at = t
                .duration_since(UNIX_EPOCH)
                .ok()
                .and_then(|d| DateTime::from_timestamp(d.as_secs() as i64, d.subsec_nanos()))
                .map(|dt| dt.to_rfc3339())
                .unwrap_or_default();
            Some((
                BackupMeta {
                    file_name: name,
                    bytes: meta.len(),
                    sha256,
                    created_at,
                },
                t,
            ))
        })
        .collect();
    out.sort_by(|a, b| b.1.cmp(&a.1));
    out.into_iter().map(|(m, _)| m).collect()
}
