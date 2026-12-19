use chrono::{Datelike, NaiveDate, Utc};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use uuid::Uuid;

pub const MONTHS_ID: [&str; 13] = [
    "",
    "Januari",
    "Februari",
    "Maret",
    "April",
    "Mei",
    "Juni",
    "Juli",
    "Agustus",
    "September",
    "Oktober",
    "November",
    "Desember",
];

pub const SHEET_PREFIXES: [&str; 13] = [
    "", "Jan", "Feb", "Mar", "Apr", "Mei", "Juni", "Juli", "Agust", "Sept", "Okt", "Nov", "Des",
];

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ConsumableRecord {
    pub id: String,
    pub no: usize,
    pub year: i32,
    pub month: u32,
    pub month_name: String,
    pub sheet_name: String,
    pub received_date: String,
    pub item_name: String,
    pub quantity: String,
    pub room_unit: String,
    pub install_date: String,
    pub notes: String,
}

#[derive(Clone, Debug, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct SaveConsumablePayload {
    #[serde(default)]
    pub id: Option<String>,
    #[serde(default)]
    pub insert_mode: Option<String>,
    #[serde(default)]
    pub insert_after_id: Option<String>,
    #[serde(default)]
    pub year: Option<serde_json::Value>,
    #[serde(default)]
    pub month: Option<serde_json::Value>,
    #[serde(default)]
    pub received_date: Option<String>,
    #[serde(default)]
    pub item_name: Option<String>,
    #[serde(default)]
    pub quantity: Option<serde_json::Value>,
    #[serde(default)]
    pub room_unit: Option<String>,
    #[serde(default)]
    pub install_date: Option<String>,
    #[serde(default)]
    pub notes: Option<String>,
}

pub fn remove_control_chars(input: &str) -> String {
    input
        .chars()
        .filter(|&ch| {
            let code = ch as u32;
            !((code <= 0x1F && ch != '\n' && ch != '\r' && ch != '\t') || code == 0x7F)
        })
        .collect::<String>()
        .trim()
        .to_string()
}

pub fn protect_csv_formula_cell(value: &str) -> String {
    if value.is_empty() {
        return String::new();
    }
    let first = value.chars().next().unwrap();
    if matches!(first, '=' | '+' | '@' | '\t' | '\r') {
        return format!("'{}", value);
    }
    if first == '-' && !is_simple_negative_number(value) {
        return format!("'{}", value);
    }
    value.to_string()
}

fn is_simple_negative_number(s: &str) -> bool {
    let Some(rest) = s.strip_prefix('-') else {
        return false;
    };
    if rest.is_empty() {
        return false;
    }
    let mut seen_sep = false;
    let mut digits = 0usize;
    for ch in rest.chars() {
        if ch.is_ascii_digit() {
            digits += 1;
        } else if (ch == '.' || ch == ',') && !seen_sep && digits > 0 {
            seen_sep = true;
            digits = 0;
        } else {
            return false;
        }
    }
    digits > 0
}

pub fn get_month_name(month: u32) -> &'static str {
    MONTHS_ID[month.clamp(1, 12) as usize]
}

pub fn get_sheet_label(month: u32, year: i32) -> String {
    let m = month.clamp(1, 12) as usize;
    format!("{}{:02}", SHEET_PREFIXES[m], year.rem_euclid(100))
}

