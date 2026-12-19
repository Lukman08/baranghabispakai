use arc_swap::ArcSwap;
use axum::http::HeaderValue;
use brotli::enc::BrotliEncoderParams;
use bytes::Bytes;
use chrono::{Datelike, Utc};
use flate2::write::GzEncoder;
use flate2::Compression;
use quick_xml::events::Event;
use quick_xml::Reader;
use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::{Cursor, Read, Write};
use std::path::Path;
use std::sync::Arc;
use std::time::{Duration, UNIX_EPOCH};
use tokio::sync::Mutex;
use uuid::Uuid;
use zip::ZipArchive;

use crate::config::{Config, CSV_HEADERS};
use crate::model::{
    content_key, excel_serial_to_iso, extract_date_year_month, get_month_name, get_sheet_label,
    is_valid_record_id, normalize_date_value, normalize_record_list, parse_period_from_text,
    protect_csv_formula_cell, remove_control_chars, resolve_month_number, ConsumableRecord,
};
use crate::security::{create_backup, update_integrity_manifest, AuditLogger};

#[derive(Clone, Debug)]
pub struct ImportEntry {
    pub record: ConsumableRecord,
    pub has_explicit_id: bool,
}

pub struct ParsedImport {
    pub entries: Vec<ImportEntry>,
    pub sheets_imported: Vec<String>,
}

#[derive(Clone)]
pub struct ConsumablesCacheEntry {
    pub stamp_nanos: u128,
    pub items: Arc<Vec<ConsumableRecord>>,
    pub raw_json: Bytes,
    pub gzip_json: Option<Bytes>,
    pub brotli_json: Option<Bytes>,
    pub etag: HeaderValue,
}

pub struct CsvRepository {
    cfg: Config,
    cache: ArcSwap<ConsumablesCacheEntry>,
    write_lock: Mutex<()>,
}

impl CsvRepository {
    pub fn new(cfg: &Config) -> Result<Self, String> {
        if let Some(parent) = cfg.csv_path.parent() {
            let _ = fs::create_dir_all(parent);
        }
        if !cfg.csv_path.is_file() {
            let empty = records_to_csv_bytes(&[], false);
            write_bytes_atomic(cfg, &empty)?;
        }
        let stamp = file_mtime_nanos(&cfg.csv_path);
        let items = read_csv_file(&cfg.csv_path, "", 0, 0)?;
        let normalized = normalize_record_list(&items);
        if !cfg.integrity_manifest_path.is_file() {
            let _ = update_integrity_manifest(cfg, normalized.len());
        }
        let entry = build_cache_entry(normalized, stamp)?;
        Ok(Self {
            cfg: cfg.clone(),
            cache: ArcSwap::from_pointee(entry),
            write_lock: Mutex::new(()),
        })
    }

    pub fn get_cache_entry(&self) -> Arc<ConsumablesCacheEntry> {
        let current = self.cache.load_full();
        let disk_stamp = file_mtime_nanos(&self.cfg.csv_path);
        if disk_stamp == 0 || disk_stamp == current.stamp_nanos {
            return current;
        }
        if let Ok(items) = read_csv_file(&self.cfg.csv_path, "", 0, 0) {
            let normalized = normalize_record_list(&items);
            if let Ok(entry) = build_cache_entry(normalized, disk_stamp) {
                let arc = Arc::new(entry);
                self.cache.store(arc.clone());
                return arc;
            }
        }
        current
    }

    pub async fn save_item(
        &self,
        record: ConsumableRecord,
        insert_after_id: &str,
    ) -> Result<(Arc<ConsumablesCacheEntry>, bool), String> {
        let _guard = self.write_lock.lock().await;
        let current = self.get_cache_entry();
        let mut items = (*current.items).clone();
        let mut is_update = false;

        for existing in &mut items {
            if existing.id == record.id {
                *existing = record.clone();
                is_update = true;
                break;
            }
        }
        if !is_update {
            let after = insert_after_id.trim();
            if !after.is_empty() {
                if let Some(pos) = items.iter().position(|r| r.id == after) {
                    items.insert(pos + 1, record);
                } else {
                    items.push(record);
                }
            } else {
                items.push(record);
            }
        }
        let entry = self.commit_unlocked(&items)?;
        Ok((entry, is_update))
    }

    pub async fn delete_item(
        &self,
        id: &str,
        audit: &AuditLogger,
        actor_ip: &str,
    ) -> Result<Option<(Arc<ConsumablesCacheEntry>, ConsumableRecord)>, String> {
        let _guard = self.write_lock.lock().await;
        let current = self.get_cache_entry();
        let mut deleted = None;
        let mut remaining = Vec::with_capacity(current.items.len());

        for item in current.items.iter() {
            if item.id == id && deleted.is_none() {
                deleted = Some(item.clone());
            } else {
                remaining.push(item.clone());
            }
        }
        let Some(deleted_rec) = deleted else {
            return Ok(None);
        };
        let _ = create_backup(&self.cfg, audit, "pre-delete", actor_ip);
        let entry = self.commit_unlocked(&remaining)?;
        Ok(Some((entry, deleted_rec)))
    }

