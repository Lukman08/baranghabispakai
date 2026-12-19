# Spesifikasi Teknis & Infrastruktur — Pengendalian Barang Habis Pakai (Rust Web v3.0.0)

Dokumen ini mencatat arsitektur lengkap aplikasi web lokal **Pengendalian Barang Habis Pakai — Instalasi IT SIMRS** setelah dirombak total ke **Rust** (`axum` + `tokio`) dengan struktur proyek datar dan sederhana (tanpa framework ala Laravel).

---

## 1. Ringkasan Eksekutif & Optimasi Kecepatan

| Aspek | Spesifikasi |
|---|---|
| **Bahasa & Runtime** | Rust 1.x (`rustc 1.100.1`, `stable-x86_64-pc-windows-gnu`), binary native tunggal |
| **Web Stack** | `axum 0.7` + `tokio` (multi-threaded async runtime, `http1`, `TCP_NODELAY`) |
| **Profil Release** | `opt-level = 3`, `lto = "fat"`, `codegen-units = 1`, `panic = "abort"`, `strip = "symbols"` |
| **Caching Data** | Lock-free `ArcSwap<ConsumablesCacheEntry>` menyimpan JSON mentah + pre-compressed **Brotli** & **Gzip** + `ETag` |
| **Aset & Template** | `web/login.html`, `web/index.html`, `web/css/*`, `web/js/*` dimuat penuh ke RAM saat startup |
| **Concurrency** | `DashMap` (sharded lock-free map) untuk sesi, challenge, lockout, dan sliding-window rate limiter |
| **Database** | CSV UTF-8 BOM (`database/pengendalianbaranghabispakai.csv`, 11 kolom, atomic write `.tmp`) |
| **Kompatibilitas Data** | 100% kompatibel dengan `credentials.json`, `integrity.json`, dan rantai HMAC `audit.log` sebelumnya |

---

## 2. Struktur Proyek Datar (`src/` + `web/`)

```text
baranghabispakai/
├── Cargo.toml                 # Dependensi pure-Rust & optimasi release
├── src/
│   ├── main.rs                # Entrypoint Tokio server (axum::serve) & CLI sederhana
│   ├── lib.rs                 # Ekspor modul & unit test otomatis
│   ├── config.rs              # Pembaca .env, auto 64-hex APP_KEY, konfigurasi aplikasi
│   ├── model.rs               # ConsumableRecord, validasi multi-mode, normalisasi tanggal, proteksi formula CSV
│   ├── security.rs            # Kripto (PBKDF2/HMAC/SHA-256), AuthState (DashMap), AuditLogger, Backup & Integrity
│   ├── storage.rs             # CsvRepository (ArcSwap raw/gzip/br), atomic CSV write & importer XLSX/CSV pure-Rust
│   └── web.rs                 # Axum router, middleware keamanan, RAM view/assets & seluruh HTTP handler
├── web/
│   ├── login.html             # Access Gate langsung + Mode Sleep 10 menit
│   ├── index.html             # Dashboard utama 1:1 Excel
│   ├── css/                   # login.css, consumables.css
│   └── js/                    # theme-init.js, login.js, consumables.js
├── database/
│   └── pengendalianbaranghabispakai.csv
├── storage/
│   ├── backups/               # Rolling snapshot CSV (maks 30 file)
│   ├── framework/             # credentials.json, integrity.json, active-port.txt
│   └── logs/                  # audit.log, security.log, error.log
├── .env / .env.example
├── start-bhp.bat / start-bhp.vbs
└── end-bhp.bat
```

---

## 3. Arsitektur Keamanan Ekstra (7 Lapis)