pub fn resolve_month_number(text: &str) -> u32 {
    let clean = text.trim().to_lowercase();
    if clean.is_empty() {
        return 0;
    }
    if let Ok(n) = clean.parse::<u32>() {
        return if (1..=12).contains(&n) { n } else { 0 };
    }
    let alpha: String = clean.chars().take_while(|c| c.is_ascii_alphabetic()).collect();
    let tok = if alpha.is_empty() {
        clean.as_str()
    } else {
        alpha.as_str()
    };
    if tok.starts_with("jan") {
        1
    } else if tok.starts_with("feb") || tok.starts_with("peb") {
        2
    } else if tok.starts_with("mar") {
        3
    } else if tok.starts_with("apr") {
        4
    } else if tok.starts_with("mei") || tok.starts_with("may") {
        5
    } else if tok.starts_with("jun") {
        6
    } else if tok.starts_with("jul") {
        7
    } else if tok.starts_with("agu") || tok.starts_with("aug") || tok.starts_with("ags") {
        8
    } else if tok.starts_with("sep") {
        9
    } else if tok.starts_with("okt") || tok.starts_with("oct") {
        10
    } else if tok.starts_with("nov") || tok.starts_with("nop") {
        11
    } else if tok.starts_with("des") || tok.starts_with("dec") {
        12
    } else {
        0
    }
}

pub fn parse_period_from_text(text: &str) -> (i32, u32) {
    let s = text.trim();
    if s.is_empty() {
        return (0, 0);
    }
    let lower = s.to_lowercase();
    let mut month = 0u32;
    let mut year = 0i32;

    for token in lower.split(|c: char| !c.is_ascii_alphanumeric()) {
        if token.is_empty() {
            continue;
        }
        let alpha_len = token.chars().take_while(|c| c.is_ascii_alphabetic()).count();
        if alpha_len >= 3 && month == 0 {
            let m = resolve_month_number(&token[..alpha_len]);
            if m > 0 {
                month = m;
            }
        }
        let digits: String = token.chars().skip_while(|c| !c.is_ascii_digit()).collect();
        if digits.len() == 4 && year == 0 {
            if let Ok(y) = digits.parse::<i32>() {
                if (2000..=2099).contains(&y) {
                    year = y;
                }
            }
        } else if digits.len() == 2 && alpha_len >= 3 && year == 0 {
            if let Ok(yy) = digits.parse::<i32>() {
                year = 2000 + yy;
            }
        }
    }
    (year, month)
}

pub fn excel_serial_to_iso(serial: f64, date_1904: bool) -> Option<String> {
    if !serial.is_finite() || serial < 1.0 || serial > 100_000.0 {
        return None;
    }
    let base = if date_1904 {
        NaiveDate::from_ymd_opt(1904, 1, 1)?
    } else {
        NaiveDate::from_ymd_opt(1899, 12, 30)?
    };
    let d = base.checked_add_signed(chrono::Duration::days(serial.floor() as i64))?;
    if (2000..=2099).contains(&d.year()) {
        Some(format!("{:04}-{:02}-{:02}", d.year(), d.month(), d.day()))
    } else {
        None
    }
}

pub fn normalize_date_value(raw: &str) -> String {
    let s = remove_control_chars(raw);
    if s.is_empty() {
        return String::new();
    }
    if let Some((y, m, d)) = parse_ymd(&s) {
        if NaiveDate::from_ymd_opt(y, m, d).is_some() {
            return format!("{:04}-{:02}-{:02}", y, m, d);
        }
    }
    if let Some((d, m, y)) = parse_dmy(&s) {
        if NaiveDate::from_ymd_opt(y, m, d).is_some() {
            return format!("{:04}-{:02}-{:02}", y, m, d);
        }
    }
    let parts: Vec<&str> = s.split_whitespace().collect();
    if parts.len() == 3 {
        if let (Ok(d), m, Ok(y)) = (
            parts[0].parse::<u32>(),
            resolve_month_number(parts[1]),
            parts[2].parse::<i32>(),
        ) {
            if m > 0 && (1900..=2099).contains(&y) && NaiveDate::from_ymd_opt(y, m, d).is_some() {
                return format!("{:04}-{:02}-{:02}", y, m, d);
            }
        }
    }
    // Preserve literal non-ISO text like "STOK SISA THN 2025" or "9//14"
    s
}