    pub async fn merge_import(
        &self,
        entries: &[ImportEntry],
        audit: &AuditLogger,
        actor_ip: &str,
    ) -> Result<(Arc<ConsumablesCacheEntry>, usize, usize), String> {
        let _guard = self.write_lock.lock().await;
        let current = self.get_cache_entry();
        let mut combined = (*current.items).clone();
        let mut existing_ids: HashSet<String> =
            combined.iter().map(|r| r.id.to_lowercase()).collect();
        let mut content_counts: HashMap<String, usize> = HashMap::new();
        for rec in &combined {
            *content_counts.entry(content_key(rec)).or_insert(0) += 1;
        }

        let mut added = 0usize;
        let mut skipped = 0usize;
        for entry in entries {
            let mut candidate = entry.record.clone();
            let ck = content_key(&candidate);
            let id_lower = candidate.id.to_lowercase();
            if entry.has_explicit_id && existing_ids.contains(&id_lower) {
                skipped += 1;
                continue;
            }
            if let Some(cnt) = content_counts.get_mut(&ck) {
                if *cnt > 0 {
                    *cnt -= 1;
                    skipped += 1;
                    continue;
                }
            }
            if existing_ids.contains(&id_lower) {
                candidate.id = Uuid::new_v4().to_string();
            }
            existing_ids.insert(candidate.id.to_lowercase());
            combined.push(candidate);
            added += 1;
        }

        if added > 0 {
            let _ = create_backup(&self.cfg, audit, "pre-import", actor_ip);
            let entry = self.commit_unlocked(&combined)?;
            Ok((entry, added, skipped))
        } else {
            Ok((current, 0, skipped))
        }
    }

    pub fn export_csv_bytes(&self) -> Vec<u8> {
        let current = self.get_cache_entry();
        records_to_csv_bytes(&current.items, true)
    }

    fn commit_unlocked(
        &self,
        records: &[ConsumableRecord],
    ) -> Result<Arc<ConsumablesCacheEntry>, String> {
        let normalized = normalize_record_list(records);
        let bytes = records_to_csv_bytes(&normalized, false);
        write_bytes_atomic(&self.cfg, &bytes)?;
        let _ = update_integrity_manifest(&self.cfg, normalized.len());
        let stamp = file_mtime_nanos(&self.cfg.csv_path);
        let entry = Arc::new(build_cache_entry(normalized, stamp)?);
        self.cache.store(entry.clone());
        Ok(entry)
    }
}

pub fn build_cache_entry(
    normalized: Vec<ConsumableRecord>,
    stamp_nanos: u128,
) -> Result<ConsumablesCacheEntry, String> {
    let raw_vec = serde_json::to_vec(&serde_json::json!({ "items": &normalized }))
        .map_err(|e| format!("Gagal serialisasi JSON: {}", e))?;
    let raw_len = raw_vec.len();
    let gzip_json = (raw_len >= 256).then(|| Bytes::from(compress_gzip(&raw_vec)));
    let brotli_json = (raw_len >= 256).then(|| Bytes::from(compress_brotli(&raw_vec)));
    let etag_str = format!("\"bhp-{}-{}\"", stamp_nanos, raw_len);
    let etag = HeaderValue::from_str(&etag_str)
        .unwrap_or_else(|_| HeaderValue::from_static("\"bhp-0\""));
    Ok(ConsumablesCacheEntry {
        stamp_nanos,
        items: Arc::new(normalized),
        raw_json: Bytes::from(raw_vec),
        gzip_json,
        brotli_json,
        etag,
    })
}

pub fn compress_gzip(data: &[u8]) -> Vec<u8> {
    let mut enc = GzEncoder::new(Vec::with_capacity(data.len() / 3), Compression::fast());
    let _ = enc.write_all(data);
    enc.finish().unwrap_or_default()
}

pub fn compress_brotli(data: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(data.len() / 4);
    let params = BrotliEncoderParams {
        quality: 4,
        lgwin: 20,
        ..Default::default()
    };
    let mut reader = Cursor::new(data);
    let _ = brotli::BrotliCompress(&mut reader, &mut out, &params);
    out
}

pub fn file_mtime_nanos(path: &Path) -> u128 {
    fs::metadata(path)
        .ok()
        .and_then(|m| m.modified().ok())
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_nanos())
        .unwrap_or(0)
}

