use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};

use crate::security::random_hex;

pub const CSV_HEADERS: [&str; 11] = [
    "No",
    "Sheet",
    "Tahun",
    "Bulan",
    "Tgl Terima",
    "Nama Barang",
    "Jumlah Unit",
    "Ruangan/Unit",
    "Tgl Pemasangan",
    "Keterangan",
    "ID",
];

#[derive(Clone, Debug)]
pub struct Config {
    // App
    pub app_name: String,
    pub app_slug: String,
    pub version: String,
    pub api_version: u32,
    pub host: String,
    pub port: u16,
    pub app_key: String,
    pub root_path: PathBuf,

    // Database & Storage
    pub db_file_name: String,
    pub csv_path: PathBuf,
    pub integrity_manifest_path: PathBuf,
    pub backup_dir: PathBuf,
    pub max_backup_files: usize,
    pub lock_retry_count: usize,
    pub lock_retry_delay_ms: u64,

    // Security
    pub allowed_hosts: Vec<String>,
    pub session_cookie_name: String,
    pub csrf_cookie_name: String,
    pub session_idle_minutes: u64,
    pub session_absolute_hours: u64,
    pub max_concurrent_sessions: usize,
    pub pbkdf2_iterations: u32,
    pub legacy_sha256_hash: String,
    pub credentials_path: PathBuf,
    pub audit_log_path: PathBuf,
    pub security_log_path: PathBuf,
    pub error_log_path: PathBuf,
    pub active_port_path: PathBuf,
    pub lockout_tiers: Vec<(u32, u64)>,
    pub lockout_reset_minutes: u64,
    pub rate_limit_api: usize,
    pub rate_limit_auth: usize,
    pub rate_limit_import: usize,
    pub max_body_bytes: usize,

    // XLSX Zip-Bomb limits
    pub xlsx_max_entries: usize,
    pub xlsx_max_entry_bytes: u64,
    pub xlsx_max_total_bytes: u64,

    // Static assets (relative to web/, served at /assets/...)
    pub public_assets: Vec<&'static str>,
    pub protected_assets: Vec<&'static str>,
}

impl Config {
    pub fn load(root_path: PathBuf) -> Result<Self, String> {
        let storage_dir = root_path.join("storage");
        for sub in ["backups", "framework", "logs"] {
            let dir = storage_dir.join(sub);
            fs::create_dir_all(&dir)
                .map_err(|e| format!("Gagal membuat direktori {}: {}", dir.display(), e))?;
        }

        let env_path = root_path.join(".env");
        let env_example = root_path.join(".env.example");
        if !env_path.is_file() {
            if env_example.is_file() {
                fs::copy(&env_example, &env_path)
                    .map_err(|e| format!("Gagal menyalin .env.example ke .env: {}", e))?;
            } else {
                return Err("File .env maupun .env.example tidak ditemukan.".to_string());
            }
        }

        let mut env = read_dotenv(&env_path)?;
        let key_ok = env
            .get("APP_KEY")
            .map(|v| v.trim().len() >= 32)
            .unwrap_or(false);
        if !key_ok {
            let new_key = random_hex(32);
            update_dotenv_key(&env_path, "APP_KEY", &new_key)?;
            env.insert("APP_KEY".to_string(), new_key);
        }

        let framework_dir = storage_dir.join("framework");
        let logs_dir = storage_dir.join("logs");
        let db_file_name = "pengendalianbaranghabispakai.csv".to_string();

        Ok(Self {
            app_name: get_str(
                &env,
                "APP_NAME",
                "Pengendalian Barang Habis Pakai — Instalasi IT",
            ),
            app_slug: "baranghabispakai".to_string(),
            version: "3.0.0".to_string(),
            api_version: 5,
            host: get_str(&env, "APP_HOST", "127.0.0.1"),
            port: get_u64(&env, "APP_PORT", 8765, 1024, 65535) as u16,
            app_key: get_str(&env, "APP_KEY", ""),
            csv_path: root_path.join("database").join(&db_file_name),
            integrity_manifest_path: framework_dir.join("integrity.json"),
            backup_dir: storage_dir.join("backups"),
            max_backup_files: get_u64(&env, "BACKUP_MAX_FILES", 30, 5, 200) as usize,
            lock_retry_count: 3,
            lock_retry_delay_ms: 80,
            db_file_name,
            root_path,

            allowed_hosts: vec![
                "localhost".to_string(),
                "127.0.0.1".to_string(),
                "[::1]".to_string(),
            ],
            session_cookie_name: get_str(&env, "SESSION_COOKIE_NAME", "bhp_sess"),
            csrf_cookie_name: get_str(&env, "CSRF_COOKIE_NAME", "bhp_csrf"),
            session_idle_minutes: get_u64(&env, "SESSION_IDLE_MINUTES", 10, 1, 240),
            session_absolute_hours: get_u64(&env, "SESSION_ABSOLUTE_HOURS", 8, 1, 24),
            max_concurrent_sessions: get_u64(&env, "SESSION_MAX_CONCURRENT", 20, 1, 200) as usize,
            pbkdf2_iterations: get_u64(&env, "AUTH_PBKDF2_ITERATIONS", 100_000, 10_000, 500_000)
                as u32,
            legacy_sha256_hash: env
                .get("AUTH_LEGACY_SHA256")
                .map(|s| s.trim().to_ascii_lowercase())
                .unwrap_or_default(),
            credentials_path: framework_dir.join("credentials.json"),
            audit_log_path: logs_dir.join("audit.log"),
            security_log_path: logs_dir.join("security.log"),
            error_log_path: logs_dir.join("error.log"),
            active_port_path: framework_dir.join("active-port.txt"),
            lockout_tiers: vec![(10, 600), (8, 180), (5, 60)],
            lockout_reset_minutes: 30,
            rate_limit_api: get_u64(&env, "RATE_LIMIT_API_PER_MIN", 120, 10, 2000) as usize,
            rate_limit_auth: get_u64(&env, "RATE_LIMIT_AUTH_PER_MIN", 20, 3, 100) as usize,
            rate_limit_import: get_u64(&env, "RATE_LIMIT_IMPORT_PER_MIN", 10, 2, 100) as usize,
            max_body_bytes: get_u64(&env, "MAX_BODY_BYTES", 10_485_760, 1_048_576, 52_428_800)
                as usize,

            xlsx_max_entries: 100,
            xlsx_max_entry_bytes: 15_728_640,
            xlsx_max_total_bytes: 31_457_280,

            public_assets: vec!["js/theme-init.js", "css/login.css", "js/login.js"],
            protected_assets: vec!["css/consumables.css", "js/consumables.js"],
        })
    }
}

