use baranghabispakai::config::{update_dotenv_key, Config};
use baranghabispakai::security::{
    create_backup, random_hex, set_access_code, verify_database_integrity, AuditLogger,
};
use baranghabispakai::storage::read_csv_file;
use baranghabispakai::web::{build_router, AppState};
use std::env;
use std::fs;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::process::Command;
use tokio::net::TcpListener;

fn find_root_dir() -> PathBuf {
    if let Ok(cwd) = env::current_dir() {
        if cwd.join("web").is_dir() && cwd.join("database").is_dir() {
            return cwd;
        }
    }
    if let Ok(exe) = env::current_exe() {
        for anc in exe.ancestors().skip(1) {
            if anc.join("web").is_dir() && anc.join("database").is_dir() {
                return anc.to_path_buf();
            }
        }
    }
    env::current_dir().unwrap_or_else(|_| PathBuf::from("."))
}

fn print_help() {
    println!("Pengendalian Barang Habis Pakai v3.0.0 (Rust + Axum + Tokio)");
    println!("Pemakaian:");
    println!("  baranghabispakai.exe serve [--port N] [--no-browser]  Jalankan server web lokal (default)");
    println!("  baranghabispakai.exe set-code [--code <kode>]         Set / ubah kode akses (PBKDF2-HMAC-SHA256)");
    println!("  baranghabispakai.exe backup                           Buat snapshot backup CSV manual");
    println!("  baranghabispakai.exe verify                           Verifikasi integritas CSV & audit.log");
    println!("  baranghabispakai.exe keygen                           Rotasi APP_KEY HMAC baru di .env");
    println!("  baranghabispakai.exe help                             Tampilkan bantuan");
}

#[tokio::main]
async fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    let cmd = args
        .first()
        .map(|s| s.to_lowercase())
        .unwrap_or_else(|| "serve".to_string());

    if cmd == "help" || cmd == "--help" || cmd == "-h" {
        print_help();
        return;
    }

    let root = find_root_dir();
    let cfg = match Config::load(root.clone()) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("[ERROR] {}", e);
            std::process::exit(1);
        }
    };

    match cmd.as_str() {
        "serve" => {
            let mut desired_port = cfg.port;
            let mut no_browser = false;
            let mut i = 1;
            while i < args.len() {
                match args[i].as_str() {
                    "--no-browser" | "-NoBrowser" => no_browser = true,
                    "--port" | "-Port" => {
                        if let Some(p) = args.get(i + 1).and_then(|s| s.parse::<u16>().ok()) {
                            desired_port = p;
                            i += 1;
                        }
                    }
                    _ => {}
                }
                i += 1;
            }
            if let Err(e) = run_server(cfg, desired_port, no_browser).await {
                eprintln!("[ERROR] {}", e);
                std::process::exit(1);
            }
        }
        "set-code" => {
            let mut code_opt = None;
            let mut i = 1;
            while i < args.len() {
                if matches!(args[i].as_str(), "--code" | "-Code") {
                    code_opt = args.get(i + 1).cloned();
                    i += 1;
                }
                i += 1;
            }
            let code = match code_opt {
                Some(c) => c,
                None => {
                    let c1 = rpassword::prompt_password("Masukkan kode akses baru (min 4 karakter): ")
                        .unwrap_or_default();
                    let c2 = rpassword::prompt_password("Ulangi kode akses baru: ")
                        .unwrap_or_default();
                    if c1.trim() != c2.trim() {
                        eprintln!("[ERROR] Konfirmasi kode akses tidak cocok.");
                        std::process::exit(1);
                    }
                    c1
                }
            };
            match set_access_code(&cfg, &code) {
                Ok(_) => {
                    let audit = AuditLogger::new(&cfg);
                    audit.log(
                        "CREDENTIAL_UPDATED",
                        "127.0.0.1",
                        "cli:set-code",
                        "CLI",
                        200,
                        serde_json::json!({ "iterations": cfg.pbkdf2_iterations }),
                    );
                    println!(
                        "[OK] Kode akses diperbarui (PBKDF2-HMAC-SHA256, {} iterasi).",
                        cfg.pbkdf2_iterations
                    );
                }
                Err(e) => {
                    eprintln!("[ERROR] {}", e);
                    std::process::exit(1);
                }
            }
        }
        "backup" => {
            let audit = AuditLogger::new(&cfg);
            match create_backup(&cfg, &audit, "cli", "127.0.0.1") {
                Ok(m) => println!("[OK] Backup dibuat: {} ({} bytes)\n     SHA-256: {}", m.file_name, m.bytes, m.sha256),
                Err(e) => {
                    eprintln!("[ERROR] {}", e);
                    std::process::exit(1);
                }
            }
        }
        "verify" => {
            let recs = read_csv_file(&cfg.csv_path, "", 0, 0).unwrap_or_default();
            let db_res = verify_database_integrity(&cfg, recs.len());
            if db_res.valid {
                println!("[OK] {}", db_res.message);
                if let Some(s) = db_res.sha256 {
                    println!("     SHA-256 : {}", s);
                }
            } else {
                eprintln!("[FAIL] {}", db_res.message);
            }
            let audit = AuditLogger::new(&cfg);
            let a_res = audit.verify();
            if a_res.valid {
                println!("[VALID] {}", a_res.message);
            } else {
                eprintln!("[INVALID] {}", a_res.message);
            }
            if !db_res.valid || !a_res.valid {
                std::process::exit(1);
            }
        }
        "keygen" => {
            let new_key = random_hex(32);
            let env_path = cfg.root_path.join(".env");
            if let Err(e) = update_dotenv_key(&env_path, "APP_KEY", &new_key) {
                eprintln!("[ERROR] {}", e);
                std::process::exit(1);
            }
            println!("[OK] APP_KEY baru berhasil ditulis ke .env.");
        }
        other => {
            eprintln!("Perintah tidak dikenal: {}", other);
            print_help();
            std::process::exit(1);
        }
    }
}