pub fn records_to_csv_bytes(records: &[ConsumableRecord], sanitize_for_export: bool) -> Vec<u8> {
    let normalized = normalize_record_list(records);
    let mut out = String::with_capacity(normalized.len() * 128 + 256);
    out.push('\u{feff}');
    for (i, hdr) in CSV_HEADERS.iter().enumerate() {
        append_csv_cell(&mut out, hdr, i < CSV_HEADERS.len() - 1);
    }
    out.push_str("\r\n");

    for r in &normalized {
        let cell = |v: &str| {
            if sanitize_for_export {
                protect_csv_formula_cell(v)
            } else {
                v.to_string()
            }
        };
        append_csv_cell(&mut out, &r.no.to_string(), true);
        append_csv_cell(&mut out, &r.sheet_name, true);
        append_csv_cell(&mut out, &r.year.to_string(), true);
        append_csv_cell(&mut out, &r.month_name, true);
        append_csv_cell(&mut out, &cell(&r.received_date), true);
        append_csv_cell(&mut out, &cell(&r.item_name), true);
        append_csv_cell(&mut out, &cell(&r.quantity), true);
        append_csv_cell(&mut out, &cell(&r.room_unit), true);
        append_csv_cell(&mut out, &cell(&r.install_date), true);
        append_csv_cell(&mut out, &cell(&r.notes), true);
        append_csv_cell(&mut out, &r.id, false);
        out.push_str("\r\n");
    }
    out.into_bytes()
}

fn append_csv_cell(out: &mut String, value: &str, trailing_comma: bool) {
    out.push('"');
    if value.contains('"') {
        out.push_str(&value.replace('"', "\"\""));
    } else {
        out.push_str(value);
    }
    out.push('"');
    if trailing_comma {
        out.push(',');
    }
}

fn write_bytes_atomic(cfg: &Config, bytes: &[u8]) -> Result<(), String> {
    let dir = cfg
        .csv_path
        .parent()
        .ok_or_else(|| "Path database CSV tidak valid.".to_string())?;
    fs::create_dir_all(dir).map_err(|e| format!("Gagal membuat folder database: {}", e))?;

    let tmp = dir.join(format!(".pengendalian-{}.tmp", Uuid::new_v4().simple()));
    fs::write(&tmp, bytes).map_err(|e| format!("Gagal menulis file sementara CSV: {}", e))?;

    let mut last_err = None;
    for _ in 0..cfg.lock_retry_count {
        match fs::rename(&tmp, &cfg.csv_path) {
            Ok(()) => return Ok(()),
            Err(e) => {
                last_err = Some(e);
                let bak = dir.join(format!(".pengendalian-{}.bak", Uuid::new_v4().simple()));
                if cfg.csv_path.is_file() && fs::rename(&cfg.csv_path, &bak).is_ok() {
                    match fs::rename(&tmp, &cfg.csv_path) {
                        Ok(()) => {
                            let _ = fs::remove_file(&bak);
                            return Ok(());
                        }
                        Err(re) => {
                            let _ = fs::rename(&bak, &cfg.csv_path);
                            last_err = Some(re);
                        }
                    }
                }
                std::thread::sleep(Duration::from_millis(cfg.lock_retry_delay_ms));
            }
        }
    }
    let _ = fs::remove_file(&tmp);
    Err(format!(
        "File database pengendalianbaranghabispakai.csv sedang dikunci aplikasi lain. Tutup file tersebut lalu coba lagi. ({})",
        last_err.map(|e| e.to_string()).unwrap_or_default()
    ))
}

pub fn read_csv_file(
    path: &Path,
    sheet_hint: &str,
    default_year: i32,
    default_month: u32,
) -> Result<Vec<ConsumableRecord>, String> {
    if !path.is_file() {
        return Ok(Vec::new());
    }
    let raw = fs::read_to_string(path)
        .map_err(|e| format!("Gagal membaca file CSV {}: {}", path.display(), e))?;
    Ok(read_csv_str_with_meta(&raw, sheet_hint, default_year, default_month)?
        .into_iter()
        .map(|e| e.record)
        .collect())
}

pub fn read_csv_str_with_meta(
    raw: &str,
    sheet_hint: &str,
    default_year: i32,
    default_month: u32,
) -> Result<Vec<ImportEntry>, String> {
    let clean = raw.trim_start_matches('\u{feff}');
    if clean.trim().is_empty() {
        return Ok(Vec::new());
    }
    let mut comma_score = 0usize;
    let mut semi_score = 0usize;
    for line in clean.lines().filter(|l| !l.trim().is_empty()).take(15) {
        comma_score += line.matches(',').count();
        semi_score += line.matches(';').count();
    }
    let delimiter = if semi_score > comma_score { b';' } else { b',' };

    let mut rdr = csv::ReaderBuilder::new()
        .has_headers(false)
        .delimiter(delimiter)
        .flexible(true)
        .from_reader(clean.as_bytes());
    let mut rows: Vec<Vec<(String, bool)>> = Vec::new();
    for rec_res in rdr.records() {
        let rec = rec_res.map_err(|e| format!("Format baris CSV tidak valid: {}", e))?;
        rows.push(rec.iter().map(|c| (c.to_string(), false)).collect());
    }
    Ok(convert_grid_to_entries(
        &rows,
        sheet_hint,
        default_year,
        default_month,
        false,
    ))
}

