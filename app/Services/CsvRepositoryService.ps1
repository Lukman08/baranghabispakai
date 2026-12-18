function Append-CsvCell {
    param(
        [System.Text.StringBuilder]$Sb,
        [string]$Value,
        [bool]$TrailingComma = $true
    )
    $text = if ($null -eq $Value) { "" } else { [string]$Value }
    [void]$Sb.Append('"')
    if ($text.IndexOf('"') -ge 0) {
        [void]$Sb.Append($text.Replace('"', '""'))
    } else {
        [void]$Sb.Append($text)
    }
    [void]$Sb.Append('"')
    if ($TrailingComma) { [void]$Sb.Append(',') }
}

function Convert-ConsumablesToCsvBytes {
    param(
        [object[]]$Records,
        [switch]$SanitizeForExport
    )
    $normalized = @(Normalize-ConsumableRecordList -Records $Records)
    $sb = New-Object System.Text.StringBuilder(4096)
    [void]$sb.Append([char]0xFEFF)
    $hdrs = $SyncState.Config.Database.Headers
    for ($hIdx = 0; $hIdx -lt $hdrs.Length; $hIdx++) {
        Append-CsvCell -Sb $sb -Value $hdrs[$hIdx] -TrailingComma ($hIdx -lt ($hdrs.Length - 1))
    }
    [void]$sb.Append("`r`n")

    foreach ($r in $normalized) {
        $vRec = [string]$r["receivedDate"]
        $vItem = [string]$r["itemName"]
        $vQty = [string]$r["quantity"]
        $vRoom = [string]$r["roomUnit"]
        $vInst = [string]$r["installDate"]
        $vNotes = [string]$r["notes"]
        if ($SanitizeForExport) {
            $vRec = Protect-CsvFormulaCell -Value $vRec
            $vItem = Protect-CsvFormulaCell -Value $vItem
            $vQty = Protect-CsvFormulaCell -Value $vQty
            $vRoom = Protect-CsvFormulaCell -Value $vRoom
            $vInst = Protect-CsvFormulaCell -Value $vInst
            $vNotes = Protect-CsvFormulaCell -Value $vNotes
        }

        Append-CsvCell -Sb $sb -Value ([string]$r["no"])
        Append-CsvCell -Sb $sb -Value ([string]$r["sheetName"])
        Append-CsvCell -Sb $sb -Value ([string]$r["year"])
        Append-CsvCell -Sb $sb -Value ([string]$r["monthName"])
        Append-CsvCell -Sb $sb -Value $vRec
        Append-CsvCell -Sb $sb -Value $vItem
        Append-CsvCell -Sb $sb -Value $vQty
        Append-CsvCell -Sb $sb -Value $vRoom
        Append-CsvCell -Sb $sb -Value $vInst
        Append-CsvCell -Sb $sb -Value $vNotes
        Append-CsvCell -Sb $sb -Value ([string]$r["id"]) -TrailingComma $false
        [void]$sb.Append("`r`n")
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    return ,($utf8NoBom.GetBytes($sb.ToString()))
}

function Write-ConsumablesDatabaseRecords {
    param([object[]]$Records)
    $dbPath = $SyncState.Config.Database.CsvPath
    $bytes = Convert-ConsumablesToCsvBytes -Records $Records
    $databaseFolder = Split-Path -Parent $dbPath
    if (-not (Test-Path -LiteralPath $databaseFolder -PathType Container)) {
        [void](New-Item -ItemType Directory -Path $databaseFolder -Force)
    }

    $retries = [int]$SyncState.Config.Database.LockRetryCount
    $delayMs = [int]$SyncState.Config.Database.LockRetryDelayMs
    $temporaryPath = Join-Path $databaseFolder (".pengendalian-" + [guid]::NewGuid().ToString("N") + ".tmp")
    $backupPath = $temporaryPath + ".bak"
    try {
        [System.IO.File]::WriteAllBytes($temporaryPath, $bytes)
        $written = $false
        $lastEx = $null
        for ($attempt = 0; $attempt -lt $retries; $attempt++) {
            try {
                if (Test-Path -LiteralPath $dbPath -PathType Leaf) {
                    [System.IO.File]::Replace($temporaryPath, $dbPath, $backupPath)
                } else {
                    [System.IO.File]::Move($temporaryPath, $dbPath)
                }
                $written = $true
                break
            } catch [System.IO.IOException] {
                $lastEx = $_.Exception
                Start-Sleep -Milliseconds $delayMs
            }
        }
        if (-not $written) {
            throw "File database pengendalianbaranghabispakai.csv sedang dibuka atau dikunci aplikasi lain (mis. Excel). Tutup file tersebut lalu coba lagi. ($($lastEx.Message))"
        }
        try { $null = Update-DatabaseIntegrityManifest -RecordCount ($Records.Length) } catch {}
    } finally {
        if (Test-Path -LiteralPath $backupPath) { Remove-Item -LiteralPath $backupPath -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $temporaryPath) { Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction SilentlyContinue }
    }
}

function Read-ConsumablesCsvFile {
    param(
        [string]$FilePath,
        [string]$FileNameHint = "",
        [int]$DefaultYear = 0,
        [int]$DefaultMonth = 0,
        [switch]$IncludeImportMeta
    )
    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        return @()
    }

    $sampleLines = New-Object System.Collections.Generic.List[string]
    $fsProbe = $null
    $srProbe = $null
    try {
        $fsProbe = New-Object System.IO.FileStream($FilePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $srProbe = New-Object System.IO.StreamReader($fsProbe, [System.Text.Encoding]::UTF8, $true)
        while (-not $srProbe.EndOfStream -and $sampleLines.Count -lt 15) {
            $line = $srProbe.ReadLine()
            if (-not [string]::IsNullOrWhiteSpace($line)) {
                [void]$sampleLines.Add($line.TrimStart([char]0xFEFF))
            }
        }
    } finally {
        if ($null -ne $srProbe) { $srProbe.Dispose() }
        elseif ($null -ne $fsProbe) { $fsProbe.Dispose() }
    }

    if ($sampleLines.Count -eq 0) { return @() }

    $commaScore = 0
    $semiScore = 0
    foreach ($sl in $sampleLines) {
        $commaScore += ($sl.Split(",").Length - 1)
        $semiScore += ($sl.Split(";").Length - 1)
    }
    $delimiter = if ($semiScore -gt $commaScore) { ";" } else { "," }

    $grid = New-Object System.Collections.Generic.List[object]
    $fs = $null
    $sr = $null
    $parser = $null
    try {
        $fs = New-Object System.IO.FileStream($FilePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)
        $parser = New-Object Microsoft.VisualBasic.FileIO.TextFieldParser($sr)
        $parser.TextFieldType = [Microsoft.VisualBasic.FileIO.FieldType]::Delimited
        $parser.SetDelimiters($delimiter)
        $parser.HasFieldsEnclosedInQuotes = $true
        $parser.TrimWhiteSpace = $false
        while (-not $parser.EndOfData) {
            $fields = $parser.ReadFields()
            if ($null -eq $fields) { continue }
            [void]$grid.Add($fields)
        }
    } finally {
        if ($null -ne $parser) { $parser.Dispose() }
        elseif ($null -ne $sr) { $sr.Dispose() }
        elseif ($null -ne $fs) { $fs.Dispose() }
    }

    $hint = if (-not [string]::IsNullOrWhiteSpace($FileNameHint)) { [System.IO.Path]::GetFileNameWithoutExtension($FileNameHint) } else { "" }
    return @(Convert-ConsumablesGridToEntries -Rows $grid.ToArray() -SheetNameHint $hint -DefaultYear $DefaultYear -DefaultMonth $DefaultMonth -IncludeImportMeta:$IncludeImportMeta)
}

function Get-ConsumablesDatabaseRecords {
    $dbPath = $SyncState.Config.Database.CsvPath
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) {
        return @()
    }
    $raw = @(Read-ConsumablesCsvFile -FilePath $dbPath)
    return @(Normalize-ConsumableRecordList -Records $raw)
}