async fn run_server(cfg: Config, desired_port: u16, no_browser: bool) -> Result<(), String> {
    let mut bound = None;
    for offset in 0..=20u16 {
        let candidate = desired_port.saturating_add(offset);
        if candidate < 1024 {
            continue;
        }
        let addr: SocketAddr = format!("127.0.0.1:{}", candidate).parse().unwrap();
        match TcpListener::bind(addr).await {
            Ok(l) => {
                bound = Some((l, candidate));
                break;
            }
            Err(_) => continue,
        }
    }
    let Some((listener, port)) = bound else {
        return Err(format!(
            "Tidak dapat membuka port lokal mulai dari {}.",
            desired_port
        ));
    };

    let state = AppState::build(cfg.clone(), port)?;
    let _ = fs::write(&cfg.active_port_path, port.to_string().as_bytes());
    let app = build_router(state.clone());
    let url = format!("http://localhost:{}/", port);

    println!("=============================================================");
    println!("  {} v{}", cfg.app_name, cfg.version);
    println!("  Runtime  : Rust Native (Axum + Tokio + TCP_NODELAY)");
    println!("  URL      : {} (127.0.0.1:{})", url, port);
    println!("  Database : {}", cfg.csv_path.display());
    println!("  Tekan Ctrl+C untuk berhenti.");
    println!("=============================================================");

    if !no_browser {
        let _ = Command::new("cmd").args(["/c", "start", "", &url]).spawn();
    }

    let port_file = cfg.active_port_path.clone();
    let shutdown = async move {
        let _ = tokio::signal::ctrl_c().await;
        let _ = fs::remove_file(&port_file);
    };

    let result = axum::serve(
        listener,
        app.into_make_service_with_connect_info::<SocketAddr>(),
    )
    .with_graceful_shutdown(shutdown)
    .await;

    let _ = fs::remove_file(&cfg.active_port_path);
    result.map_err(|e| format!("Server error: {}", e))
}