pub fn convert_grid_to_entries(
    rows: &[Vec<(String, bool)>],
    sheet_name_hint: &str,
    default_year: i32,
    default_month: u32,
    date_1904: bool,
) -> Vec<ImportEntry> {
    if rows.is_empty() {
        return Vec::new();
    }
    let now = Utc::now();
    let (hint_year, hint_month) = parse_period_from_text(sheet_name_hint);
    let mut detected_year = if hint_year > 0 {
        hint_year
    } else if (2000..=2099).contains(&default_year) {
        default_year
    } else {
        0
    };
    let mut detected_month = if hint_month > 0 {
        hint_month
    } else if (1..=12).contains(&default_month) {
        default_month
    } else {
        0
    };

    let mut header_row_idx = None;
    let mut col_map: HashMap<&'static str, usize> = HashMap::new();

    for (r_idx, row) in rows.iter().take(20).enumerate() {
        let joined = row
            .iter()
            .map(|(v, _)| v.trim())
            .filter(|v| !v.is_empty())
            .collect::<Vec<_>>()
            .join(" ");
        let (py, pm) = parse_period_from_text(&joined);
        let j_upper = joined.to_uppercase();
        if j_upper.contains("TAHUN") && py > 0 && detected_year == 0 {
            detected_year = py;
        }
        if j_upper.contains("BULAN") && pm > 0 && detected_month == 0 {
            detected_month = pm;
        }

        let mut cand: HashMap<&'static str, usize> = HashMap::new();
        for (c_idx, (val, _)) in row.iter().enumerate() {
            let norm = val
                .trim()
                .to_uppercase()
                .replace(|c: char| !c.is_ascii_alphanumeric(), " ")
                .split_whitespace()
                .collect::<Vec<_>>()
                .join(" ");
            match norm.as_str() {
                "NO" | "NOMOR" => {
                    cand.entry("no").or_insert(c_idx);
                }
                "SHEET" => {
                    cand.entry("sheet").or_insert(c_idx);
                }
                "TAHUN" | "YEAR" => {
                    cand.entry("year").or_insert(c_idx);
                }
                "BULAN" | "MONTH" => {
                    cand.entry("month").or_insert(c_idx);
                }
                n if n.contains("TGL TERIMA") || n.contains("TANGGAL TERIMA") => {
                    cand.entry("received_date").or_insert(c_idx);
                }
                n if n.contains("NAMA BARANG") || n == "BARANG" || n == "URAIAN" => {
                    cand.entry("item_name").or_insert(c_idx);
                }
                n if n.contains("JUMLAH") || n == "QTY" || n == "UNIT" => {
                    cand.entry("quantity").or_insert(c_idx);
                }
                n if n.contains("RUANGAN") || n.contains("LOKASI") => {
                    cand.entry("room_unit").or_insert(c_idx);
                }
                n if n.contains("TGL PEMASANGAN")
                    || n.contains("TANGGAL PEMASANGAN")
                    || n.contains("TGL PASANG") =>
                {
                    cand.entry("install_date").or_insert(c_idx);
                }
                n if n.contains("KETERANGAN") || n == "KET" || n == "NOTES" => {
                    cand.entry("notes").or_insert(c_idx);
                }
                "ID" => {
                    cand.entry("id").or_insert(c_idx);
                }
                _ => {}
            }
        }
        if cand.contains_key("item_name")
            && (cand.contains_key("received_date")
                || cand.contains_key("quantity")
                || cand.contains_key("room_unit"))
        {
            header_row_idx = Some(r_idx);
            col_map = cand;
            break;
        }
    }

    let Some(hdr_idx) = header_row_idx else {
        return Vec::new();
    };
    let fallback_year = if detected_year > 0 {
        detected_year
    } else {
        now.year()
    };
    let fallback_month = if detected_month > 0 {
        detected_month
    } else {
        now.month()
    };
    let get_cell = |row: &[(String, bool)], key: &str| -> (String, bool) {
        col_map
            .get(key)
            .and_then(|&idx| row.get(idx))
            .cloned()
            .unwrap_or_default()
    };

    let mut out = Vec::new();
    for row in rows.iter().skip(hdr_idx + 1) {
        let (raw_rec_date, rec_is_date) = get_cell(row, "received_date");
        let (raw_item, _) = get_cell(row, "item_name");
        let (raw_qty, _) = get_cell(row, "quantity");
        let (raw_room, _) = get_cell(row, "room_unit");
        let (raw_inst_date, inst_is_date) = get_cell(row, "install_date");
        let (raw_notes, _) = get_cell(row, "notes");
        let (raw_sheet, _) = get_cell(row, "sheet");
        let (raw_year, _) = get_cell(row, "year");
        let (raw_month, _) = get_cell(row, "month");
        let (raw_id, _) = get_cell(row, "id");

        let received_date = parse_date_cell(&raw_rec_date, rec_is_date, date_1904);
        let install_date = parse_date_cell(&raw_inst_date, inst_is_date, date_1904);
        let item_name = remove_control_chars(&raw_item);
        let quantity = remove_control_chars(&raw_qty);
        let room_unit = remove_control_chars(&raw_room);
        let notes = remove_control_chars(&raw_notes);

        if received_date.is_empty()
            && item_name.is_empty()
            && quantity.is_empty()
            && room_unit.is_empty()
            && install_date.is_empty()
            && notes.is_empty()
        {
            continue;
        }

        let (sh_y, sh_m) = parse_period_from_text(&raw_sheet);
        let mut year = raw_year.trim().parse::<i32>().unwrap_or(0);
        if !(2000..=2099).contains(&year) {
            year = if sh_y > 0 { sh_y } else { fallback_year };
        }
        let mut month = resolve_month_number(&raw_month);
        if !(1..=12).contains(&month) {
            month = if sh_m > 0 { sh_m } else { fallback_month };
        }
        if raw_year.trim().is_empty() && sh_y == 0 && detected_year == 0 {
            if let Some((dy, _)) = extract_date_year_month(&received_date) {
                year = dy;
            }
        }
        if raw_month.trim().is_empty() && sh_m == 0 && detected_month == 0 {
            if let Some((_, dm)) = extract_date_year_month(&received_date) {
                month = dm;
            }
        }

        let id_clean = raw_id.trim();
        let has_explicit_id = is_valid_record_id(id_clean);
        let id = if has_explicit_id {
            id_clean.to_string()
        } else {
            Uuid::new_v4().to_string()
        };

        out.push(ImportEntry {
            record: ConsumableRecord {
                id,
                no: 0,
                year,
                month,
                month_name: get_month_name(month).to_string(),
                sheet_name: get_sheet_label(month, year),
                received_date,
                item_name,
                quantity,
                room_unit,
                install_date,
                notes,
            },
            has_explicit_id,
        });
    }
    out
}