1. **Isolasi Jaringan & Host Header (`local_server_mw`)**: Socket hanya bind ke `127.0.0.1`; setiap koneksi dicek `ip.is_loopback()` dan header `Host` wajib cocok dengan allowlist (`localhost`, `127.0.0.1`, `[::1]`) untuk mencegah *DNS Rebinding* (`403` + audit `HOST_REJECTED`).
2. **Autentikasi Zero-Exposure Challenge-Response**:
   - Hash kode akses disimpan lokal di `storage/framework/credentials.json` (`PBKDF2-HMAC-SHA256`, `100.000` iterasi, salt 16-byte CSPRNG). `.env.example` mengosongkan `AUTH_LEGACY_SHA256=` (nol kredensial/hash di GitHub).
   - `POST /api/auth/challenge` menerbitkan nonce satu-kali pakai (TTL 60 detik, terikat IP, UA hash, dan pre-auth CSRF). `POST /api/auth/login` hanya menerima `{ challengeId, proof }` (HMAC-SHA256 64-hex dari Web Crypto API); plaintext `code` ditolak (`400`), dan `challengeId` langsung dihapus secara atomik (*anti-replay*).
   - Di sisi client (`web/js/login.js`), tombol tampilkan sandi dihapus, nilai asli hanya hidup di closure memori privat (`secretChars`), `input.value` hanya bullet masker (`\u2022`), dan `MutationObserver` memblokir pengubahan `type="text"` lewat Inspect Element.
   - Lockout brute-force bertingkat: delay `350 ms` per gagal, 5 gagal -> `60 dtk`, 8 gagal -> `180 dtk`, >=10 gagal -> `600 dtk` (reset 30 menit).
3. **Sesi Ketat (`AuthState`)**: Cookie `bhp_sess` bertanda tangan `HMAC-SHA256` (`HttpOnly; SameSite=Strict`), terikat IP & SHA-256 User-Agent, idle **10 menit** (auto-sleep `/?sleep=1`), batas absolut **8 jam**, rotasi ID saat login, maks 20 sesi konkuren.
4. **CSRF Multi-Faktor (`verify_csrf`)**: Wajib lolos `Sec-Fetch-Site`, kecocokan `Origin`/`Host`, header `X-Requested-With: XMLHttpRequest`, dan perbandingan *constant-time* `X-CSRF-TOKEN` (pre-auth double-submit cookie atau token sesi).
5. **Strict Security Headers & CSP Nonce (`security_headers_mw`)**: Nonce acak 128-bit per request (`script-src 'self' 'nonce-...'`), nol inline `<script>`, `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, `Permissions-Policy`, `COOP: same-origin`, `CORP: same-origin`.
6. **Rate Limiting, Anti-XXE, Anti-Zip-Bomb & Anti-CSV Formula Injection**:
   - Sliding-window rate limit per `(bucket, ip)`: `api=120/m`, `auth=20/m`, `import=10/m`.
   - Importer `.xlsx` pure-Rust (`zip` + `quick-xml`) menolak >100 entry, >15 MB/entry, atau >30 MB total dekompresi dengan pembacaan `.take(limit + 1)`.
   - Ekspor CSV melindungi sel diawali `=`, `+`, `@`, `\t`, `\r`, atau `-` (non-angka) dengan prefiks `'`.
   - Allowlist aset statis + canonical path-traversal check; `css/consumables.css` & `js/consumables.js` hanya dapat diakses setelah login (`401` jika belum login).
7. **Audit Log Anti-Tamper & Manifest Integritas Database**:
   - `storage/logs/audit.log` (JSONL) berantai `HMAC-SHA256(APP_KEY, "seq|ts|event|ip|method|path|status|prev_hash|detail_raw")`.
   - `storage/framework/integrity.json` menyimpan SHA-256 CSV + signature `HMAC-SHA256(APP_KEY, "sha256|bytes|records")`.
   - Auto-backup `pre-delete` & `pre-import` serta backup manual dengan retensi rolling 30 file.

---

## 4. Routing & REST API

