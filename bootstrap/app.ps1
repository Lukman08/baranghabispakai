$ErrorActionPreference = "Stop"

try {
    Add-Type -AssemblyName System.Web.Extensions
    Add-Type -AssemblyName Microsoft.VisualBasic
    try { Add-Type -AssemblyName System.IO.Compression } catch {}
    try { Add-Type -AssemblyName System.IO.Compression.FileSystem } catch {}
} catch {
    throw "Gagal memuat komponen .NET Framework yang diperlukan: $($_.Exception.Message)"
}

$script:AppRoot = Split-Path -Parent $PSScriptRoot

# Pastikan direktori storage tersedia
foreach ($sub in @("backups", "framework", "logs")) {
    $dirPath = Join-Path (Join-Path $script:AppRoot "storage") $sub
    if (-not (Test-Path -LiteralPath $dirPath -PathType Container)) {
        [void](New-Item -ItemType Directory -Path $dirPath -Force)
    }
}

# Snapshot fungsi sebelum dot-source modul aplikasi
$script:PreLoadFunctions = New-Object "System.Collections.Generic.HashSet[string]" ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($fnItem in (Get-ChildItem Function:\)) {
    [void]$script:PreLoadFunctions.Add($fnItem.Name)
}

$script:ModuleFiles = @(
    "config\app.ps1",
    "config\database.ps1",
    "config\security.ps1",
    "app\Http\Request.ps1",
    "app\Http\Response.ps1",
    "app\Services\CryptoService.ps1",
    "app\Services\AuditLoggerService.ps1",
    "app\Services\SessionService.ps1",
    "app\Services\BackupService.ps1",
    "app\Services\CsvRepositoryService.ps1",
    "app\Services\ExcelImportService.ps1",
    "app\Services\ViewService.ps1",
    "app\Models\Consumable.ps1",
    "app\Http\Middleware\EnsureLocalServer.ps1",
    "app\Http\Middleware\EnforceSecurityHeaders.ps1",
    "app\Http\Middleware\RateLimiter.ps1",
    "app\Http\Middleware\VerifyCsrfToken.ps1",
    "app\Http\Middleware\Authenticate.ps1",
    "app\Http\Controllers\AuthController.ps1",
    "app\Http\Controllers\HealthController.ps1",
    "app\Http\Controllers\AssetController.ps1",
    "app\Http\Controllers\ConsumableController.ps1",
    "routes\web.ps1",
    "routes\api.ps1",
    "app\Http\Kernel.ps1"
)

foreach ($relPath in $script:ModuleFiles) {
    $fullModPath = Join-Path $script:AppRoot $relPath
    if (-not (Test-Path -LiteralPath $fullModPath -PathType Leaf)) {
        throw "Modul aplikasi tidak ditemukan: $fullModPath"
    }
    . $fullModPath
}

# Pastikan .env tersedia & memiliki APP_KEY 64-hex CSPRNG
$envPath = Join-Path $script:AppRoot ".env"
$envExamplePath = Join-Path $script:AppRoot ".env.example"
if (-not (Test-Path -LiteralPath $envPath -PathType Leaf)) {
    if (Test-Path -LiteralPath $envExamplePath -PathType Leaf) {
        [System.IO.File]::Copy($envExamplePath, $envPath, $false)
    } else {
        throw "File .env maupun .env.example tidak ditemukan."
    }
}

$envMap = Read-DotEnvFile -EnvPath $envPath
if (-not $envMap.ContainsKey("APP_KEY") -or [string]::IsNullOrWhiteSpace($envMap["APP_KEY"]) -or $envMap["APP_KEY"].Length -lt 32) {
    $generatedKey = Get-RandomHexBytes -ByteCount 32
    $envLines = [System.IO.File]::ReadAllLines($envPath, [System.Text.Encoding]::UTF8)
    $updatedLines = New-Object System.Collections.Generic.List[string]
    $keyReplaced = $false
    foreach ($ln in $envLines) {
        if ($ln -match '^\s*APP_KEY\s*=') {
            [void]$updatedLines.Add("APP_KEY=$generatedKey")
            $keyReplaced = $true
        } else {
            [void]$updatedLines.Add($ln)
        }
    }
    if (-not $keyReplaced) {
        [void]$updatedLines.Add("APP_KEY=$generatedKey")
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($envPath, ($updatedLines -join "`r`n") + "`r`n", $utf8NoBom)
    $envMap["APP_KEY"] = $generatedKey
}

$appConfig = Get-AppConfig -RootPath $script:AppRoot -EnvMap $envMap
$dbConfig = Get-DatabaseConfig -RootPath $script:AppRoot -EnvMap $envMap
$secConfig = Get-SecurityConfig -RootPath $script:AppRoot -EnvMap $envMap

$allRoutes = @()
$allRoutes += @(Get-WebRoutes)
$allRoutes += @(Get-ApiRoutes)

# Kumpulkan seluruh fungsi yang baru dimuat untuk diekspor ke RunspacePool
$script:ExportedAppFunctions = New-Object System.Collections.Generic.List[string]
foreach ($fnItem in (Get-ChildItem Function:\)) {
    if (-not $script:PreLoadFunctions.Contains($fnItem.Name)) {
        [void]$script:ExportedAppFunctions.Add($fnItem.Name)
    }
}

$global:SyncState = [hashtable]::Synchronized(@{
    Root = $script:AppRoot
    Port = [int]$appConfig.Port
    Config = @{
        App = $appConfig
        Database = $dbConfig
        Security = $secConfig
    }
    Routes = $allRoutes
    AuthLock = New-Object object
    ConsumablesDbLock = New-Object object
    AuditLock = New-Object object
    RateLock = New-Object object
    AuthSessions = [hashtable]::Synchronized(@{})
    AuthChallenges = [hashtable]::Synchronized(@{})
    AuthFailures = [hashtable]::Synchronized(@{})
    RateWindows = [hashtable]::Synchronized(@{})
    ViewCache = [hashtable]::Synchronized(@{})
    AssetCache = [hashtable]::Synchronized(@{})
    ConsumablesCache = $null
    AuditState = [hashtable]::Synchronized(@{
        Seq = 0
        LastHash = ("0" * 64)
    })
})

Initialize-AuditLoggerState
Initialize-ConsumablesDatabase
