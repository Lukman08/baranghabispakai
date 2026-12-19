pub mod config;
pub mod model;
pub mod security;
pub mod storage;
pub mod web;

#[cfg(test)]
mod tests {
    use super::model::{
        normalize_date_value, protect_csv_formula_cell, validate_and_convert,
        SaveConsumablePayload,
    };
    use super::security::{
        hmac_sha256_hex_from_key_bytes, new_pbkdf2_password_hash, verify_pbkdf2_password_hash,
        AuthState, ChallengeParams,
    };
    use super::storage::{read_csv_str_with_meta, records_to_csv_bytes};
    use base64::{engine::general_purpose::STANDARD as B64, Engine as _};

    #[test]
    fn test_validate_multimode_records() {
        // batch with empty roomUnit
        let r1 = validate_and_convert(&SaveConsumablePayload {
            insert_mode: Some("batch".into()),
            year: Some(serde_json::json!(2026)),
            month: Some(serde_json::json!(2)),
            received_date: Some("2026-02-02".into()),
            item_name: Some("MOUSE USB".into()),
            quantity: Some(serde_json::json!("5")),
            room_unit: Some("".into()),
            ..Default::default()
        })
        .unwrap();
        assert_eq!(r1.received_date, "2026-02-02");
        assert_eq!(r1.room_unit, "");
        assert_eq!(r1.sheet_name, "Feb26");

        // item with empty receivedDate and empty roomUnit
        let r2 = validate_and_convert(&SaveConsumablePayload {
            insert_mode: Some("item".into()),
            year: Some(serde_json::json!(2026)),
            month: Some(serde_json::json!(2)),
            received_date: Some("".into()),
            item_name: Some("KEYBOARD".into()),
            quantity: Some(serde_json::json!(2)),
            ..Default::default()
        })
        .unwrap();
        assert_eq!(r2.received_date, "");
        assert_eq!(r2.item_name, "KEYBOARD");

        // subrow with literal Excel text
        let r3 = validate_and_convert(&SaveConsumablePayload {
            insert_mode: Some("subrow".into()),
            year: Some(serde_json::json!(2026)),
            month: Some(serde_json::json!(1)),
            received_date: Some("STOK SISA THN 2025".into()),
            room_unit: Some("IT".into()),
            ..Default::default()
        })
        .unwrap();
        assert_eq!(r3.received_date, "STOK SISA THN 2025");
        assert_eq!(r3.item_name, "");

        // empty subrow rejected
        let r4 = validate_and_convert(&SaveConsumablePayload {
            insert_mode: Some("subrow".into()),
            year: Some(serde_json::json!(2026)),
            month: Some(serde_json::json!(1)),
            ..Default::default()
        });
        assert!(r4.is_err());
    }

    #[test]
    fn test_dates_and_csv_formula_protection() {
        assert_eq!(normalize_date_value("02/02/2026"), "2026-02-02");
        assert_eq!(normalize_date_value("02 Februari 2026"), "2026-02-02");
        assert_eq!(normalize_date_value("STOK SISA THN 2025"), "STOK SISA THN 2025");
        assert_eq!(normalize_date_value("9//14"), "9//14");

        assert_eq!(protect_csv_formula_cell("=SUM(A1)"), "'=SUM(A1)");
        assert_eq!(protect_csv_formula_cell("+cmd"), "'+cmd");
        assert_eq!(protect_csv_formula_cell("@foo"), "'@foo");
        assert_eq!(protect_csv_formula_cell("-bad"), "'-bad");
        assert_eq!(protect_csv_formula_cell("-12.5"), "-12.5");
        assert_eq!(protect_csv_formula_cell("MOUSE"), "MOUSE");
    }