fn parse_ymd(s: &str) -> Option<(i32, u32, u32)> {
    let sep = if s.contains('-') {
        '-'
    } else if s.contains('/') {
        '/'
    } else {
        return None;
    };
    let mut it = s.split(sep);
    let y_s = it.next()?;
    let m_s = it.next()?;
    let d_s = it.next()?;
    if it.next().is_some() || y_s.len() != 4 {
        return None;
    }
    let y = y_s.parse::<i32>().ok()?;
    let m = m_s.parse::<u32>().ok()?;
    let d = d_s.parse::<u32>().ok()?;
    if (1900..=2099).contains(&y) && (1..=12).contains(&m) && (1..=31).contains(&d) {
        Some((y, m, d))
    } else {
        None
    }
}

fn parse_dmy(s: &str) -> Option<(u32, u32, i32)> {
    let sep = if s.contains('/') {
        '/'
    } else if s.contains('-') {
        '-'
    } else {
        return None;
    };
    let mut it = s.split(sep);
    let d_s = it.next()?;
    let m_s = it.next()?;
    let y_s = it.next()?;
    if it.next().is_some() || d_s.is_empty() || m_s.is_empty() || y_s.len() != 4 {
        return None;
    }
    let d = d_s.parse::<u32>().ok()?;
    let m = m_s.parse::<u32>().ok()?;
    let y = y_s.parse::<i32>().ok()?;
    if (1900..=2099).contains(&y) && (1..=12).contains(&m) && (1..=31).contains(&d) {
        Some((d, m, y))
    } else {
        None
    }
}

pub fn extract_date_year_month(normalized: &str) -> Option<(i32, u32)> {
    let (y, m, _) = parse_ymd(normalized)?;
    if (2000..=2099).contains(&y) && (1..=12).contains(&m) {
        Some((y, m))
    } else {
        None
    }
}

