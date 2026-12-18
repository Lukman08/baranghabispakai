function Update-DatabaseIntegrityManifest {
    param([int]$RecordCount = -1)
    $dbPath = $SyncState.Config.Database.CsvPath
    $manifestPath = $SyncState.Config.Database.IntegrityManifestPath
    $dir = Split-Path -Parent $manifestPath
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        [void](New-Item -ItemType Directory -Path $dir -Force)
    }
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) { return $null }

    $sha256 = Get-FileSha256Hex -FilePath $dbPath
    $fi = Get-Item -LiteralPath $dbPath
    if ($RecordCount -lt 0) {
        try {
            $recs = @(Read-ConsumablesCsvFile -FilePath $dbPath)
            $RecordCount = $recs.Length
        } catch {
            $RecordCount = 0
        }
    }

    $manifest = [ordered]@{
        file = $SyncState.Config.Database.FileName
        sha256 = $sha256
        bytes = [int64]$fi.Length
        records = $RecordCount
        updatedAt = [DateTime]::UtcNow.ToString("o")
        hmac = (Get-HmacSha256Hex -KeyHex $SyncState.Config.App.Key -Message "$sha256|$($fi.Length)|$RecordCount")
    }
    $json = ConvertTo-FastJson -Value $manifest
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($manifestPath, $json, $utf8NoBom)
    return $manifest
}

function Test-DatabaseIntegrity {
    $dbPath = $SyncState.Config.Database.CsvPath
    $manifestPath = $SyncState.Config.Database.IntegrityManifestPath
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) {
        return @{
            valid = $false
            message = "File database CSV tidak ditemukan: $dbPath"
        }
    }

    $actualSha = Get-FileSha256Hex -FilePath $dbPath
    $fi = Get-Item -LiteralPath $dbPath
    $recs = @(Read-ConsumablesCsvFile -FilePath $dbPath)
    $recCount = $recs.Length

    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        $created = Update-DatabaseIntegrityManifest -RecordCount $recCount
        return @{
            valid = $true
            initialized = $true
            sha256 = $actualSha
            bytes = [int64]$fi.Length
            records = $recCount
            message = "Manifest integritas baru dibuat ($recCount catatan)."
        }
    }

    try {
        $raw = [System.IO.File]::ReadAllText($manifestPath, [System.Text.Encoding]::UTF8)
        $m = ConvertFrom-FastJson -JsonText $raw
        $expectedSha = [string](Get-ObjProp $m "sha256")
        $expectedBytes = [int64](Get-ObjProp $m "bytes")
        $expectedRecords = [int](Get-ObjProp $m "records")
        $expectedHmac = [string](Get-ObjProp $m "hmac")
        $recomputedHmac = Get-HmacSha256Hex -KeyHex $SyncState.Config.App.Key -Message "$expectedSha|$expectedBytes|$expectedRecords"

        if (-not (Test-ConstantTimeEquals -A $expectedHmac -B $recomputedHmac)) {
            return @{
                valid = $false
                sha256 = $actualSha
                records = $recCount
                message = "PERINGATAN: Signature HMAC manifest integritas tidak valid (kemungkinan manifest dimodifikasi)."
            }
        }
        if (-not (Test-ConstantTimeEquals -A $actualSha -B $expectedSha)) {
            return @{
                valid = $false
                sha256 = $actualSha
                expectedSha256 = $expectedSha
                records = $recCount
                expectedRecords = $expectedRecords
                message = "PERINGATAN: File CSV berubah di luar aplikasi atau manifest belum disinkronkan (catatan saat ini: $recCount, manifest: $expectedRecords)."
            }
        }
        return @{
            valid = $true
            sha256 = $actualSha
            bytes = [int64]$fi.Length
            records = $recCount
            message = "Integritas database CSV terverifikasi ($recCount catatan, SHA-256 cocok)."
        }
    } catch {
        return @{
            valid = $false
            message = "Gagal membaca manifest integritas: $($_.Exception.Message)"
        }
    }
}

function New-DatabaseBackup {
    param(
        [string]$Reason = "manual",
        [string]$ActorIp = "127.0.0.1"
    )
    $dbPath = $SyncState.Config.Database.CsvPath
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) {
        throw "File database CSV tidak ditemukan untuk dibackup."
    }
    $backupDir = $SyncState.Config.Database.BackupDirectory
    if (-not (Test-Path -LiteralPath $backupDir -PathType Container)) {
        [void](New-Item -ItemType Directory -Path $backupDir -Force)
    }

    $safeReason = ([regex]::Replace($Reason.ToLowerInvariant(), "[^a-z0-9\-_]", ""))
    if ([string]::IsNullOrWhiteSpace($safeReason)) { $safeReason = "manual" }
    $stamp = (Get-Date).ToString("yyyyMMdd-HHmmss-fff")
    $backupName = "bhp-$stamp-$safeReason.csv"
    $backupPath = Join-Path $backupDir $backupName

    [System.IO.File]::Copy($dbPath, $backupPath, $true)
    $fi = Get-Item -LiteralPath $backupPath
    $sha = Get-FileSha256Hex -FilePath $backupPath

    # Rolling retention
    $maxFiles = [int]$SyncState.Config.Database.MaxBackupFiles
    $existing = @(Get-ChildItem -LiteralPath $backupDir -Filter "bhp-*.csv" -File | Sort-Object LastWriteTimeUtc -Descending)
    if ($existing.Count -gt $maxFiles) {
        for ($i = $maxFiles; $i -lt $existing.Count; $i++) {
            try { Remove-Item -LiteralPath $existing[$i].FullName -Force -ErrorAction SilentlyContinue } catch {}
        }
    }

    Write-AuditLog -Event "BACKUP_CREATED" -Ip $ActorIp -Path "/api/consumables/backups" -Method "POST" -Status 200 -Detail @{
        file = $backupName
        reason = $safeReason
        bytes = [int64]$fi.Length
        sha256 = $sha
    }

    return @{
        fileName = $backupName
        bytes = [int64]$fi.Length
        sha256 = $sha
        createdAt = $fi.LastWriteTimeUtc.ToString("o")
    }
}

function Get-DatabaseBackups {
    $backupDir = $SyncState.Config.Database.BackupDirectory
    if (-not (Test-Path -LiteralPath $backupDir -PathType Container)) {
        return @()
    }
    $files = @(Get-ChildItem -LiteralPath $backupDir -Filter "bhp-*.csv" -File | Sort-Object LastWriteTimeUtc -Descending)
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($f in $files) {
        [void]$list.Add(@{
            fileName = $f.Name
            bytes = [int64]$f.Length
            createdAt = $f.LastWriteTimeUtc.ToString("o")
        })
    }
    return $list.ToArray()
}