fn parse_date_cell(raw: &str, is_date_style: bool, date_1904: bool) -> String {
    let clean = remove_control_chars(raw);
    if clean.is_empty() {
        return String::new();
    }
    if is_date_style {
        if let Ok(serial) = clean.parse::<f64>() {
            if let Some(iso) = excel_serial_to_iso(serial, date_1904) {
                return iso;
            }
        }
    }
    normalize_date_value(&clean)
}

// ===== Pure-Rust XLSX / CSV Importer (Anti-XXE & Anti-Zip-Bomb) =====

pub fn parse_import_bytes(
    cfg: &Config,
    file_bytes: &[u8],
    file_name: &str,
    default_year: i32,
    default_month: u32,
) -> Result<ParsedImport, String> {
    if file_bytes.is_empty() {
        return Err("Berkas impor kosong.".to_string());
    }
    let is_xlsx = file_name.to_lowercase().ends_with(".xlsx")
        || (file_bytes.len() >= 4 && file_bytes[0] == 0x50 && file_bytes[1] == 0x4B);
    if is_xlsx {
        parse_xlsx_bytes(cfg, file_bytes, default_year, default_month)
    } else {
        let text = String::from_utf8_lossy(file_bytes).to_string();
        let clean = text.trim_start_matches('\u{feff}');
        if clean.trim().is_empty() {
            return Err("File CSV kosong atau tidak berisi data.".to_string());
        }
        let hint = Path::new(file_name)
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("");
        let entries = read_csv_str_with_meta(clean, hint, default_year, default_month)?;
        if entries.is_empty() && !clean.to_uppercase().contains("NAMA") {
            return Err("Format CSV tidak sesuai. Pastikan file memiliki kolom 'NAMA BARANG'.".to_string());
        }
        let mut seen = HashSet::new();
        let mut sheets = Vec::new();
        for e in &entries {
            if seen.insert(e.record.sheet_name.to_lowercase()) {
                sheets.push(e.record.sheet_name.clone());
            }
        }
        Ok(ParsedImport {
            entries,
            sheets_imported: sheets,
        })
    }
}

