param(
    [switch]$NoBrowser,
    [int]$Port = 0
)

$ErrorActionPreference = "Stop"

$rootDir = Split-Path -Parent $PSScriptRoot
$startupLogPath = Join-Path (Join-Path (Join-Path $rootDir "storage") "logs") "startup-error.log"

function Write-StartupLog {
    param([string]$Message)
    try {
        $dir = Split-Path -Parent $startupLogPath
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
            [void](New-Item -ItemType Directory -Path $dir -Force)
        }
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($startupLogPath, $Message, $utf8NoBom)
    } catch {}
}

try {
    if (Test-Path -LiteralPath $startupLogPath -PathType Leaf) {
        Remove-Item -LiteralPath $startupLogPath -Force -ErrorAction SilentlyContinue
    }
} catch {}

try {
    . (Join-Path $PSScriptRoot "app.ps1")
} catch {
    $msg = "Gagal inisialisasi aplikasi Barang Habis Pakai: $($_.Exception.Message)"
    Write-StartupLog -Message $msg
    Write-Error $msg
    exit 1
}

$activePortFile = $SyncState.Config.Security.ActivePortPath

# Pre-warm caches
try {
    $null = Get-ConsumablesCacheEntry
    $null = Get-ViewTemplateEntry -ViewRelativePath "auth/login.html"
    $null = Get-ViewTemplateEntry -ViewRelativePath "consumables/index.html"
} catch {}

$candidatePorts = if ($Port -gt 0) {
    @($Port)
} else {
    @($SyncState.Config.App.CandidatePorts)
}

$listener = $null
$boundPort = 0
$lastBindError = ""

foreach ($tryPort in $candidatePorts) {
    $candListener = $null
    try {
        # Khusus Loopback 127.0.0.1 untuk keamanan ekstra (lokal komputer server saja)
        $candListener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, [int]$tryPort)
        $candListener.Start()
        $listener = $candListener
        $boundPort = [int]$tryPort
        break
    } catch {
        $lastBindError = $_.Exception.Message
        if ($null -ne $candListener) { try { $candListener.Stop() } catch {} }
    }
}

if ($null -eq $listener) {
    $msg = "Tidak dapat menjalankan server lokal 127.0.0.1 pada port $($candidatePorts -join ', '). Detail: $lastBindError"
    Write-StartupLog -Message $msg
    Write-Error $msg
    exit 1
}

$SyncState.Port = $boundPort
try {
    $utf8NoBomActive = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($activePortFile, [string]$boundPort, $utf8NoBomActive)
} catch {}

$iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
foreach ($fnName in $script:ExportedAppFunctions) {
    $fnItem = Get-Item "function:$fnName" -ErrorAction SilentlyContinue
    if ($null -ne $fnItem) {
        $fnBody = $fnItem.ScriptBlock.ToString()
        [void]$iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry($fnName, $fnBody)))
    }
}
[void]$iss.Variables.Add((New-Object System.Management.Automation.Runspaces.SessionStateVariableEntry("SyncState", $SyncState, $null)))

$pool = [runspacefactory]::CreateRunspacePool(1, 8, $iss, $Host)
$pool.Open()

$localUrl = "http://localhost:$boundPort/"
Write-Host "Aplikasi Pengendalian Barang Habis Pakai berjalan secara LOKAL di $localUrl (127.0.0.1:$boundPort)"
Write-Host "Database CSV : $($SyncState.Config.Database.CsvPath)"
Write-Host "Mode Jaringan: Loopback-Only (127.0.0.1) + Extra Security Middleware"
Write-Host "Tekan Ctrl+C untuk berhenti."

Write-AuditLog -Event "SERVER_STARTED" -Ip "127.0.0.1" -Path "/" -Method "SYSTEM" -Status 200 -Detail @{
    port = $boundPort
    host = "127.0.0.1"
    version = $SyncState.Config.App.Version
}

if (-not $NoBrowser) {
    try { Start-Process -FilePath $localUrl } catch {}
}

$activeJobs = New-Object System.Collections.Generic.List[object]

try {
    $acceptTask = $listener.AcceptTcpClientAsync()
    while ($true) {
        if ($acceptTask.Wait(200)) {
            $client = $acceptTask.GetAwaiter().GetResult()
            $acceptTask = $listener.AcceptTcpClientAsync()

            $ps = [powershell]::Create()
            $ps.RunspacePool = $pool
            [void]$ps.AddScript({ param($c) Invoke-HttpKernel -Client $c }).AddArgument($client)
            $handle = $ps.BeginInvoke()
            [void]$activeJobs.Add([pscustomobject]@{ PowerShell = $ps; Handle = $handle })
        }

        for ($i = $activeJobs.Count - 1; $i -ge 0; $i--) {
            $job = $activeJobs[$i]
            if ($job.Handle.IsCompleted) {
                try { $null = $job.PowerShell.EndInvoke($job.Handle) } catch {}
                $job.PowerShell.Dispose()
                $activeJobs.RemoveAt($i)
            }
        }
    }
} finally {
    try {
        Write-AuditLog -Event "SERVER_STOPPED" -Ip "127.0.0.1" -Path "/" -Method "SYSTEM" -Status 200 -Detail @{ port = $boundPort }
    } catch {}
    try {
        if (Test-Path -LiteralPath $activePortFile -PathType Leaf) {
            Remove-Item -LiteralPath $activePortFile -Force -ErrorAction SilentlyContinue
        }
    } catch {}
    try { $listener.Stop() } catch {}
    foreach ($job in $activeJobs) {
        try { $job.PowerShell.Stop() } catch {}
        try { $job.PowerShell.Dispose() } catch {}
    }
    try { $pool.Close(); $pool.Dispose() } catch {}
}