function New-ConsumablesCacheEntry {
    param(
        [object[]]$Items,
        [int64]$Stamp
    )
    $normalized = @(Normalize-ConsumableRecordList -Records $Items)
    $json = ConvertTo-FastJson -Value @{ items = [object[]]$normalized }
    $raw = [System.Text.Encoding]::UTF8.GetBytes($json)
    $gzip = if ($raw.Length -ge 256) { Compress-GzipBytes -Data $raw } else { $null }
    $etag = '"' + "bhp-$Stamp-$($raw.Length)" + '"'
    return [pscustomobject]@{
        Stamp = $Stamp
        Items = $normalized
        RawBytes = $raw
        GzipBytes = $gzip
        ETag = $etag
    }
}

function Get-ConsumablesCacheEntryUnlocked {
    $dbPath = $SyncState.Config.Database.CsvPath
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) {
        Write-ConsumablesDatabaseRecords -Records @()
    }
    $stamp = [System.IO.File]::GetLastWriteTimeUtc($dbPath).Ticks
    $cached = $SyncState.ConsumablesCache
    if ($null -ne $cached -and $cached.Stamp -eq $stamp) {
        return $cached
    }
    $items = @(Get-ConsumablesDatabaseRecords)
    $entry = New-ConsumablesCacheEntry -Items $items -Stamp $stamp
    $SyncState.ConsumablesCache = $entry
    return $entry
}

