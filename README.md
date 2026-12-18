# 📦 Pengendalian Barang Habis Pakai — Instalasi IT

Aplikasi web lokal khusus **Pengendalian Barang Habis Pakai Instalasi IT** yang dirancang dengan **struktur ala Laravel (MVC)**, tampilan **macOS Liquid Glass (Terang & Gelap)**, serta **keamanan ekstra 7 lapis** untuk pencatatan penerimaan dan pemasangan barang habis pakai secara terstruktur per sheet bulan & tahun.

> 🌐 **Repository GitHub**: [`Lukman08/baranghabispakai`](https://github.com/Lukman08/baranghabispakai.git)  
> 📘 **Dokumentasi Teknis Lengkap**: Baca [`docs/spek.md`](docs/spek.md) untuk spesifikasi infrastruktur, arsitektur keamanan, API, dan SOP operasional.

---

## ✨ Fitur Utama

- 📋 **Tampilan & Export 1:1 Excel (`INSTALASI IT SIMRS`)**  
  Memisahkan catatan penerimaan & pemasangan per sheet (`Jan26`–`Des26` + `Semua Bulan`), lengkap dengan penggabungan sel (`rowspan`) Batch (`NO`, `TGL TERIMA`) dan Item (`NAMA BARANG`, `JUMLAH UNIT`), tanggal Indonesia `DD MMMM YYYY`, pelacakan sisa stok, tombol cepat `＋ Barang` / `＋ Pasang`, serta rekap tahunan interaktif.
- 🔐 **Keamanan Ekstra Zero-Exposure & Mode Sleep 10 Menit (Lokal-Only `127.0.0.1`)**  
  - Langsung menampilkan layar **Kode Akses** saat dibuka (`/`), dan otomatis masuk ke **Mode Sleep** (jam besar + ikon bulan frosted glass) setelah **10 menit** tanpa aktivitas atau saat menekan tombol **`💤 Sleep 10m`**.
  - **Anti-Inspect Element & DOM Scrubbing**: Kode akses hanya hidup di closure memori privat JS (`input.value` hanya menampilkan bullet masker), diawasi `MutationObserver` untuk memblokir perubahan `type="text"`, menonaktifkan salin/tempel-keluar, dan tanpa hash bawaan di repository GitHub.
  - **Challenge-Response Cryptographic Login**: Browser meminta tantangan nonce satu-kali pakai (`POST /api/auth/challenge`) dan hanya mengirim bukti HMAC-SHA256 (`{ challengeId, proof }`) via Web Crypto API — nol plaintext di DevTools Network tab.
  - Hanya berjalan di loopback lokal komputer server (`127.0.0.1`) dengan validasi `Host` header.
  - Autentikasi **PBKDF2-HMAC-SHA256** (100.000 iterasi tersalt) + proteksi brute-force bertingkat.
  - Sesi cookie bertanda tangan **HMAC-SHA256** (`HttpOnly; SameSite=Strict`), terikat IP & User-Agent.
  - Proteksi **CSRF** multi-faktor (`X-CSRF-TOKEN`, `Origin`, `Sec-Fetch-Site`, `X-Requested-With`).
  - **Strict CSP** berbasis `nonce` per request (tanpa inline script), **Rate Limiter**, **Anti-XXE / Zip-Bomb**, dan **Anti-CSV Formula Injection**.
  - **Audit Log anti-tamper** (`storage/logs/audit.log`) dengan rantai hash HMAC + **Rolling Auto-Backup** (`storage/backups/`).
- 📥 **Import & Export Multi-Format**  
  Impor `.xlsx` multi-sheet atau `.csv` anti-duplikat, serta ekspor ke **Excel Multi-Sheet (`.xlsx` berisi `MASTER` + `Jan26`–`Des26` dengan `<mergeCells>`)**, **CSV (`.csv`)**, **PDF (Cetak `rowspan`)**, dan **Word (`.docx` dengan `w:vMerge`)**.
- 🛠️ **Zero-Dependency + Artisan CLI**  
  Berjalan langsung dengan PowerShell 5.1 bawaan Windows + dilengkapi `artisan.ps1` bergaya Laravel.

---

## 🚀 Cara Menjalankan & Menghentikan

### ▶️ Menjalankan Aplikasi
Klik dua kali file:
```text
start-bhp.bat
```
Server akan menyala secara lokal di `http://localhost:8765/` (atau port cadangan jika `8765` terpakai) dan browser terbuka otomatis.

### 🛑 Menghentikan Aplikasi
Klik dua kali file:
```text
end-bhp.bat
```

### 🧑‍💻 Perintah CLI (`artisan.ps1`)
```powershell
.\artisan.ps1 auth:set-code     # Wajib pada instalasi baru: set kode akses (PBKDF2-HMAC-SHA256)
.\artisan.ps1 route:list        # Lihat daftar route & middleware
.\artisan.ps1 backup:create     # Buat snapshot backup CSV manual
.\artisan.ps1 db:verify         # Cek integritas SHA-256 database CSV
.\artisan.ps1 audit:verify      # Cek keutuhan rantai HMAC audit.log
```

---

## 📁 Struktur Proyek (Laravel-Style)

```text
.
├── app/
│   ├── Http/
│   │   ├── Controllers/        # AuthController, ConsumableController, AssetController, HealthController
│   │   ├── Middleware/         # EnsureLocalServer, EnforceSecurityHeaders, RateLimiter, VerifyCsrfToken, Authenticate
│   │   ├── Kernel.ps1          # Pipeline HTTP & dispatcher
│   │   ├── Request.ps1         # Parser HTTP/1.1 & payload
│   │   └── Response.ps1        # Gzip, ETag/304, Security Headers
│   ├── Models/
│   │   └── Consumable.ps1      # Validasi record, normalisasi, proteksi formula CSV
│   └── Services/               # CryptoService, AuditLoggerService, SessionService, BackupService, CsvRepositoryService, ExcelImportService, ViewService
├── bootstrap/                  # app.ps1 & server.ps1 (Loopback TcpListener + RunspacePool)
├── config/                     # app.ps1, database.ps1, security.ps1
├── database/
│   └── pengendalianbaranghabispakai.csv
├── docs/
│   └── spek.md                 # Spesifikasi lengkap infrastruktur, keamanan, API & SOP
├── public/assets/              # CSS & JS terpisah (tanpa inline script)
├── resources/views/            # auth/login.html (Access Gate & Sleep Mode), consumables/index.html
├── routes/                     # web.ps1 & api.ps1
├── storage/                    # backups/, framework/, logs/
├── .env.example
├── artisan.ps1
├── start-bhp.bat / start-bhp.vbs
└── end-bhp.bat / end-bhp.ps1
```

---

## 💙 Credits

*From wild ideas to working solutions — crafted with ♥ by **IT TEAM** · 2026*  
Repository: [`https://github.com/Lukman08/baranghabispakai.git`](https://github.com/Lukman08/baranghabispakai.git)
