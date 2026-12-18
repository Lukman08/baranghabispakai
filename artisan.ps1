param(
    [Parameter(Position = 0)]
    [string]$Command = "help",
    [int]$Port = 0,
    [switch]$NoBrowser,
    [string]$Code = "",
    [int]$Lines = 20
)

$ErrorActionPreference = "Stop"
$rootDir = $PSScriptRoot

function Show-ArtisanHelp {
    Write-Host ""
    Write-Host "Pengendalian Barang Habis Pakai - Artisan CLI (Laravel-Style)" -ForegroundColor Cyan
    Write-Host "Penggunaan: .\artisan.ps1 <perintah> [opsi]"
    Write-Host ""
    Write-Host "Daftar Perintah:" -ForegroundColor Yellow
    Write-Host "  serve [-Port 8765] [-NoBrowser]   Jalankan server HTTP lokal (127.0.0.1)"
    Write-Host "  route:list                        Tampilkan seluruh route & middleware"
    Write-Host "  key:generate                      Rotasi APP_KEY HMAC 256-bit baru di .env"
    Write-Host "  auth:set-code [-Code <kode>]      Set / ubah kode akses (PBKDF2-HMAC-SHA256)"
    Write-Host "  backup:create                     Buat snapshot backup database CSV"
    Write-Host "  db:verify                         Verifikasi integritas SHA-256 database CSV"
    Write-Host "  audit:verify                      Verifikasi rantai HMAC audit.log"
    Write-Host "  audit:tail [-Lines 20]            Tampilkan log audit terbaru"
    Write-Host "  help                              Tampilkan bantuan ini"
    Write-Host ""
}

$cmdLower = $Command.Trim().ToLowerInvariant()
if ($cmdLower -eq "help" -or $cmdLower -eq "-h" -or $cmdLower -eq "--help") {
    Show-ArtisanHelp
    exit 0
}

if ($cmdLower -eq "serve") {
    $serverScript = Join-Path (Join-Path $rootDir "bootstrap") "server.ps1"
    $serveParams = @{}
    if ($Port -gt 0) { $serveParams["Port"] = $Port }
    if ($NoBrowser) { $serveParams["NoBrowser"] = $true }
    & $serverScript @serveParams
    exit $LASTEXITCODE
}

. (Join-Path (Join-Path $rootDir "bootstrap") "app.ps1")

switch ($cmdLower) {
    "route:list" {
        Write-Host ""
        Write-Host "Daftar Route Aplikasi (Lokal Only 127.0.0.1)" -ForegroundColor Cyan
        $rows = foreach ($r in $SyncState.Routes) {
            $mw = if ($r.Middleware -and $r.Middleware.Count -gt 0) { ($r.Middleware -join ", ") } else { "local, headers" }
            [pscustomobject]@{
                Method = $r.Method
                Match = $r.MatchType
                Path = $r.Path
                Middleware = $mw
                Handler = $r.Handler
            }
        }
        $rows | Format-Table -AutoSize
    }
    "key:generate" {
        $newKey = Get-RandomHexBytes -ByteCount 32
        $envPath = Join-Path $rootDir ".env"
        $linesArr = [System.IO.File]::ReadAllLines($envPath, [System.Text.Encoding]::UTF8)
        $outLines = New-Object System.Collections.Generic.List[string]
        $replaced = $false
        foreach ($ln in $linesArr) {
            if ($ln -match '^\s*APP_KEY\s*=') {
                [void]$outLines.Add("APP_KEY=$newKey")
                $replaced = $true
            } else {
                [void]$outLines.Add($ln)
            }
        }
        if (-not $replaced) { [void]$outLines.Add("APP_KEY=$newKey") }
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($envPath, ($outLines -join "`r`n") + "`r`n", $utf8NoBom)
        $SyncState.Config.App.Key = $newKey
        $null = Update-DatabaseIntegrityManifest
        Write-Host "APP_KEY berhasil dirotasi (64-hex CSPRNG) dan manifest integritas diperbarui." -ForegroundColor Green
    }
    "auth:set-code" {
        $plainCode = $Code
        if ([string]::IsNullOrWhiteSpace($plainCode)) {
            $sec1 = Read-Host "Masukkan kode akses baru (min 4 karakter)" -AsSecureString
            $sec2 = Read-Host "Ulangi kode akses baru" -AsSecureString
            $bstr1 = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec1)
            $bstr2 = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec2)
            try {
                $p1 = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr1)
                $p2 = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr2)
            } finally {
                [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr1)
                [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr2)
            }
            if ($p1 -cne $p2) {
                Write-Error "Konfirmasi kode akses tidak cocok."
                exit 1
            }
            $plainCode = $p1
        }
        $null = Set-AccessCode -NewCode $plainCode
        Write-AuditLog -Event "CREDENTIAL_CHANGED" -Ip "127.0.0.1" -Path "artisan:auth:set-code" -Method "CLI" -Status 200 -Detail @{
            algorithm = "pbkdf2_sha256"
            iterations = $SyncState.Config.Security.Pbkdf2Iterations
        }
        Write-Host "Kode akses berhasil diperbarui menggunakan PBKDF2-HMAC-SHA256 ($($SyncState.Config.Security.Pbkdf2Iterations) iterasi)." -ForegroundColor Green
    }
    "backup:create" {
        $meta = New-DatabaseBackup -Reason "cli" -ActorIp "127.0.0.1"
        Write-Host "Backup berhasil dibuat:" -ForegroundColor Green
        Write-Host "  File   : $($meta.fileName)"
        Write-Host "  Ukuran : $($meta.bytes) byte"
        Write-Host "  SHA256 : $($meta.sha256)"
    }
    "db:verify" {
        $res = Test-DatabaseIntegrity
        if ($res.valid) {
            Write-Host "[OK] $($res.message)" -ForegroundColor Green
            Write-Host "     SHA-256 : $($res.sha256)"
        } else {
            Write-Host "[FAIL] $($res.message)" -ForegroundColor Red
            exit 1
        }
    }
    "audit:verify" {
        $res = Test-AuditLogIntegrity
        if ($res.valid) {
            Write-Host "[VALID] $($res.message)" -ForegroundColor Green
        } else {
            Write-Host "[TAMPERED / INVALID] $($res.message)" -ForegroundColor Red
            exit 1
        }
    }
    "audit:tail" {
        $auditPath = $SyncState.Config.Security.AuditLogPath
        if (-not (Test-Path -LiteralPath $auditPath -PathType Leaf)) {
            Write-Host "Belum ada catatan audit di $auditPath."
            exit 0
        }
        $tailLines = @(Get-Content -LiteralPath $auditPath -Tail $Lines -Encoding UTF8)
        foreach ($ln in $tailLines) {
            if ([string]::IsNullOrWhiteSpace($ln)) { continue }
            try {
                $obj = ConvertFrom-FastJson -JsonText $ln
                $seq = Get-ObjProp $obj "seq"
                $ts = Get-ObjProp $obj "ts"
                $evt = Get-ObjProp $obj "event"
                $ip = Get-ObjProp $obj "ip"
                $st = Get-ObjProp $obj "status"
                $pth = Get-ObjProp $obj "path"
                Write-Host ("#{0,-4} {1} [{2}] {3} {4} ({5})" -f $seq, $ts, $evt, $ip, $pth, $st)
            } catch {
                Write-Host $ln
            }
        }
    }
    default {
        Write-Host "Perintah tidak dikenali: $Command" -ForegroundColor Red
        Show-ArtisanHelp
        exit 1
    }
}