pub fn read_dotenv(path: &Path) -> Result<HashMap<String, String>, String> {
    let content = fs::read_to_string(path)
        .map_err(|e| format!("Gagal membaca {}: {}", path.display(), e))?;
    let mut map = HashMap::new();
    for raw in content.lines() {
        let line = raw.trim_start_matches('\u{feff}').trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if let Some((k, v)) = line.split_once('=') {
            let key = k.trim().to_string();
            let mut val = v.trim().to_string();
            if val.len() >= 2
                && ((val.starts_with('"') && val.ends_with('"'))
                    || (val.starts_with('\'') && val.ends_with('\'')))
            {
                val = val[1..val.len() - 1].to_string();
            }
            map.insert(key, val);
        }
    }
    Ok(map)
}

pub fn update_dotenv_key(path: &Path, key: &str, new_value: &str) -> Result<(), String> {
    let content = fs::read_to_string(path).unwrap_or_default();
    let mut lines: Vec<String> = content.lines().map(|s| s.to_string()).collect();
    let p1 = format!("{}=", key);
    let p2 = format!("{} =", key);
    let mut replaced = false;
    for line in &mut lines {
        let trimmed = line.trim_start();
        if trimmed.starts_with(&p1) || trimmed.starts_with(&p2) {
            *line = format!("{}={}", key, new_value);
            replaced = true;
            break;
        }
    }
    if !replaced {
        lines.push(format!("{}={}", key, new_value));
    }
    let tmp = path.with_extension("env.tmp");
    fs::write(&tmp, format!("{}\r\n", lines.join("\r\n")).as_bytes())
        .map_err(|e| format!("Gagal menulis file sementara .env: {}", e))?;
    if path.is_file() {
        let _ = fs::remove_file(path);
    }
    fs::rename(&tmp, path).map_err(|e| format!("Gagal memperbarui .env: {}", e))?;
    Ok(())
}

fn get_str(map: &HashMap<String, String>, key: &str, default: &str) -> String {
    map.get(key)
        .map(|s| s.trim())
        .filter(|s| !s.is_empty())
        .unwrap_or(default)
        .to_string()
}

fn get_u64(map: &HashMap<String, String>, key: &str, default: u64, min: u64, max: u64) -> u64 {
    map.get(key)
        .and_then(|s| s.trim().parse::<u64>().ok())
        .unwrap_or(default)
        .clamp(min, max)
}
