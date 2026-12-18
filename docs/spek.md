# Spesifikasi Teknis & Infrastruktur — Aplikasi Pengendalian Barang Habis Pakai (Instalasi IT)

> **Dokumen Teknis Resmi** · Versi Aplikasi `2.0.0` (API `v5`)  
> **Repository**: [`https://github.com/Lukman08/baranghabispakai.git`](https://github.com/Lukman08/baranghabispakai.git)  
> **Arsitektur**: Laravel-Style MVC (PowerShell 5.1 + .NET Framework 4.8+ Zero-Dependency)  
> **Model Keamanan**: Localhost-Only (`127.0.0.1`) + 7 Lapis Defense-in-Depth

---

## Daftar Isi
1. [Ringkasan Eksekutif & Ruang Lingkup](#1-ringkasan-eksekutif--ruang-lingkup)
2. [Arsitektur Aplikasi ala Laravel (MVC)](#2-arsitektur-aplikasi-ala-laravel-mvc)
3. [Spesifikasi Infrastruktur & Lingkungan Server](#3-spesifikasi-infrastruktur--lingkungan-server)
4. [Arsitektur Keamanan Ekstra (7 Lapis Defense-in-Depth)](#4-arsitektur-keamanan-ekstra-7-lapis-defense-in-depth)
5. [Skema Database CSV & Manajemen Storage](#5-skema-database-csv--manajemen-storage)
6. [Spesifikasi Routing & REST API](#6-spesifikasi-routing--rest-api)
7. [Fitur Fungsional & Antarmuka Pengguna](#7-fitur-fungsional--antarmuka-pengguna)
8. [Konfigurasi Environment (`.env`) & Referensi CLI (`artisan.ps1`)](#8-konfigurasi-environment-env--referensi-cli-artisanps1)
9. [SOP Operasional, Backup, Hardening OS & Troubleshooting](#9-sop-operasional-backup-hardening-os--troubleshooting)
10. [Catatan Produksi & Roadmap Pengembangan](#10-catatan-produksi--roadmap-pengembangan)

---

## 1. Ringkasan Eksekutif & Ruang Lingkup

### 1.1 Tujuan Sistem
Aplikasi **Pengendalian Barang Habis Pakai — Instalasi IT** adalah sistem manajemen pencatatan penerimaan, distribusi ruangan/unit, dan pemasangan barang habis pakai IT berbasis web lokal. Pada rilis `2.0.0`, seluruh modul **Inventaris Perangkat IT** telah dihapus sepenuhnya sehingga aplikasi berfokus 100% pada pengendalian barang habis pakai dengan keamanan ekstra dan struktur kode modular bergaya Laravel.

### 1.2 Ruang Lingkup Perubahan Utama (`v1` -> `v2.0.0`)
| Aspek | Kondisi Sebelumnya (`v1`) | Kondisi Saat Ini (`v2.0.0`) |
|---|---|---|
| **Modul Aplikasi** | Gabungan Inventaris Aset + Barang Habis Pakai | **Khusus Pengendalian Barang Habis Pakai** (seluruh file/route/database Inventaris dihapus) |
| **Struktur Kode** | Monolitik (`server.ps1`, HTML all-in-one) | **Struktur ala Laravel**: `app/`, `bootstrap/`, `config/`, `database/`, `docs/`, `public/`, `resources/`, `routes/`, `storage/`, `artisan.ps1` |
| **Bind Jaringan** | `0.0.0.0` (terbuka ke LAN/Wi-Fi) | **Loopback-Only `127.0.0.1`** (khusus komputer server lokal) |
| **Hashing Kredensial** | SHA-256 statis tanpa salt | **PBKDF2-HMAC-SHA256** (100.000 iterasi, salt acak 16-byte) + auto-upgrade dari hash legacy |
| **Sesi & CSRF** | Token in-memory tanpa signature + same-origin dasar | **Signed HMAC Cookie** + **Per-Session CSRF Token** + `X-Requested-With` + `Sec-Fetch-Site` |
| **CSP & Asset** | `script-src 'self' 'unsafe-inline'` | **Strict CSP** `script-src 'self' 'nonce-<random>'` (nol inline script) + protected assets |
| **Audit & Integritas** | Tidak ada | **Tamper-Evident Hash-Chained Audit Log** (`audit.log`), Integrity Manifest (`integrity.json`), Rolling Backup (`storage/backups/`) |

---

## 2. Arsitektur Aplikasi ala Laravel (MVC)

Aplikasi mengadopsi konvensi direktori dan siklus pemrosesan permintaan (*Request Lifecycle*) ala Laravel pada runtime Windows PowerShell 5.1.

### 2.1 Peta Direktori Lengkap

```text
baranghabispakai/
├── app/
│   ├── Http/
│   │   ├── Controllers/
│   │   │   ├── AssetController.ps1        # Penyajian aset statis aman (allowlist & proteksi sesi)
│   │   │   ├── AuthController.ps1         # Access Gate / Mode Sleep, login, status sesi, logout, CSRF
│   │   │   ├── ConsumableController.ps1   # Dashboard, CRUD, Import/Export, Backup API
│   │   │   └── HealthController.ps1       # Endpoint /api/health & /api/server-info
│   │   ├── Middleware/
│   │   │   ├── Authenticate.ps1           # Validasi sesi cookie HMAC (redirect/401)
│   │   │   ├── EnforceSecurityHeaders.ps1 # Pembangkitan CSP nonce 128-bit per request
│   │   │   ├── EnsureLocalServer.ps1      # Validasi Loopback IP & Host Header whitelist
│   │   │   ├── RateLimiter.ps1            # Sliding-window rate limiter per IP & bucket
│   │   │   └── VerifyCsrfToken.ps1        # Validasi CSRF multi-faktor pada POST/DELETE
│   │   ├── Kernel.ps1                     # Pipeline HTTP, routing dispatch, error handler
│   │   ├── Request.ps1                    # Parser HTTP/1.1, header/body cap, JSON & cookie helper
│   │   └── Response.ps1                   # Response builder, Gzip, ETag/304, Security Headers
│   ├── Models/
│   │   └── Consumable.ps1                 # Validasi payload, normalisasi, sanitasi CSV formula
│   └── Services/
│       ├── AuditLoggerService.ps1         # Tamper-evident JSONL hash-chain audit logger
│       ├── BackupService.ps1              # Snapshot backup rolling + manifest integritas SHA-256
│       ├── CryptoService.ps1              # CSPRNG, PBKDF2-HMAC-SHA256, HMAC-SHA256, constant-time compare
│       ├── CsvRepositoryService.ps1       # Atomic CSV I/O, locking, cache ETag/Gzip
│       ├── ExcelImportService.ps1         # Parser XLSX/CSV dengan anti-XXE & anti-Zip-Bomb
│       ├── SessionService.ps1             # Session store terikat IP+UA, GC, brute-force lockout
│       └── ViewService.ps1                # Template cache & injeksi token ({{CSP_NONCE}}, {{CSRF_TOKEN}})
├── bootstrap/
│   ├── app.ps1                            # Container bootstrap, .env loader, auto APP_KEY, SyncState
│   └── server.ps1                         # Loopback TcpListener & RunspacePool (1..8 worker)
├── config/
│   ├── app.ps1                            # Konfigurasi aplikasi, versi, port, path
│   ├── database.ps1                       # Konfigurasi driver CSV, header, retry lock, backup
│   └── security.ps1                       # Konfigurasi keamanan, CSP, rate limit, allowlist aset
├── database/
│   └── pengendalianbaranghabispakai.csv   # Database utama UTF-8 BOM (521+ catatan)
├── docs/
│   └── spek.md                            # Dokumentasi spesifikasi teknis & infrastruktur (dokumen ini)
├── public/
│   └── assets/
│       ├── css/                           # Stylesheet terpisah (login.css, consumables.css)
│       └── js/                            # Script terpisah (theme-init.js, login.js, consumables.js)
├── resources/
│   └── views/
│       ├── auth/login.html                # Halaman Access Gate langsung + Mode Sleep 10 menit
│       └── consumables/index.html         # Halaman utama pengendalian barang habis pakai
├── routes/
│   ├── api.ps1                            # Definisi route API & middleware per endpoint
│   └── web.ps1                            # Definisi route halaman & aset statis
├── storage/
│   ├── backups/                           # Rolling snapshot CSV (otomatis & manual, maks 30 file)
│   ├── framework/                         # credentials.json, integrity.json, active-port.txt
│   └── logs/                              # audit.log, security.log, error.log, startup-error.log
├── .env                                   # Konfigurasi rahasia lokal (APP_KEY, parameter runtime)
├── .env.example                           # Template konfigurasi environment
├── .gitignore                             # Pengecualian file sensitif & runtime
├── artisan.ps1                            # CLI administrasi ala Laravel
├── end-bhp.bat                            # Launcher penghenti server
├── end-bhp.ps1                            # Script penghenti proses server
├── README.md                              # Panduan ringkas penggunaan
├── start-bhp.bat                          # Launcher utama (klik dua kali untuk menjalankan)
└── start-bhp.vbs                          # Smart silent launcher (anti-duplikat & deteksi error)
```

### 2.2 Siklus Permintaan (*Request Lifecycle*)

```mermaid
flowchart LR
    A["Browser Lokal<br/>(127.0.0.1)"] --> B["TcpListener<br/>(Loopback 127.0.0.1)"]
    B --> C["RunspacePool Worker<br/>(1..8 Threads)"]
    C --> D["Read-HttpRequest<br/>(Header <=16KB, Body <=10MB)"]
    D --> E["Global Middleware:<br/>1. EnforceSecurityHeaders (Nonce)<br/>2. EnsureLocalServer (IP & Host)"]
    E --> F["Session Resolver<br/>(HMAC Cookie + IP + UA)"]
    F --> G["Route Matcher<br/>(web.ps1 + api.ps1)"]
    G --> H["Route Middleware Pipeline:<br/>throttle -> auth -> csrf"]
    H --> I["Controller & Services<br/>(CsvRepository / ExcelImport / Backup)"]
    I --> J["AuditLoggerService<br/>(Hash-Chained audit.log)"]
    I --> K["Response Builder<br/>(Strict CSP + Gzip + ETag)"]
```

---

## 3. Spesifikasi Infrastruktur & Lingkungan Server

### 3.1 Kebutuhan Perangkat Keras & Sistem Operasi
| Komponen | Minimum | Direkomendasikan |
|---|---|---|
| **Sistem Operasi** | Windows 7 SP1 / Windows Server 2012 R2 | Windows 10 / Windows 11 (64-bit) / Windows Server 2019+ |
| **Runtime** | Windows PowerShell 5.1 + .NET Framework 4.7.2 | Windows PowerShell 5.1 + .NET Framework 4.8+ |
| **CPU** | 2 Core x64 (1.6 GHz) | 4 Core x64 (2.4 GHz+) |
| **RAM** | 2 GB | 4 GB+ |
| **Penyimpanan** | 100 MB ruang bebas (aplikasi + backup + log) | SSD dengan ruang bebas >= 1 GB |
| **Browser Klien** | Edge / Chrome / Firefox modern (ES6+) | Edge / Chrome versi terbaru |

> **Zero-Dependency Runtime**: Tidak membutuhkan Node.js, Python, PHP, Apache, Nginx, atau DBMS eksternal. Seluruh server HTTP, enkripsi, ZIP/XLSX parser, dan CSV repository dijalankan menggunakan .NET Framework bawaan Windows (`System.Net.Sockets.TcpListener`, `System.Security.Cryptography`, `System.IO.Compression.ZipArchive`, `Microsoft.VisualBasic.FileIO.TextFieldParser`, `System.Web.Script.Serialization.JavaScriptSerializer`).

### 3.2 Topologi Jaringan & Konfigurasi Port
- **Binding Alamat IP**: `[System.Net.IPAddress]::Loopback` (`127.0.0.1`). Server **tidak** melakukan bind pada `0.0.0.0` maupun IP LAN fisik.
- **Port Utama**: `8765` (dikonfigurasi lewat `APP_PORT` pada `.env`).
- **Port Cadangan Otomatis (Fallback)**: Jika `8765` dipakai aplikasi lain atau diblokir oleh reserved port Hyper-V/WSL, server otomatis mencoba secara berurutan: `8780`, `8767`, `8768`, `8865`, `8876`, `8965`.
- **Kebijakan Firewall**: Tidak diperlukan rule masuk (*inbound rule*) pada Windows Firewall karena trafik hanya berasal dan berakhir di interface loopback `127.0.0.1`.
- **Konkurensi**: Menggunakan PowerShell `RunspacePool(1, 8)` dengan sinkronisasi `$global:SyncState` dan `System.Threading.Monitor` untuk lock terpisah (`AuthLock`, `ConsumablesDbLock`, `AuditLock`, `RateLock`).

### 3.3 Manajemen Proses & Port Aktif
- File `storage/framework/active-port.txt` mencatat nomor port yang sedang aktif selama server berjalan dan dihapus otomatis saat server berhenti.
- `start-bhp.vbs` mendeteksi apakah server sudah aktif via `GET http://127.0.0.1:<port>/api/server-info` (`app: "baranghabispakai"`, `apiVersion: 5`) sebelum membuka browser, sehingga klik berulang tidak memunculkan proses ganda.
- `end-bhp.ps1` menghentikan proses PowerShell yang menjalankan `bootstrap\server.ps1` atau `artisan.ps1 serve` melalui CIM/WMI atau fallback `netstat.exe` khusus `127.0.0.1:<port>`.

---

## 4. Arsitektur Keamanan Ekstra (7 Lapis Defense-in-Depth)

Aplikasi menerapkan **7 lapis keamanan** yang saling melengkapi:

### Lapis 1 — Isolasi Jaringan & Validasi Host (`EnsureLocalServer`)
1. Socket `TcpListener` hanya mendengarkan `127.0.0.1`.
2. Setiap koneksi masuk diverifikasi ulang `[System.Net.IPAddress]::IsLoopback($RemoteAddress)`.
3. Header `Host` wajib cocok dengan allowlist (`localhost`, `127.0.0.1`, `[::1]`) untuk mencegah serangan **DNS Rebinding**. Permintaan dengan `Host` asing diblokir dengan `403 Forbidden` dan dicatat sebagai `HOST_REJECTED`.

### Lapis 2 — Autentikasi Kriptografis Zero-Exposure & Brute-Force Protection
- **Algoritma Password/Kode Akses**: `PBKDF2-HMAC-SHA256` (`100.000` iterasi, salt acak 16-byte CSPRNG, output 32-byte) disimpan lokal di `storage/framework/credentials.json` (dikecualikan dari Git):
  `pbkdf2_sha256$100000$<base64_salt>$<base64_hash>`
- **Zero-Exposure Challenge-Response (`POST /api/auth/challenge` -> `POST /api/auth/login`)**:
  - Browser tidak pernah mengirim kode akses plaintext di payload jaringan (Network tab hanya memuat `{ challengeId, proof }` berupa HMAC-SHA256 64-hex).
  - Server menerbitkan tantangan satu kali pakai (`challengeId` 32-hex + nonce CSPRNG 64-hex, TTL 60 detik, terikat IP, User-Agent hash, dan pre-auth CSRF token).
  - Client menurunkan kunci via Web Crypto API (`crypto.subtle`) sesuai salt/iterasi server dan menandatangani `"<nonce>:<csrfToken>"`, lalu server memverifikasi HMAC secara *constant-time* dan langsung menghanguskan `challengeId` (*anti-replay*). Permintaan login dengan field plaintext `code` ditolak (`400 Bad Request`).
- **Proteksi Anti-Inspect Element & DOM Scrubbing (`login.js`)**:
  - Tidak ada tombol tampilkan sandi; input `#accessCode` dikunci pada `type="password"` dengan `autocomplete="new-password"`.
  - Karakter kode akses disimpan hanya di closure privat memori JS (`secretChars`), sementara DOM `input.value` hanya berisi masker bullet (`\u2022`) sehingga Inspect Element maupun `accessCode.value` di Console tidak menyingkap karakter asli.
  - `MutationObserver` memantau perubahan atribut `type` dan `value` secara real-time: upaya mengubah `type="text"` lewat Inspect Element otomatis memaksa kembali `type="password"` dan menghapus buffer input. Event `copy`, `cut`, `dragstart`, `contextmenu`, serta `pageshow`/`beforeunload`/`visibilitychange` juga dibersihkan/diblokir.
- **Tanpa Hash Hardcoded di Repository**: `.env.example` mengosongkan `AUTH_LEGACY_SHA256=` sehingga tidak ada kredensial atau hash bawaan yang ikut terunggah ke GitHub. Instalasi baru menetapkan kode akses secara lokal lewat `.\artisan.ps1 auth:set-code`.
- **Constant-Time Comparison & Lockout Progresif**: Seluruh perbandingan bukti dan token memakai `Test-ConstantTimeEquals` (XOR byte-per-byte). Setiap kegagalan diberi delay `350 ms`; percobaan salah ke-5 -> kunci `60 dtk`, ke-8 -> `180 dtk`, >=10 -> `600 dtk` (reset window 30 menit).

### Lapis 3 — Manajemen Sesi Ketat (`SessionService`)
- **Signed Session Cookie**: Cookie `bhp_sess` berformat `<64-hex sessionId>.<64-hex HMAC-SHA256(APP_KEY, sessionId)>` dengan atribut `HttpOnly; SameSite=Strict; Path=/; Max-Age=28800`.
- **Session Binding**: Setiap sesi diikat pada **IP klien** dan **SHA-256 User-Agent** (`UaHash`). Perubahan IP atau User-Agent otomatis membatalkan otorisasi sesi.
- **Session Rotation & Batas Waktu**: ID sesi selalu dirotasi saat login sukses (*anti-session fixation*). Batas idle **10 menit** (selaras auto-sleep otomatis ke `/?sleep=1`) dan batas absolut **8 jam**. Maksimal 20 sesi konkuren di memori dengan eviksi otomatis sesi tertua.

### Lapis 4 — Proteksi CSRF Multi-Faktor (`VerifyCsrfToken`)
Seluruh request mutasi (`POST`, `PUT`, `PATCH`, `DELETE`) wajib lolos **empat pemeriksaan** sekaligus:
1. `Sec-Fetch-Site` harus `same-origin` atau `none` (jika header dikirim browser).
2. `Origin` harus cocok persis dengan `Host` (menolak `Origin: null` dan origin lintas domain).
3. Header `X-Requested-With: XMLHttpRequest` wajib ada.
4. Header `X-CSRF-TOKEN` diverifikasi secara *constant-time*:
   - Untuk `/api/auth/login` (*pre-auth*): mencocokkan token `<meta name="csrf-token">` dengan cookie bertanda tangan `bhp_csrf` (*Double-Submit Signed Cookie*).
   - Untuk semua endpoint terautentikasi: mencocokkan dengan `CsrfToken` unik milik sesi aktif.

### Lapis 5 — Strict Security Headers & Content Security Policy (CSP)
Setiap HTTP response menyertakan header berikut:
- `Content-Security-Policy`:
  `default-src 'self'; script-src 'self' 'nonce-<random_128bit>'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'`
- `X-Content-Type-Options: nosniff`
- `X-Frame-Options: DENY`
- `Referrer-Policy: no-referrer`
- `Permissions-Policy: camera=(), microphone=(), geolocation=(), payment=(), usb=()`
- `Cross-Origin-Opener-Policy: same-origin`
- `Cross-Origin-Resource-Policy: same-origin`
- `X-Permitted-Cross-Domain-Policies: none`

> Seluruh JavaScript UI telah dipisahkan ke berkas eksternal di `public/assets/js/` dan dimuat dengan atribut `nonce="{{CSP_NONCE}}"` — **nol** inline `<script>` di HTML.

### Lapis 6 — Rate Limiting, Sanitasi Input & Proteksi Berkas
- **Sliding-Window Rate Limiter** (`RateLimiter.ps1`):
  - Bucket `api`: maks `120` request/menit.
  - Bucket `auth`: maks `20` request/menit (mengakomodasi 2 langkah challenge + proof per upaya login).
  - Bucket `import`: maks `10` request/menit.
- **Anti-XXE & Anti-Zip-Bomb** pada import `.xlsx` (`ExcelImportService.ps1`):
  - `XmlReaderSettings.DtdProcessing = Prohibit` dan `XmlResolver = $null` mencegah *XML External Entity (XXE)* injection.
  - Batas jumlah entry ZIP maks `100` file, maks ukuran per entry `15 MB`, dan batas dekompresi total maks `30 MB` saat membaca stream.
- **Anti-CSV Formula Injection** (`Protect-CsvFormulaCell`):
  - Nilai sel yang diawali `=`, `+`, `@`, tab, carriage return, atau `-` (selain angka negatif valid) otomatis diberi prefiks `'` saat diekspor ke CSV (baik dari server `/api/consumables/export` maupun dari browser `exportCsvFile()`).
- **Anti-Path Traversal & Protected Assets** (`AssetController.ps1`):
  - Path aset dicek terhadap null-byte, `..`, canonical path containment dalam `public/assets/`, dan daftar allowlist eksplisit.
  - Aset dashboard (`css/consumables.css`, `js/consumables.js`) masuk kategori **Protected Assets** dan hanya dapat diunduh setelah terautentikasi (`401` jika belum login).
- **Sanitasi Input**: Penghapusan control characters dan validasi batas panjang ketat di `ConvertTo-ConsumableRecord`.

### Lapis 7 — Audit Log Anti-Tamper & Manifest Integritas Database
- **Tamper-Evident Audit Log (`storage/logs/audit.log`)**: Format JSON Lines (JSONL). Setiap baris ke-`N` memuat `prev_hash` (hash baris `N-1`) dan `hash = HMAC-SHA256(APP_KEY, "$seq|$ts|$event|$ip|$method|$path|$status|$prev_hash|$detailJson")`. Modifikasi, penyisipan, atau penghapusan 1 karakter di tengah log langsung terdeteksi oleh `.\artisan.ps1 audit:verify`.
- **Database Integrity Manifest (`storage/framework/integrity.json`)**: Menyimpan SHA-256 file CSV, ukuran byte, jumlah catatan, dan signature `HMAC-SHA256` yang diverifikasi via `.\artisan.ps1 db:verify`.
- **Rolling Backup Otomatis (`storage/backups/`)**: Snapshot otomatis dibuat tepat sebelum operasi destruktif atau massal (`pre-delete`, `pre-import`) serta backup manual dari tombol UI maupun CLI (`backup:create`), dengan retensi hingga 30 file terbaru.

---

## 5. Skema Database CSV & Manajemen Storage

### 5.1 Lokasi & Format Berkas
- **File Utama**: `database/pengendalianbaranghabispakai.csv`
- **Encoding**: UTF-8 dengan BOM (`0xEF 0xBB 0xBF`) agar kolom terbaca rapi saat dibuka langsung di Microsoft Excel.
- **Line Ending**: CRLF (`\r\n`).
- **Mekanisme Penulisan**: *Atomic Write* melalui file `.tmp` + `[System.IO.File]::Replace(...)` dengan 3 kali percobaan ulang (jeda `80 ms`) bila file sementara terkunci aplikasi lain.

### 5.2 Struktur 11 Kolom CSV
| # | Nama Kolom | Tipe / Format | Keterangan |
|---|---|---|---|
| 1 | `No` | Integer (`1..N`) | Nomor urut otomatis per kombinasi `Tahun` & `Bulan` |
| 2 | `Sheet` | String (`Jan26`..`Des26`) | Label sheet Excel bulanan (`PREFIX + YY`) |
| 3 | `Tahun` | Integer (`2000..2099`) | Tahun pencatatan |
| 4 | `Bulan` | String (`Januari`..`Desember`) | Nama bulan dalam bahasa Indonesia |
| 5 | `Tgl Terima` | String (`YYYY-MM-DD` / teks legacy) | Tanggal barang diterima (wajib pada form input baru) |
| 6 | `Nama Barang` | String (maks 200 karakter) | Nama / spesifikasi barang habis pakai |
| 7 | `Jumlah Unit` | String (maks 40 karakter) | Kuantitas (angka atau angka + satuan) |
| 8 | `Ruangan/Unit` | String (maks 150 karakter) | Lokasi unit atau ruangan pemakai |
| 9 | `Tgl Pemasangan` | String (`YYYY-MM-DD` / opsional) | Tanggal pemasangan; jika kosong berstatus **Belum dipasang** |
| 10 | `Keterangan` | String (maks 500 karakter) | Catatan tambahan opsional |
| 11 | `ID` | String (UUID v4 / `[a-zA-Z0-9\-_]{4,64}`) | Pengenal unik catatan |

> **Multi-Mode Excel Batch / Item / Sub-Row (`ConvertTo-ConsumableRecord` & `insertAfterId`)**: Backend mendukung mode `batch` (`roomUnit` opsional), mode `item` (barang tambahan dalam batch yang sama dengan `Tgl Terima` kosong & `roomUnit` opsional), mode `subrow` (baris distribusi tambahan dengan `Nama Barang` & `Jumlah Unit` kosong serta wajib mengisi minimal `Ruangan/Unit`, `Tgl Pemasangan`, atau `Keterangan`), dan mode `edit`. Penyisipan baru menerima parameter `insertAfterId` agar baris baru ditempatkan persis di bawah batch/item induknya pada CSV.
> **Penanganan Khusus `Jan26`**: Parser UI & export (`buildExcelBatches`) otomatis menggabungkan baris lanjutan `Jan26` yang meletakkan label literal `STOK SISA THN 2025` pada baris ke-2 sebagai `TGL TERIMA` milik Batch 1 (`ADAPTOR UNIVERSAL`, 2 unit: `RT` dan `IT`).

### 5.3 Deduplikasi Saat Import (`.xlsx` / `.csv`)
- Jika baris impor membawa kolom `ID` eksplisit yang sudah ada -> dilewati (*skipped*).
- Jika `ContentKey` (`year|month|receivedDate|itemName|quantity|roomUnit|installDate|notes` dinormalisasi) sudah ada pada database -> dihitung sebagai duplikat (*skipped*) sehingga data lama tidak tertimpa.

---

## 6. Spesifikasi Routing & REST API

### 6.1 Web Routes (`routes/web.ps1`)
| Method | Path | Middleware | Controller | Keterangan |
|---|---|---|---|---|
| `GET` | `/` | `local`, `headers` | `Invoke-LoginPage` | Halaman Access Gate langsung + Mode Sleep (`?sleep=1` / `?sleep=manual`) |
| `GET` | `/login` | `local`, `headers` | `Invoke-LoginPage` | Alias Access Gate + penerbitan cookie `bhp_csrf` |
| `GET` | `/pengendalian` | `local`, `headers`, `auth:redirect` | `Invoke-DashboardPage` | Dashboard utama Barang Habis Pakai |
| `GET` | `/assets/*` | `local`, `headers` | `Invoke-ServeAsset` | Aset CSS/JS (public vs protected allowlist) |

> **Redirect Kanonik**: `/index`, `/index.html` -> `/`; `/login.html`, `/login/` -> `/login`; `/pengendalian.html`, `/pengendalian/` -> `/pengendalian`.  
> **Rute Terhapus**: `/inventaris`, `/api/items`, `/api/specs`, `/api/scan`, `/api/client-specs` seluruhnya mengembalikan `404 Not Found`.

### 6.2 API Routes (`routes/api.ps1`)
| Method | Endpoint | Middleware | Fungsi |
|---|---|---|---|
| `GET` | `/api/health` | `throttle:api` | Status kesehatan server (`app: "baranghabispakai"`, `apiVersion: 5`, `localOnly: true`) |
| `GET` | `/api/server-info` | `throttle:api` | Informasi port, URL lokal, dan timeout auto-sleep |
| `GET` | `/api/auth/status` | `throttle:api` | Status sesi aktif & CSRF token bila terautentikasi |
| `POST` | `/api/auth/challenge` | `throttle:auth`, `csrf:preauth` | Terbitkan tantangan nonce satu-kali pakai (60s TTL) + parameter PBKDF2 |
| `POST` | `/api/auth/login` | `throttle:auth`, `csrf:preauth` | Verifikasi bukti HMAC Challenge-Response (`{ challengeId, proof }`), terbitkan `bhp_sess` |
| `POST` | `/api/auth/logout` | `throttle:api`, `auth:json`, `csrf:session` | Hapus sesi & kosongkan cookie |
| `GET` | `/api/consumables/items` | `throttle:api`, `auth:json` | Daftar seluruh item CSV (ETag + `304 Not Modified` + Gzip) |
| `POST` | `/api/consumables/items` | `throttle:api`, `auth:json`, `csrf:session` | Tambah atau perbarui catatan barang habis pakai |
| `DELETE` | `/api/consumables/items/{id}` | `throttle:api`, `auth:json`, `csrf:session` | Hapus catatan (membuat auto-backup `pre-delete` terlebih dahulu) |
| `POST` | `/api/consumables/import` | `throttle:import`, `auth:json`, `csrf:session` | Impor `.xlsx` multi-sheet atau `.csv` (auto-backup `pre-import`) |
| `GET` | `/api/consumables/export` | `throttle:api`, `auth:json` | Unduh CSV UTF-8 dengan proteksi formula injection |
| `GET` | `/api/consumables/backups` | `throttle:api`, `auth:json` | Daftar snapshot backup & status integritas database |
| `POST` | `/api/consumables/backups` | `throttle:api`, `auth:json`, `csrf:session` | Buat snapshot backup manual ke `storage/backups/` |

---

## 7. Fitur Fungsional & Antarmuka Pengguna

- **Tema macOS Liquid Glass (Light & Dark)**: Preferensi tersimpan di `localStorage` (`bhpTheme`).
- **Auto-Sleep 10 Menit (Mode Sleep PC Server)**: Pengawas aktivitas (*idle watcher*) otomatis mengakhiri sesi dan mengalihkan ke tampilan **Mode Sleep** (`/?sleep=1`) dengan jam besar, ikon bulan bercahaya, dan tombol **Bangunkan & Masuk** setelah 10 menit tanpa interaksi (atau klik tombol **`💤 Sleep 10m`** di topbar kapan saja menuju `/?sleep=manual`).
- **Tampilan Tabel 1:1 Excel (`CATATAN PENGENDALIAN BARANG HABIS PAKAI` / `INSTALASI IT SIMRS TAHUN <YYYY>`)**: Header `#D6DCE5`, garis kisi spreadsheet, sel tergabung (`rowspan`) per Batch (`NO`, `TGL TERIMA`) dan per Item (`NAMA BARANG`, `JUMLAH UNIT`), serta format tanggal Indonesia `DD MMMM YYYY` (dengan pelestarian label literal seperti `STOK SISA THN 2025` dan `9//14`).
- **Pelacakan Stok & Aksi Kontekstual**: Badge stok per item (`Terpasang X/Y · Sisa Z` atau `✓ Lengkap Y/Y`), highlight peach pada slot stok/IT yang belum dipasang, slot virtual untuk sisa unit yang belum didistribusikan, tombol **`＋ Barang`** langsung pada kolom Batch, tombol **`＋ Pasang`** pada item/slot, serta **`✓` Quick Install**.
- **KPI & Rekap Tahunan Akurat Berbasis Batch**: Menghitung *Total Jenis Barang*, *Total Jumlah Unit*, *Unit Sudah Dipasang*, dan *Sisa / Belum Dipasang* secara presisi, beserta navigasi sheet bulanan (`Jan26`..`Des26` + `Semua Bulan`).
- **Smart Search, Filter & Pagination**: Pencarian mewarisi konteks induk (`TGL TERIMA`, `NAMA BARANG`, `JUMLAH UNIT`), filter Ruangan/Unit & Status, dan pagination memotong bersih pada batas `ItemGroup` (tidak pernah memecah `rowspan`).
- **Import Multi-Sheet `.xlsx` & `.csv`**: Dengan popup progres ala macOS, deteksi nama sheet (`Jan26`, `Agust`, `Sept26`, dst.), dan konversi tanggal serial Excel (`1900`/`1904`).
- **Export Multi-Format 1:1 Excel**:
  - **Excel Multi-Sheet (`.xlsx`)**: Sheet **`MASTER`** (rekap Jan–Des) + **12 sheet bulanan (`Jan26`–`Des26`)** dengan header `#D6DCE5`, judul `INSTALASI IT SIMRS TAHUN <YYYY>`, format `DD MMMM YYYY`, baris distribusi diperluas hingga `JUMLAH UNIT`, dan `<mergeCells>` asli pada `A/B` dan `C/D`.
  - **CSV (`.csv`)**: UTF-8 BOM + CSV Formula Injection Protection.
  - **PDF / Cetak**: Tata letak A4 Landscape dengan header `#D6DCE5` dan `rowspan` Batch/Item asli.
  - **Word (`.docx`)**: Dokumen Word XML landscape dengan `w:vMerge` vertikal dan header `#D6DCE5`.
- **Tombol Backup & Logout di Topbar**: `💾 Backup` untuk snapshot instan dan `🔒 Logout` untuk mengunci sesi.

---

## 8. Konfigurasi Environment (`.env`) & Referensi CLI (`artisan.ps1`)

### 8.1 Variabel `.env`
| Variabel | Default | Keterangan |
|---|---|---|
| `APP_NAME` | `"Pengendalian Barang Habis Pakai — Instalasi IT"` | Judul aplikasi |
| `APP_ENV` | `production` | Lingkungan eksekusi |
| `APP_KEY` | *(auto-generated 64-hex)* | Kunci rahasia HMAC-SHA256 (token sesi, CSRF, audit chain, integrity manifest) |
| `APP_HOST` | `127.0.0.1` | Alamat host lokal |
| `APP_PORT` | `8765` | Port HTTP utama |
| `SESSION_COOKIE_NAME` | `bhp_sess` | Nama cookie sesi |
| `CSRF_COOKIE_NAME` | `bhp_csrf` | Nama cookie CSRF pre-auth |
| `SESSION_IDLE_MINUTES` | `10` | Batas idle sesi & auto-sleep (menit) |
| `SESSION_ABSOLUTE_HOURS` | `8` | Masa berlaku maksimum sesi (jam) |
| `SESSION_MAX_CONCURRENT` | `20` | Batas sesi aktif bersamaan |
| `AUTH_PBKDF2_ITERATIONS` | `100000` | Jumlah iterasi PBKDF2-HMAC-SHA256 |
| `AUTH_LEGACY_SHA256` | *(kosong di `.env.example`)* | Opsional hash SHA-256 transisi lokal (kosong pada repository publik) |
| `RATE_LIMIT_API_PER_MIN` | `120` | Batas request/menit endpoint umum |
| `RATE_LIMIT_AUTH_PER_MIN` | `20` | Batas request autentikasi/menit (challenge + login) |
| `RATE_LIMIT_IMPORT_PER_MIN` | `10` | Batas unggah impor/menit |
| `MAX_BODY_BYTES` | `10485760` | Ukuran body maksimum (10 MB) |
| `BACKUP_MAX_FILES` | `30` | Jumlah maksimum file backup yang dipertahankan |

### 8.2 Perintah CLI `artisan.ps1`
```powershell
.\artisan.ps1 help                     # Tampilkan bantuan perintah
.\artisan.ps1 serve [-Port 8765]       # Jalankan server HTTP lokal di foreground
.\artisan.ps1 route:list               # Tampilkan daftar route & middleware
.\artisan.ps1 key:generate             # Rotasi APP_KEY HMAC baru di .env
.\artisan.ps1 auth:set-code            # Set / ubah kode akses (PBKDF2-HMAC-SHA256)
.\artisan.ps1 backup:create            # Buat snapshot backup database CSV manual
.\artisan.ps1 db:verify                # Verifikasi SHA-256 database CSV terhadap manifest
.\artisan.ps1 audit:verify             # Verifikasi seluruh rantai HMAC di storage/logs/audit.log
.\artisan.ps1 audit:tail -Lines 20     # Tampilkan 20 catatan audit terbaru
```

---

## 9. SOP Operasional, Backup, Hardening OS & Troubleshooting

### 9.1 SOP Menjalankan & Menghentikan
1. **Menjalankan**: Klik dua kali `start-bhp.bat` (atau jalankan `.\artisan.ps1 serve`). Browser otomatis membuka `http://localhost:8765/`.
2. **Menghentikan**: Klik dua kali `end-bhp.bat` atau tekan `Ctrl+C` jika dijalankan via `artisan.ps1 serve`.

### 9.2 SOP Backup & Disaster Recovery
- **Pembuatan Backup**: Backup otomatis tersimpan di `storage/backups/bhp-YYYYMMDD-HHmmss-<reason>.csv` sebelum operasi hapus/impor, atau buat kapan saja dengan klik `💾 Backup` / `.\artisan.ps1 backup:create`.
- **Prosedur Restore**:
  1. Hentikan server menggunakan `end-bhp.bat`.
  2. Salin file backup pilihan dari `storage/backups/` ke `database/pengendalianbaranghabispakai.csv`.
  3. Jalankan `.\artisan.ps1 db:verify` (atau perbarui manifest) lalu nyalakan server kembali.

### 9.3 Rekomendasi Hardening Sistem Operasi (NTFS ACL)
Untuk lingkungan komputer kantor bersama, disarankan membatasi hak akses NTFS pada file sensitif (`.env`, `storage/`, `database/`) agar hanya akun Administrator dan akun user operator server yang dapat membaca/menulis:
```powershell
icacls ".env" /inheritance:r /grant:r "$($env:USERNAME):(R,W)" "Administrators:(F)"
icacls "storage" /inheritance:r /grant:r "$($env:USERNAME):(OI)(CI)(M)" "Administrators:(OI)(CI)(F)"
```

### 9.4 Troubleshooting
| Gejala | Penyebab Umum | Solusi |
|---|---|---|
| Browser menampilkan error koneksi | Server belum dijalankan | Klik `start-bhp.bat` atau cek `storage/logs/startup-error.log` |
| Error `File database sedang dibuka atau dikunci` | `pengendalianbaranghabispakai.csv` sedang dibuka di Excel | Tutup jendela Excel yang membuka file CSV tersebut, lalu ulangi simpan |
| Status `403 Host header tidak diizinkan` | Akses memakai hostname non-standar | Akses selalu via `http://localhost:8765/` atau `http://127.0.0.1:8765/` |
| Status `403 Token CSRF` saat login/simpan | Halaman dibuka sebelum server restart | Tekan `F5` / `Ctrl+R` untuk memuat ulang token CSRF terbaru |
| `db:verify` melaporkan perubahan CSV | CSV diedit manual lewat Excel/editor luar | Pastikan perubahan memang sah, lalu jalankan backup dan sinkronkan lewat simpan/update |

---

## 10. Catatan Produksi & Roadmap Pengembangan

- **Catatan Produksi**:
  - Jangan menyalin file `.env` dan isi folder `storage/` ke repository publik (sudah dikecualikan di `.gitignore`).
  - Pada instalasi baru hasil clone, wajib tetapkan kode akses lokal pertama kali menggunakan `.\artisan.ps1 auth:set-code` sebelum menyalakan server (tidak ada hash bawaan di repository).
  - Lakukan pemeriksaan berkala `.\artisan.ps1 audit:verify` dan `.\artisan.ps1 db:verify`.
- **Roadmap Pengembangan**:
  - Dukungan multi-operator dengan RBAC (*Admin IT* vs *Operator Pencatat*).
  - Penambahan opsi migrasi backend database ke SQLite apabila volume catatan melebihi puluhan ribu baris per tahun.
  - Otomatisasi ekspor laporan bulanan terjadwal ke folder arsip lokal.