function Get-ConsumablesCacheEntry {
    [System.Threading.Monitor]::Enter($SyncState.ConsumablesDbLock)
    try {
        return Get-ConsumablesCacheEntryUnlocked
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.ConsumablesDbLock)
    }
}

function Get-CachedConsumablesRecordsUnlocked {
    $entry = Get-ConsumablesCacheEntryUnlocked
    return @($entry.Items)
}

function Save-ConsumablesRecordsAndRefreshCacheUnlocked {
    param([object[]]$Records)
    $normalized = @(Normalize-ConsumableRecordList -Records $Records)
    Write-ConsumablesDatabaseRecords -Records $normalized
    $stamp = [System.IO.File]::GetLastWriteTimeUtc($SyncState.Config.Database.CsvPath).Ticks
    $entry = New-ConsumablesCacheEntry -Items $normalized -Stamp $stamp
    $SyncState.ConsumablesCache = $entry
    return $entry
}

function Get-ConsumablesExportCsvBytes {
    [System.Threading.Monitor]::Enter($SyncState.ConsumablesDbLock)
    try {
        $records = @(Get-CachedConsumablesRecordsUnlocked)
        return ,(Convert-ConsumablesToCsvBytes -Records $records -SanitizeForExport)
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.ConsumablesDbLock)
    }
}

function Initialize-ConsumablesDatabase {
    $dbPath = $SyncState.Config.Database.CsvPath
    $databaseFolder = Split-Path -Parent $dbPath
    if (-not (Test-Path -LiteralPath $databaseFolder -PathType Container)) {
        [void](New-Item -ItemType Directory -Path $databaseFolder -Force)
    }
    if (-not (Test-Path -LiteralPath $dbPath -PathType Leaf)) {
        Write-ConsumablesDatabaseRecords -Records @()
        return
    }
    try {
        $hasContent = $false
        $fsInit = New-Object System.IO.FileStream($dbPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $srInit = New-Object System.IO.StreamReader($fsInit, [System.Text.Encoding]::UTF8, $true)
        try {
            while (-not $srInit.EndOfStream) {
                $line = $srInit.ReadLine()
                if (-not [string]::IsNullOrWhiteSpace($line.TrimStart([char]0xFEFF))) {
                    $hasContent = $true
                    break
                }
            }
        } finally {
            $srInit.Dispose()
        }
        if (-not $hasContent) {
            Write-ConsumablesDatabaseRecords -Records @()
        } else {
            $manifestPath = $SyncState.Config.Database.IntegrityManifestPath
            if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
                $null = Update-DatabaseIntegrityManifest
            }
        }
    } catch {
        Write-ErrorLog -Context "DbInit" -Message $_.Exception.Message
    }
}
