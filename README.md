# 📦 Pengendalian Barang Habis Pakai — Instalasi IT SIMRS

Aplikasi web lokal **super cepat** khusus **Pengendalian Barang Habis Pakai Instalasi IT SIMRS** yang dirombak total ke bahasa **Rust** (`axum` + `tokio`), dengan struktur proyek **sederhana & datar** (tanpa framework berat ala Laravel), tampilan **macOS Liquid Glass** 1:1 Excel, dan **keamanan ekstra 7 lapis**.

> 🌐 **Repository GitHub**: [`Lukman08/baranghabispakai`](https://github.com/Lukman08/baranghabispakai.git)  
> 📘 **Dokumentasi Teknis**: Baca [`docs/spek.md`](docs/spek.md).

---

## ✨ Fitur Utama

- ⚡ **Engine Rust Native (Sangat Kencang & Hemat Memori)**
  - Binary native terkompilasi dengan `opt-level = 3`, `lto = "fat"`, `codegen-units = 1`, `panic = "abort"`, dan `strip = "symbols"`.
  - `ArcSwap` lock-free cache di RAM dengan **pre-compressed Brotli & Gzip + ETag (`304 Not Modified`)**.
  - Aset frontend (`web/`) dimuat langsung ke RAM saat startup, ditambah `TCP_NODELAY` untuk latensi localhost sub-milidetik.
  - `DashMap` sharded concurrent state untuk sesi, challenge, lockout, dan rate limiter.
- 📋 **Tampilan & Export 1:1 Excel (`INSTALASI IT SIMRS`)**
  - Sheet bulanan (`Jan26`–`Des26` + `Semua Bulan`), header `#D6DCE5`, penggabungan sel (`rowspan`) Batch (`NO`, `TGL TERIMA`) dan Item (`NAMA BARANG`, `JUMLAH UNIT`), tanggal Indonesia `DD MMMM YYYY`, pelacakan sisa stok, tombol cepat `＋ Barang` / `＋ Pasang`, dan rekap tahunan.
  - Impor `.xlsx` / `.csv` anti-duplikat (pure-Rust `zip` + `quick-xml`, anti-XXE & anti-Zip-Bomb).
  - Ekspor **Excel Multi-Sheet (`.xlsx` berisi `MASTER` + `Jan26`–`Des26` dengan `<mergeCells>`)**, **CSV (anti-formula injection)**, **PDF (`rowspan`)**, dan **Word (`.docx` dengan `w:vMerge`)**.
- 🔐 **Keamanan Ekstra Zero-Exposure & Mode Sleep 10 Menit**
  - Hanya aktif pada loopback lokal (`127.0.0.1`) dengan validasi `Host` header.
  - **Anti-Inspect Element**: karakter kode akses disimpan di closure privat JS (`input.value` hanya bullet masker), dilindungi `MutationObserver` untuk memblokir perubahan `type="text"`, dan tanpa hash bawaan di repository.
  - **Challenge-Response Login**: `POST /api/auth/challenge` -> `POST /api/auth/login` hanya mengirim bukti HMAC-SHA256 via Web Crypto API (nol plaintext di Network tab, anti-replay 60 detik).
  - **PBKDF2-HMAC-SHA256** (100.000 iterasi), cookie sesi bertanda tangan `HMAC-SHA256` (`HttpOnly; SameSite=Strict`), CSRF 4-faktor, Strict CSP nonce, Audit Log rantai hash, dan Rolling Auto-Backup.
  - Otomatis masuk ke **Mode Sleep** setelah **10 menit** tanpa aktivitas (`/?sleep=1`) atau klik **`💤 Sleep 10m`** (`/?sleep=manual`).

---

## 📁 Struktur Proyek (Sederhana & Datar)

```text
baranghabispakai/
├── Cargo.toml                 # Manifest & release optimization profile
├── src/
│   ├── main.rs                # Entrypoint server (TCP_NODELAY) & CLI sederhana
│   ├── lib.rs                 # Ekspor modul & unit test
│   ├── config.rs              # Loader .env & auto 64-hex APP_KEY
│   ├── model.rs               # Model CSV, validasi multi-mode, normalisasi tanggal
│   ├── security.rs            # Kripto, sesi, challenge, lockout, rate limit, audit & backup
│   ├── storage.rs             # Cache ArcSwap (raw/gzip/br), CSV atomic I/O & importer XLSX/CSV
│   └── web.rs                 # Axum router, middleware keamanan, RAM assets & API handlers
├── web/                       # Frontend web (login.html, index.html, css/, js/)
├── database/
│   └── pengendalianbaranghabispakai.csv
├── storage/                   # backups/, framework/, logs/
├── docs/spek.md               # Spesifikasi teknis lengkap
├── .env.example
├── start-bhp.bat / start-bhp.vbs
└── end-bhp.bat
```

---

## 🚀 Cara Menjalankan & CLI

### Menjalankan & Menghentikan
- **Start**: klik dua kali `start-bhp.bat` (atau `start-bhp.vbs` untuk mode silent).
- **Stop**: klik dua kali `end-bhp.bat` (atau `Ctrl+C` jika dijalankan dari terminal).

### Build Manual (Jika Diperlukan)
```powershell
cargo build --release
```

### Perintah CLI
```powershell
.\target\release\baranghabispakai.exe serve [--port 8765] [--no-browser]
.\target\release\baranghabispakai.exe set-code     # Wajib pada instalasi baru
.\target\release\baranghabispakai.exe backup       # Buat snapshot backup CSV manual
.\target\release\baranghabispakai.exe verify       # Cek integritas SHA-256 CSV & audit.log
.\target\release\baranghabispakai.exe keygen       # Rotasi APP_KEY baru di .env
.\target\release\baranghabispakai.exe help
```

---

## 💙 Credits

*From wild ideas to working solutions — crafted with ♥ by **IT TEAM** · 2026*  
Repository: [`https://github.com/Lukman08/baranghabispakai.git`](https://github.com/Lukman08/baranghabispakai.git)