### Web Routes
| Method | Path | Proteksi | Keterangan |
|---|---|---|---|
| `GET` | `/` , `/login` | Public | Halaman Access Gate + Mode Sleep (`?sleep=1` / `?sleep=manual`) |
| `GET` | `/pengendalian` | Session (redirect `/`) | Dashboard utama Barang Habis Pakai |
| `GET` | `/assets/*path` | Allowlist (`public` / `protected 401`) | Aset dari RAM (`br`/`gzip`/`ETag`/`304`) |

### API Routes
| Method | Endpoint | Proteksi | Fungsi |
|---|---|---|---|
| `GET` | `/api/health` , `/api/server-info` | Rate limit `api` | Status server (`runtime: "rust"`, `apiVersion: 5`, port, timeout sleep) |
| `GET` | `/api/auth/status` | Rate limit `api` | Status autentikasi & CSRF token bila aktif |
| `POST` | `/api/auth/challenge` | `auth` + `csrf:preauth` | Tantangan nonce 60 detik + parameter PBKDF2 |
| `POST` | `/api/auth/login` | `auth` + `csrf:preauth` | Verifikasi HMAC proof Challenge-Response |
| `POST` | `/api/auth/logout` | `api` + Session + `csrf` | Hapus sesi & cookie |
| `GET` | `/api/consumables/items` | `api` + Session | Ambil daftar CSV dari `ArcSwap` (`br`/`gzip`/`ETag`/`304`) |
| `POST` | `/api/consumables/items` | `api` + Session + `csrf` | Tambah/ubah catatan (`batch`/`item`/`subrow`/`edit` + `insertAfterId`) |
| `DELETE` | `/api/consumables/items/:id` | `api` + Session + `csrf` | Hapus catatan (auto-backup `pre-delete`) |
| `POST` | `/api/consumables/import` | `import` + Session + `csrf` | Impor `.xlsx`/`.csv` (maks 10 MB, auto-backup `pre-import`) |
| `GET` | `/api/consumables/export` | `api` + Session | Unduh CSV UTF-8 BOM + anti-formula injection |
| `GET` | `/api/consumables/backups` | `api` + Session | Daftar backup & hasil cek integritas SHA-256 |
| `POST` | `/api/consumables/backups` | `api` + Session + `csrf` | Buat backup CSV manual |

---

## 5. Format Data 1:1 Excel & Fitur Frontend

- Header tabel `#D6DCE5` dengan banner **`CATATAN PENGENDALIAN BARANG HABIS PAKAI / INSTALASI IT SIMRS TAHUN <YYYY>`**.
- Penggabungan sel (`rowspan`) per Batch (`NO`, `TGL TERIMA`) dan per Item (`NAMA BARANG`, `JUMLAH UNIT`).
- Penanganan khusus baris `Jan26` (`STOK SISA THN 2025` pada baris ke-2 sebagai tanggal terima Batch 1 `ADAPTOR UNIVERSAL`).
- Format tanggal Indonesia `DD MMMM YYYY` dengan pelestarian teks literal (`STOK SISA THN 2025`, `9//14`).
- Pelacakan sisa stok (`Terpasang X/Y · Sisa Z` / `✓ Lengkap Y/Y`), highlight peach untuk slot stok/IT, tombol **`＋ Barang`** & **`＋ Pasang`**, smart search/filter mewarisi konteks induk, dan pagination pada batas `ItemGroup`.
- Export client-side `.xlsx` (`MASTER` + 12 sheet `Jan26`–`Des26` dengan `#D6DCE5` dan `<mergeCells>`), PDF (`rowspan`), dan Word (`.docx` dengan `w:vMerge`).

---

## 6. CLI & Operasional

```powershell
# Build release teroptimasi
cargo build --release

# Perintah CLI
.\target\release\baranghabispakai.exe serve [--port 8765] [--no-browser]
.\target\release\baranghabispakai.exe set-code [--code <kode>]
.\target\release\baranghabispakai.exe backup
.\target\release\baranghabispakai.exe verify
.\target\release\baranghabispakai.exe keygen
.\target\release\baranghabispakai.exe help
```