    #[test]
    fn test_pbkdf2_hmac_and_challenge_anti_replay() {
        let encoded = new_pbkdf2_password_hash("Rahasia123", 10_000);
        assert!(verify_pbkdf2_password_hash("Rahasia123", &encoded));
        assert!(!verify_pbkdf2_password_hash("Salah", &encoded));

        let parts: Vec<&str> = encoded.split('$').collect();
        let kb = B64.decode(parts[3]).unwrap();
        let mac1 = hmac_sha256_hex_from_key_bytes(&kb, "nonce:csrf");
        let mac2 = hmac_sha256_hex_from_key_bytes(&kb, "nonce:csrf");
        assert_eq!(mac1.len(), 64);
        assert_eq!(mac1, mac2);

        let mut cfg = super::config::Config {
            app_name: "Test".into(),
            app_slug: "test".into(),
            version: "3.0.0".into(),
            api_version: 5,
            host: "127.0.0.1".into(),
            port: 18765,
            app_key: "ab".repeat(32),
            root_path: std::env::temp_dir(),
            db_file_name: "t.csv".into(),
            csv_path: std::env::temp_dir().join("t.csv"),
            integrity_manifest_path: std::env::temp_dir().join("i.json"),
            backup_dir: std::env::temp_dir(),
            max_backup_files: 5,
            lock_retry_count: 1,
            lock_retry_delay_ms: 10,
            allowed_hosts: vec!["127.0.0.1".into()],
            session_cookie_name: "bhp_sess".into(),
            csrf_cookie_name: "bhp_csrf".into(),
            session_idle_minutes: 10,
            session_absolute_hours: 8,
            max_concurrent_sessions: 5,
            pbkdf2_iterations: 10_000,
            legacy_sha256_hash: String::new(),
            credentials_path: std::env::temp_dir().join("c.json"),
            audit_log_path: std::env::temp_dir().join("a.log"),
            security_log_path: std::env::temp_dir().join("s.log"),
            error_log_path: std::env::temp_dir().join("e.log"),
            active_port_path: std::env::temp_dir().join("p.txt"),
            lockout_tiers: vec![(5, 60)],
            lockout_reset_minutes: 30,
            rate_limit_api: 120,
            rate_limit_auth: 20,
            rate_limit_import: 10,
            max_body_bytes: 1_048_576,
            xlsx_max_entries: 100,
            xlsx_max_entry_bytes: 1_048_576,
            xlsx_max_total_bytes: 2_097_152,
            public_assets: vec![],
            protected_assets: vec![],
        };
        cfg.app_key = "cd".repeat(32);

        let auth = AuthState::new(&cfg);
        let ch = auth.new_challenge(
            "127.0.0.1",
            "ua1",
            "csrf1",
            &ChallengeParams {
                mode: "pbkdf2".into(),
                iterations: 10_000,
                salt: parts[2].into(),
                key_bytes: kb,
            },
        );
        assert!(auth.consume_challenge(&ch.challenge_id, "127.0.0.1", "ua1", "csrf1").is_some());
        // Replay must fail
        assert!(auth.consume_challenge(&ch.challenge_id, "127.0.0.1", "ua1", "csrf1").is_none());
    }

    #[test]
    fn test_csv_roundtrip_and_export_sanitization() {
        let rec = validate_and_convert(&SaveConsumablePayload {
            id: Some("rec-0001".into()),
            insert_mode: Some("batch".into()),
            year: Some(serde_json::json!(2026)),
            month: Some(serde_json::json!(1)),
            received_date: Some("2026-01-10".into()),
            item_name: Some("=EVIL()".into()),
            quantity: Some(serde_json::json!("2")),
            room_unit: Some("IT".into()),
            ..Default::default()
        })
        .unwrap();
        let exported = String::from_utf8(records_to_csv_bytes(&[rec.clone()], true)).unwrap();
        assert!(exported.contains("\"'=EVIL()\""));

        let raw = String::from_utf8(records_to_csv_bytes(&[rec], false)).unwrap();
        let parsed = read_csv_str_with_meta(&raw, "", 0, 0).unwrap();
        assert_eq!(parsed.len(), 1);
        assert_eq!(parsed[0].record.item_name, "=EVIL()");
        assert_eq!(parsed[0].record.id, "rec-0001");
    }
}