fn read_zip_capped(
    archive: &mut ZipArchive<Cursor<&[u8]>>,
    path: &str,
    max_entry: u64,
    total_read: &mut u64,
    max_total: u64,
) -> Result<Option<String>, String> {
    let norm = path.trim_start_matches('/').replace('\\', "/");
    let mut entry = match archive.by_name(&norm) {
        Ok(e) => e,
        Err(_) => return Ok(None),
    };
    let mut buf = Vec::new();
    (&mut entry)
        .take(max_entry + 1)
        .read_to_end(&mut buf)
        .map_err(|e| format!("Gagal mengekstrak {}: {}", norm, e))?;
    if buf.len() as u64 > max_entry {
        return Err(format!("Berkas Excel ditolak: {} melebihi batas keamanan.", norm));
    }
    *total_read = total_read.saturating_add(buf.len() as u64);
    if *total_read > max_total {
        return Err("Berkas Excel ditolak: total dekompresi melebihi batas keamanan (anti Zip-Bomb).".to_string());
    }
    Ok(Some(String::from_utf8_lossy(&buf).to_string()))
}

fn parse_xlsx_bytes(
    cfg: &Config,
    bytes: &[u8],
    default_year: i32,
    default_month: u32,
) -> Result<ParsedImport, String> {
    let mut archive = ZipArchive::new(Cursor::new(bytes))
        .map_err(|_| "File Excel (.xlsx) tidak valid atau rusak.".to_string())?;
    if archive.len() > cfg.xlsx_max_entries {
        return Err(format!(
            "Berkas Excel ditolak: jumlah entry ({}) melebihi batas ({}).",
            archive.len(),
            cfg.xlsx_max_entries
        ));
    }
    let mut total = 0u64;
    let shared = read_zip_capped(
        &mut archive,
        "xl/sharedStrings.xml",
        cfg.xlsx_max_entry_bytes,
        &mut total,
        cfg.xlsx_max_total_bytes,
    )?
    .map(|x| parse_shared_strings(&x))
    .unwrap_or_default();
    let xf_dates = read_zip_capped(
        &mut archive,
        "xl/styles.xml",
        cfg.xlsx_max_entry_bytes,
        &mut total,
        cfg.xlsx_max_total_bytes,
    )?
    .map(|x| parse_styles_date_flags(&x))
    .unwrap_or_default();
    let wb_xml = read_zip_capped(
        &mut archive,
        "xl/workbook.xml",
        cfg.xlsx_max_entry_bytes,
        &mut total,
        cfg.xlsx_max_total_bytes,
    )?
    .ok_or_else(|| "File Excel (.xlsx) tidak valid: xl/workbook.xml tidak ditemukan.".to_string())?;
    let (date_1904, raw_sheets) = parse_workbook(&wb_xml);
    if raw_sheets.is_empty() {
        return Err("File Excel (.xlsx) tidak memiliki worksheet.".to_string());
    }
    let rels = read_zip_capped(
        &mut archive,
        "xl/_rels/workbook.xml.rels",
        cfg.xlsx_max_entry_bytes,
        &mut total,
        cfg.xlsx_max_total_bytes,
    )?
    .map(|x| parse_workbook_rels(&x))
    .unwrap_or_default();

    let mut det_year = 0i32;
    let mut specs = Vec::new();
    for (name, rid) in raw_sheets {
        if let Some(target) = rels.get(&rid) {
            let clean = target.trim_start_matches('/');
            let full = if clean.to_ascii_lowercase().starts_with("xl/") {
                clean.to_string()
            } else {
                format!("xl/{}", clean)
            };
            let (py, _) = parse_period_from_text(&name);
            if det_year == 0 && py > 0 {
                det_year = py;
            }
            specs.push((name, full));
        }
    }
    let fallback_year = if det_year > 0 { det_year } else { default_year };
    let mut all = Vec::new();
    let mut imported_sheets = Vec::new();
    for (name, path) in specs {
        let Some(ws_xml) = read_zip_capped(
            &mut archive,
            &path,
            cfg.xlsx_max_entry_bytes,
            &mut total,
            cfg.xlsx_max_total_bytes,
        )? else {
            continue;
        };
        let grid = parse_worksheet_grid(&ws_xml, &shared, &xf_dates);
        if grid.is_empty() {
            continue;
        }
        let entries = convert_grid_to_entries(&grid, &name, fallback_year, default_month, date_1904);
        if !entries.is_empty() {
            imported_sheets.push(name);
            all.extend(entries);
        }
    }
    Ok(ParsedImport {
        entries: all,
        sheets_imported: imported_sheets,
    })
}

