function Initialize-AuditLoggerState {
    $auditPath = $SyncState.Config.Security.AuditLogPath
    $dir = Split-Path -Parent $auditPath
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        [void](New-Item -ItemType Directory -Path $dir -Force)
    }

    $lastSeq = 0
    $lastHash = ("0" * 64)
    if (Test-Path -LiteralPath $auditPath -PathType Leaf) {
        $lines = [System.IO.File]::ReadAllLines($auditPath, [System.Text.Encoding]::UTF8)
        for ($i = $lines.Length - 1; $i -ge 0; $i--) {
            $ln = $lines[$i]
            if ([string]::IsNullOrWhiteSpace($ln)) { continue }
            try {
                $obj = ConvertFrom-FastJson -JsonText $ln
                $seqVal = 0
                if ([int]::TryParse([string](Get-ObjProp $obj "seq"), [ref]$seqVal)) {
                    $lastSeq = $seqVal
                }
                $hVal = [string](Get-ObjProp $obj "hash")
                if (-not [string]::IsNullOrWhiteSpace($hVal)) {
                    $lastHash = $hVal
                }
                break
            } catch {}
        }
    }
    $SyncState.AuditState.Seq = $lastSeq
    $SyncState.AuditState.LastHash = $lastHash
}

function Write-AuditLog {
    param(
        [string]$Event,
        [string]$Ip = "127.0.0.1",
        [string]$Path = "",
        [string]$Method = "",
        [int]$Status = 200,
        $Detail = @{}
    )

    $auditPath = $SyncState.Config.Security.AuditLogPath
    $dir = Split-Path -Parent $auditPath
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    [System.Threading.Monitor]::Enter($SyncState.AuditLock)
    try {
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
            [void](New-Item -ItemType Directory -Path $dir -Force)
        }
        if ($SyncState.AuditState.Seq -eq 0 -and (Test-Path -LiteralPath $auditPath -PathType Leaf)) {
            Initialize-AuditLoggerState
        }

        $seq = [int]$SyncState.AuditState.Seq + 1
        $ts = [DateTime]::UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffZ")
        $prevHash = [string]$SyncState.AuditState.LastHash
        if ([string]::IsNullOrWhiteSpace($prevHash)) { $prevHash = ("0" * 64) }

        $detailObj = if ($null -eq $Detail) { @{} } else { $Detail }
        $detailJson = ConvertTo-FastJson -Value $detailObj
        $chainInput = "$seq|$ts|$Event|$Ip|$Method|$Path|$Status|$prevHash|$detailJson"
        $entryHash = Get-HmacSha256Hex -KeyHex $SyncState.Config.App.Key -Message $chainInput

        $entry = [ordered]@{
            ts = $ts
            seq = $seq
            event = $Event
            ip = $Ip
            method = $Method
            path = $Path
            status = $Status
            detail = $detailObj
            prev_hash = $prevHash
            hash = $entryHash
        }
        $line = (ConvertTo-FastJson -Value $entry) + "`n"
        [System.IO.File]::AppendAllText($auditPath, $line, $utf8NoBom)

        $SyncState.AuditState.Seq = $seq
        $SyncState.AuditState.LastHash = $entryHash
    } catch {
        # Jangan biarkan kegagalan tulis log menghentikan transaksi utama
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.AuditLock)
    }
}

function Write-SecurityLog {
    param(
        [string]$Level = "WARN",
        [string]$Code,
        [string]$Ip = "127.0.0.1",
        [string]$Message
    )
    $secPath = $SyncState.Config.Security.SecurityLogPath
    $dir = Split-Path -Parent $secPath
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.Threading.Monitor]::Enter($SyncState.AuditLock)
    try {
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
            [void](New-Item -ItemType Directory -Path $dir -Force)
        }
        $ts = [DateTime]::UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffZ")
        $line = "[$ts] [$Level] [$Code] ip=$Ip msg=$Message`n"
        [System.IO.File]::AppendAllText($secPath, $line, $utf8NoBom)
    } catch {
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.AuditLock)
    }
}

function Write-ErrorLog {
    param(
        [string]$Context = "Kernel",
        [string]$Message
    )
    $errPath = $SyncState.Config.Security.ErrorLogPath
    $dir = Split-Path -Parent $errPath
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.Threading.Monitor]::Enter($SyncState.AuditLock)
    try {
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
            [void](New-Item -ItemType Directory -Path $dir -Force)
        }
        $ts = [DateTime]::UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffZ")
        $line = "[$ts] [$Context] $Message`n"
        [System.IO.File]::AppendAllText($errPath, $line, $utf8NoBom)
    } catch {
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.AuditLock)
    }
}

function Test-AuditLogIntegrity {
    $auditPath = $SyncState.Config.Security.AuditLogPath
    if (-not (Test-Path -LiteralPath $auditPath -PathType Leaf)) {
        return @{
            valid = $true
            entries = 0
            message = "Belum ada file audit.log (bersih)."
        }
    }

    $lines = [System.IO.File]::ReadAllLines($auditPath, [System.Text.Encoding]::UTF8)
    $expectedPrev = ("0" * 64)
    $expectedSeq = 1
    $checked = 0

    foreach ($rawLine in $lines) {
        if ([string]::IsNullOrWhiteSpace($rawLine)) { continue }
        $obj = $null
        try {
            $obj = ConvertFrom-FastJson -JsonText $rawLine
        } catch {
            return @{
                valid = $false
                entries = $checked
                failedAt = $expectedSeq
                message = "Format JSON rusak pada baris ke-$expectedSeq."
            }
        }

        $seq = [int](Get-ObjProp $obj "seq")
        $ts = [string](Get-ObjProp $obj "ts")
        $evt = [string](Get-ObjProp $obj "event")
        $ip = [string](Get-ObjProp $obj "ip")
        $method = [string](Get-ObjProp $obj "method")
        $path = [string](Get-ObjProp $obj "path")
        $status = [int](Get-ObjProp $obj "status")
        $prevHash = [string](Get-ObjProp $obj "prev_hash")
        $hash = [string](Get-ObjProp $obj "hash")
        $detail = Get-ObjProp $obj "detail"
        if ($null -eq $detail) { $detail = @{} }

        if ($seq -ne $expectedSeq) {
            return @{
                valid = $false
                entries = $checked
                failedAt = $expectedSeq
                message = "Nomor urut audit tidak berurutan (ditemukan $seq, diharapkan $expectedSeq)."
            }
        }
        if (-not (Test-ConstantTimeEquals -A $prevHash -B $expectedPrev)) {
            return @{
                valid = $false
                entries = $checked
                failedAt = $seq
                message = "Rantai prev_hash terputus pada sequence #$seq."
            }
        }

        $detailJson = ConvertTo-FastJson -Value $detail
        $chainInput = "$seq|$ts|$evt|$ip|$method|$path|$status|$prevHash|$detailJson"
        $recomputed = Get-HmacSha256Hex -KeyHex $SyncState.Config.App.Key -Message $chainInput
        if (-not (Test-ConstantTimeEquals -A $hash -B $recomputed)) {
            return @{
                valid = $false
                entries = $checked
                failedAt = $seq
                message = "Signature HMAC tidak cocok (kemungkinan modifikasi ilegal) pada sequence #$seq."
            }
        }

        $expectedPrev = $hash
        $expectedSeq++
        $checked++
    }

    return @{
        valid = $true
        entries = $checked
        lastHash = $expectedPrev
        message = "Seluruh $checked entri audit log terverifikasi utuh."
    }
}
