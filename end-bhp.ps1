$ErrorActionPreference = "Stop"

$rootDir = $PSScriptRoot
$port = 8765
$activePortFile = Join-Path (Join-Path (Join-Path $rootDir "storage") "framework") "active-port.txt"
if (Test-Path -LiteralPath $activePortFile -PathType Leaf) {
    try {
        $pRaw = ([System.IO.File]::ReadAllText($activePortFile)).Trim()
        $pNum = 0
        if ([int]::TryParse($pRaw, [ref]$pNum) -and $pNum -gt 0) { $port = $pNum }
    } catch {}
}

$stopped = New-Object System.Collections.Generic.List[string]
$targetPids = New-Object "System.Collections.Generic.HashSet[int]"

try {
    $processes = Get-CimInstance -ClassName Win32_Process -ErrorAction Stop | Where-Object {
        ($_.Name -eq "powershell.exe" -or $_.Name -eq "pwsh.exe") -and
        ($_.CommandLine -like "*bootstrap*server.ps1*" -or $_.CommandLine -like "*artisan.ps1*serve*")
    }
    foreach ($p in $processes) {
        [void]$targetPids.Add([int]$p.ProcessId)
    }
} catch {
    try {
        $processes = Get-WmiObject -Class Win32_Process -ErrorAction Stop | Where-Object {
            ($_.Name -eq "powershell.exe" -or $_.Name -eq "pwsh.exe") -and
            ($_.CommandLine -like "*bootstrap*server.ps1*" -or $_.CommandLine -like "*artisan.ps1*serve*")
        }
        foreach ($p in $processes) {
            [void]$targetPids.Add([int]$p.ProcessId)
        }
    } catch {
        try {
            $netstatLines = & netstat.exe -ano -p tcp 2>$null
            foreach ($line in $netstatLines) {
                if ($line -match "^\s*TCP\s+127\.0\.0\.1:$port\s+\S+\s+LISTENING\s+(\d+)\s*$") {
                    $pidVal = [int]$Matches[1]
                    $proc = Get-Process -Id $pidVal -ErrorAction SilentlyContinue
                    if ($null -ne $proc -and ($proc.ProcessName -eq "powershell" -or $proc.ProcessName -eq "pwsh")) {
                        [void]$targetPids.Add($pidVal)
                    }
                }
            }
        } catch {}
    }
}

foreach ($pidItem in $targetPids) {
    if ($pidItem -eq $PID) { continue }
    try {
        Stop-Process -Id $pidItem -Force -ErrorAction Stop
        $stopped.Add([string]$pidItem)
    } catch {
        Write-Warning ("Gagal menghentikan proses $($pidItem): $($_.Exception.Message)")
    }
}

$startupLogPath = Join-Path (Join-Path (Join-Path $rootDir "storage") "logs") "startup-error.log"
if (Test-Path -LiteralPath $startupLogPath -PathType Leaf) {
    Remove-Item -LiteralPath $startupLogPath -Force -ErrorAction SilentlyContinue
}
if (Test-Path -LiteralPath $activePortFile -PathType Leaf) {
    Remove-Item -LiteralPath $activePortFile -Force -ErrorAction SilentlyContinue
}

if ($stopped.Count -gt 0) {
    Write-Host ("Server Pengendalian Barang Habis Pakai telah dihentikan (PID: " + ($stopped -join ", ") + ").")
} else {
    Write-Host "Server Pengendalian Barang Habis Pakai tidak sedang berjalan."
}