fn parse_shared_strings(xml: &str) -> Vec<String> {
    let mut r = Reader::from_str(xml);
    r.config_mut().trim_text(false);
    let (mut out, mut in_si, mut in_t, mut cur, mut buf) =
        (Vec::new(), false, false, String::new(), Vec::new());
    loop {
        match r.read_event_into(&mut buf) {
            Ok(Event::Start(e)) => {
                let qn = e.name();
                let n = local_name(qn.as_ref());
                if n == b"si" {
                    in_si = true;
                    cur.clear();
                } else if in_si && n == b"t" {
                    in_t = true;
                }
            }
            Ok(Event::End(e)) => {
                let qn = e.name();
                let n = local_name(qn.as_ref());
                if n == b"t" {
                    in_t = false;
                } else if n == b"si" {
                    in_si = false;
                    out.push(std::mem::take(&mut cur));
                }
            }
            Ok(Event::Text(e)) if in_si && in_t => {
                if let Ok(t) = e.unescape() {
                    cur.push_str(&t);
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
        buf.clear();
    }
    out
}

fn parse_styles_date_flags(xml: &str) -> Vec<bool> {
    let mut r = Reader::from_str(xml);
    let (mut custom, mut in_xfs, mut flags, mut buf) =
        (HashSet::new(), false, Vec::new(), Vec::new());
    loop {
        match r.read_event_into(&mut buf) {
            Ok(Event::Start(e)) => {
                let qn = e.name();
                let n = local_name(qn.as_ref());
                if n == b"cellXfs" {
                    in_xfs = true;
                } else if n == b"numFmt" {
                    record_numfmt(&e, &mut custom);
                } else if in_xfs && n == b"xf" {
                    flags.push(is_date_xf(&e, &custom));
                }
            }
            Ok(Event::Empty(e)) => {
                let qn = e.name();
                let n = local_name(qn.as_ref());
                if n == b"numFmt" {
                    record_numfmt(&e, &mut custom);
                } else if in_xfs && n == b"xf" {
                    flags.push(is_date_xf(&e, &custom));
                }
            }
            Ok(Event::End(e)) if local_name(e.name().as_ref()) == b"cellXfs" => in_xfs = false,
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
        buf.clear();
    }
    flags
}

fn record_numfmt(e: &quick_xml::events::BytesStart<'_>, set: &mut HashSet<u32>) {
    let (mut id, mut code) = (None, String::new());
    for a in e.attributes().flatten() {
        match local_name(a.key.as_ref()) {
            b"numFmtId" => id = String::from_utf8_lossy(&a.value).parse::<u32>().ok(),
            b"formatCode" => code = String::from_utf8_lossy(&a.value).to_lowercase(),
            _ => {}
        }
    }
    if let Some(i) = id {
        let cleaned: String = code
            .replace("am/pm", "")
            .chars()
            .filter(|c| c.is_ascii_alphabetic())
            .collect();
        if cleaned.contains('d') || cleaned.contains('y') || cleaned.contains('m') {
            set.insert(i);
        }
    }
}

fn is_date_xf(e: &quick_xml::events::BytesStart<'_>, custom: &HashSet<u32>) -> bool {
    for a in e.attributes().flatten() {
        if local_name(a.key.as_ref()) == b"numFmtId" {
            if let Ok(id) = String::from_utf8_lossy(&a.value).parse::<u32>() {
                return matches!(id, 14..=22 | 27..=36 | 45..=47 | 50..=58) || custom.contains(&id);
            }
        }
    }
    false
}

fn parse_workbook(xml: &str) -> (bool, Vec<(String, String)>) {
    let mut r = Reader::from_str(xml);
    let (mut d1904, mut sheets, mut buf) = (false, Vec::new(), Vec::new());
    loop {
        match r.read_event_into(&mut buf) {
            Ok(Event::Start(e)) | Ok(Event::Empty(e)) => {
                let qn = e.name();
                let n = local_name(qn.as_ref());
                if n == b"workbookPr" {
                    for a in e.attributes().flatten() {
                        if local_name(a.key.as_ref()) == b"date1904" {
                            let v = String::from_utf8_lossy(&a.value);
                            if v == "1" || v.eq_ignore_ascii_case("true") {
                                d1904 = true;
                            }
                        }
                    }
                } else if n == b"sheet" {
                    let (mut name, mut rid) = (String::new(), String::new());
                    for a in e.attributes().flatten() {
                        match local_name(a.key.as_ref()) {
                            b"name" => name = a.unescape_value().unwrap_or_default().to_string(),
                            b"id" => rid = String::from_utf8_lossy(&a.value).to_string(),
                            _ => {}
                        }
                    }
                    if !name.is_empty() && !rid.is_empty() {
                        sheets.push((name, rid));
                    }
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
        buf.clear();
    }
    (d1904, sheets)
}

fn parse_workbook_rels(xml: &str) -> HashMap<String, String> {
    let mut r = Reader::from_str(xml);
    let (mut map, mut buf) = (HashMap::new(), Vec::new());
    loop {
        match r.read_event_into(&mut buf) {
            Ok(Event::Start(e)) | Ok(Event::Empty(e))
                if local_name(e.name().as_ref()) == b"Relationship" =>
            {
                let (mut id, mut target) = (String::new(), String::new());
                for a in e.attributes().flatten() {
                    match local_name(a.key.as_ref()) {
                        b"Id" => id = String::from_utf8_lossy(&a.value).to_string(),
                        b"Target" => target = String::from_utf8_lossy(&a.value).to_string(),
                        _ => {}
                    }
                }
                if !id.is_empty() && !target.is_empty() {
                    map.insert(id, target);
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
        buf.clear();
    }
    map
}

fn parse_worksheet_grid(
    xml: &str,
    shared: &[String],
    xf_dates: &[bool],
) -> Vec<Vec<(String, bool)>> {
    let mut r = Reader::from_str(xml);
    r.config_mut().trim_text(false);
    let mut rows = Vec::new();
    let (mut in_row, mut in_cell, mut in_v, mut in_t) = (false, false, false, false);
    let (mut cell_type, mut cell_text) = (String::new(), String::new());
    let (mut cell_col, mut seq_col, mut max_col, mut is_date) = (0usize, 0usize, 0usize, false);
    let mut cells: HashMap<usize, (String, bool)> = HashMap::new();
    let mut buf = Vec::new();

    loop {
        match r.read_event_into(&mut buf) {
            Ok(Event::Start(e)) => {
                let qn = e.name();
                let n = local_name(qn.as_ref());
                if n == b"row" {
                    in_row = true;
                    seq_col = 0;
                    max_col = 0;
                    cells.clear();
                } else if in_row && n == b"c" {
                    in_cell = true;
                    cell_type.clear();
                    cell_text.clear();
                    is_date = false;
                    let mut ref_col = None;
                    for a in e.attributes().flatten() {
                        match local_name(a.key.as_ref()) {
                            b"r" => ref_col = col_index_from_ref(&String::from_utf8_lossy(&a.value)),
                            b"t" => cell_type = String::from_utf8_lossy(&a.value).to_string(),
                            b"s" => {
                                if let Ok(i) = String::from_utf8_lossy(&a.value).parse::<usize>() {
                                    is_date = xf_dates.get(i).copied().unwrap_or(false);
                                }
                            }
                            _ => {}
                        }
                    }
                    cell_col = ref_col.unwrap_or(seq_col);
                    seq_col = cell_col + 1;
                } else if in_cell && n == b"v" {
                    in_v = true;
                } else if in_cell && n == b"t" && cell_type == "inlineStr" {
                    in_t = true;
                }
            }
            Ok(Event::End(e)) => {
                let qn = e.name();
                let n = local_name(qn.as_ref());
                if n == b"v" {
                    in_v = false;
                } else if n == b"t" {
                    in_t = false;
                } else if n == b"c" && in_cell {
                    in_cell = false;
                    let val = if cell_type == "s" {
                        cell_text
                            .trim()
                            .parse::<usize>()
                            .ok()
                            .and_then(|i| shared.get(i))
                            .cloned()
                            .unwrap_or_default()
                    } else {
                        std::mem::take(&mut cell_text)
                    };
                    if cell_col > max_col {
                        max_col = cell_col;
                    }
                    cells.insert(cell_col, (val, is_date));
                } else if n == b"row" && in_row {
                    in_row = false;
                    if !cells.is_empty() {
                        let mut arr = vec![(String::new(), false); max_col + 1];
                        for (ci, v) in cells.drain() {
                            arr[ci] = v;
                        }
                        rows.push(arr);
                    }
                }
            }
            Ok(Event::Text(e)) if in_cell && (in_v || in_t) => {
                if let Ok(t) = e.unescape() {
                    cell_text.push_str(&t);
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
        buf.clear();
    }
    rows
}

fn local_name(full: &[u8]) -> &[u8] {
    full.iter()
        .position(|&b| b == b':')
        .map(|p| &full[p + 1..])
        .unwrap_or(full)
}

fn col_index_from_ref(cell_ref: &str) -> Option<usize> {
    let letters: Vec<u8> = cell_ref
        .bytes()
        .take_while(|b| b.is_ascii_alphabetic())
        .map(|b| b.to_ascii_uppercase())
        .collect();
    if letters.is_empty() {
        return None;
    }
    let mut idx = 0usize;
    for b in letters {
        idx = idx * 26 + ((b - b'A' + 1) as usize);
    }
    Some(idx - 1)
}