pub fn is_valid_record_id(id: &str) -> bool {
    (4..=64).contains(&id.len())
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

fn json_val_to_string(v: Option<&serde_json::Value>) -> String {
    match v {
        Some(serde_json::Value::String(s)) => s.clone(),
        Some(serde_json::Value::Number(n)) => n.to_string(),
        Some(serde_json::Value::Bool(b)) => b.to_string(),
        _ => String::new(),
    }
}

pub fn content_key(rec: &ConsumableRecord) -> String {
    format!(
        "{}|{}|{}|{}|{}|{}|{}|{}",
        rec.year,
        rec.month,
        rec.received_date.trim().to_lowercase(),
        rec.item_name.trim().to_lowercase(),
        rec.quantity.trim().to_lowercase(),
        rec.room_unit.trim().to_lowercase(),
        rec.install_date.trim().to_lowercase(),
        rec.notes.trim().to_lowercase()
    )
}

pub fn normalize_record_list(records: &[ConsumableRecord]) -> Vec<ConsumableRecord> {
    let now = Utc::now();
    let mut seq_map: HashMap<(i32, u32), usize> = HashMap::new();
    let mut out = Vec::with_capacity(records.len());

    for raw in records {
        let mut r = raw.clone();
        if !(2000..=2099).contains(&r.year) {
            r.year = extract_date_year_month(&r.received_date)
                .map(|(y, _)| y)
                .unwrap_or_else(|| now.year());
        }
        if !(1..=12).contains(&r.month) {
            r.month = extract_date_year_month(&r.received_date)
                .map(|(_, m)| m)
                .unwrap_or_else(|| now.month());
        }
        r.month_name = get_month_name(r.month).to_string();
        r.sheet_name = get_sheet_label(r.month, r.year);
        if !is_valid_record_id(&r.id) {
            r.id = Uuid::new_v4().to_string();
        }
        let c = seq_map.entry((r.year, r.month)).or_insert(0);
        *c += 1;
        r.no = *c;
        out.push(r);
    }
    out
}

pub fn validate_and_convert(payload: &SaveConsumablePayload) -> Result<ConsumableRecord, String> {
    let insert_mode =
        remove_control_chars(payload.insert_mode.as_deref().unwrap_or("")).to_lowercase();
    let item_name = remove_control_chars(payload.item_name.as_deref().unwrap_or(""));
    let room_unit = remove_control_chars(payload.room_unit.as_deref().unwrap_or(""));
    let received_date = normalize_date_value(payload.received_date.as_deref().unwrap_or(""));
    let install_date = normalize_date_value(payload.install_date.as_deref().unwrap_or(""));
    let quantity = remove_control_chars(&json_val_to_string(payload.quantity.as_ref()));
    let notes = remove_control_chars(payload.notes.as_deref().unwrap_or(""));

    let is_sub_row = insert_mode == "subrow" || (item_name.is_empty() && quantity.is_empty());

    if is_sub_row {
        if item_name.chars().count() > 200 {
            return Err("Nama barang maksimal 200 karakter.".to_string());
        }
        if quantity.chars().count() > 40 {
            return Err("Jumlah unit maksimal 40 karakter.".to_string());
        }
        if received_date.chars().count() > 40 {
            return Err("Tanggal terima maksimal 40 karakter.".to_string());
        }
        if room_unit.chars().count() > 150 {
            return Err("Ruangan/unit maksimal 150 karakter.".to_string());
        }
        if install_date.chars().count() > 40 {
            return Err("Tanggal pemasangan terlalu panjang.".to_string());
        }
        if notes.chars().count() > 500 {
            return Err("Keterangan maksimal 500 karakter.".to_string());
        }
        if room_unit.is_empty() && install_date.is_empty() && notes.is_empty() {
            return Err("Sub-baris distribusi wajib mengisi minimal Ruangan/Unit, Tanggal Pemasangan, atau Keterangan.".to_string());
        }
    } else {
        if item_name.is_empty() || item_name.chars().count() > 200 {
            return Err("Nama barang wajib diisi (maksimal 200 karakter).".to_string());
        }
        if insert_mode == "batch" && received_date.is_empty() {
            return Err("Tanggal terima wajib diisi untuk batch baru.".to_string());
        }
        if received_date.chars().count() > 40 {
            return Err("Tanggal terima maksimal 40 karakter.".to_string());
        }
        if quantity.is_empty() || quantity.chars().count() > 40 {
            return Err("Jumlah unit wajib diisi (maksimal 40 karakter).".to_string());
        }
        if room_unit.chars().count() > 150 {
            return Err("Ruangan/unit maksimal 150 karakter.".to_string());
        }
        if install_date.chars().count() > 40 {
            return Err("Tanggal pemasangan terlalu panjang.".to_string());
        }
        if notes.chars().count() > 500 {
            return Err("Keterangan maksimal 500 karakter.".to_string());
        }
    }

    let now = Utc::now();
    let mut year = json_val_to_string(payload.year.as_ref())
        .trim()
        .parse::<i32>()
        .unwrap_or(0);
    let mut month = resolve_month_number(&json_val_to_string(payload.month.as_ref()));

    let date_ym = if !received_date.is_empty() {
        extract_date_year_month(&received_date)
    } else {
        None
    }
    .or_else(|| {
        if !install_date.is_empty() {
            extract_date_year_month(&install_date)
        } else {
            None
        }
    });

    if !(2000..=2099).contains(&year) {
        year = date_ym.map(|(y, _)| y).unwrap_or_else(|| now.year());
    }
    if !(1..=12).contains(&month) {
        month = date_ym.map(|(_, m)| m).unwrap_or_else(|| now.month());
    }

    let raw_id = payload.id.as_deref().unwrap_or("").trim();
    let id = if is_valid_record_id(raw_id) {
        raw_id.to_string()
    } else {
        Uuid::new_v4().to_string()
    };

    Ok(ConsumableRecord {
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
    })
}
