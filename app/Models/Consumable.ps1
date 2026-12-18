function Get-ConsumableMonthName {
    param([int]$Month)
    $names = @("", "Januari", "Februari", "Maret", "April", "Mei", "Juni", "Juli", "Agustus", "September", "Oktober", "November", "Desember")
    if ($Month -ge 1 -and $Month -le 12) { return $names[$Month] }
    return "Januari"
}

function Get-ConsumableSheetName {
    param([int]$Month, [int]$Year)
    $prefixes = @("", "Jan", "Feb", "Mar", "Apr", "Mei", "Juni", "Juli", "Agust", "Sept", "Okt", "Nov", "Des")
    $m = if ($Month -ge 1 -and $Month -le 12) { $Month } else { 1 }
    $y = if ($Year -ge 2000 -and $Year -le 2099) { $Year } else { (Get-Date).Year }
    $yy = ($y % 100).ToString("00")
    return ($prefixes[$m] + $yy)
}

function Resolve-ConsumableMonthNumber {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return 0 }
    $clean = ([regex]::Replace($Text.Trim(), "[^a-zA-Z0-9]", "")).ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($clean)) { return 0 }
    $num = 0
    if ([int]::TryParse($clean, [ref]$num) -and $num -ge 1 -and $num -le 12) { return $num }
    $alpha = ([regex]::Replace($clean, "\d+", "")).Trim()
    if ([string]::IsNullOrWhiteSpace($alpha)) { return 0 }
    $map = @(
        @{ Keys = @("januari", "january", "jan"); Month = 1 },
        @{ Keys = @("februari", "february", "pebruari", "feb", "peb"); Month = 2 },
        @{ Keys = @("maret", "march", "mar", "mrt"); Month = 3 },
        @{ Keys = @("april", "apr"); Month = 4 },
        @{ Keys = @("mei", "may"); Month = 5 },
        @{ Keys = @("juni", "june", "jun"); Month = 6 },
        @{ Keys = @("juli", "july", "jul"); Month = 7 },
        @{ Keys = @("agustus", "august", "agust", "agst", "agt", "agu", "aug"); Month = 8 },
        @{ Keys = @("september", "sept", "sep"); Month = 9 },
        @{ Keys = @("oktober", "october", "okt", "oct"); Month = 10 },
        @{ Keys = @("november", "nopember", "nov", "nop"); Month = 11 },
        @{ Keys = @("desember", "december", "des", "dec"); Month = 12 }
    )
    foreach ($entry in $map) {
        foreach ($k in $entry.Keys) {
            if ($alpha -eq $k) { return [int]$entry.Month }
        }
    }
    foreach ($entry in $map) {
        foreach ($k in $entry.Keys) {
            if ($k.Length -ge 3 -and $alpha.StartsWith($k)) { return [int]$entry.Month }
        }
    }
    return 0
}

function Parse-ConsumablePeriodFromText {
    param([string]$Text)
    $month = 0
    $year = 0
    if ([string]::IsNullOrWhiteSpace($Text)) {
        return @{ Month = 0; Year = 0 }
    }
    $s = $Text.Trim()
    if ($s -match '(?<!\d)(20\d{2})[-/_.\s]+(0?[1-9]|1[0-2])(?!\d)') {
        return @{ Year = [int]$Matches[1]; Month = [int]$Matches[2] }
    }
    if ($s -match '(?<!\d)(0?[1-9]|1[0-2])[-/_.\s]+(20\d{2})(?!\d)') {
        return @{ Month = [int]$Matches[1]; Year = [int]$Matches[2] }
    }
    if ($s -match '(?<!\d)(20\d{2})(?!\d)') {
        $year = [int]$Matches[1]
    } elseif ($s -match '[A-Za-z]\s*[-_.\s]*(\d{2})(?!\d)') {
        $yy = [int]$Matches[1]
        if ($yy -ge 15 -and $yy -le 99) { $year = 2000 + $yy }
    }
    $tokens = [regex]::Matches($s, '[A-Za-z]+')
    foreach ($tok in $tokens) {
        $m = Resolve-ConsumableMonthNumber -Text $tok.Value
        if ($m -gt 0) {
            $month = $m
            break
        }
    }
    return @{ Month = $month; Year = $year }
}

function Normalize-ConsumableDateValue {
    param(
        [string]$RawValue,
        [bool]$IsExcelDateStyle = $false,
        [bool]$Date1904 = $false,
        [bool]$AllowNumericSerial = $false
    )
    $text = if ($null -eq $RawValue) { "" } else { ([string]$RawValue).Trim() }
    if ([string]::IsNullOrWhiteSpace($text) -or $text -eq "-" -or $text -eq ([string][char]0x2014)) { return "" }

    $numVal = 0.0
    if (($IsExcelDateStyle -or $AllowNumericSerial) -and [double]::TryParse($text, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$numVal)) {
        if ($numVal -ge 30000 -and $numVal -le 80000) {
            try {
                $dt = if ($Date1904) {
                    (New-Object DateTime(1904, 1, 1)).AddDays($numVal)
                } else {
                    [DateTime]::FromOADate($numVal)
                }
                if ($dt.Year -ge 2000 -and $dt.Year -le 2099) {
                    return $dt.ToString("yyyy-MM-dd")
                }
            } catch {}
        }
    }

    if ($text -match '^(\d{4})[-/\.](\d{1,2})[-/\.](\d{1,2})(?:[T\s].*)?$') {
        $y = [int]$Matches[1]; $m = [int]$Matches[2]; $d = [int]$Matches[3]
        if ($y -ge 2000 -and $y -le 2099 -and $m -ge 1 -and $m -le 12 -and $d -ge 1 -and $d -le 31) {
            try { return (New-Object DateTime($y, $m, $d)).ToString("yyyy-MM-dd") } catch {}
        }
    }

    if ($text -match '^(\d{1,2})[-/\.](\d{1,2})[-/\.](\d{2,4})$') {
        $p1 = [int]$Matches[1]; $p2 = [int]$Matches[2]; $y = [int]$Matches[3]
        if ($y -lt 100) { $y = 2000 + $y }
        if ($y -ge 2000 -and $y -le 2099) {
            $d = $p1; $m = $p2
            if ($m -gt 12 -and $d -le 12) { $tmp = $d; $d = $m; $m = $tmp }
            if ($m -ge 1 -and $m -le 12 -and $d -ge 1 -and $d -le 31) {
                try { return (New-Object DateTime($y, $m, $d)).ToString("yyyy-MM-dd") } catch {}
            }
        }
    }

    if ($text -match '^(\d{1,2})[\s\-/\.]+([A-Za-z]+)[\s\-/\.,]+(\d{2,4})$') {
        $d = [int]$Matches[1]
        $m = Resolve-ConsumableMonthNumber -Text $Matches[2]
        $y = [int]$Matches[3]
        if ($y -lt 100) { $y = 2000 + $y }
        if ($m -ge 1 -and $m -le 12 -and $y -ge 2000 -and $y -le 2099 -and $d -ge 1 -and $d -le 31) {
            try { return (New-Object DateTime($y, $m, $d)).ToString("yyyy-MM-dd") } catch {}
        }
    }

    return $text
}

function Get-ConsumableDateYearMonth {
    param([string]$NormalizedDate)
    if (-not [string]::IsNullOrWhiteSpace($NormalizedDate) -and $NormalizedDate -match '^(\d{4})-(\d{2})-(\d{2})$') {
        $y = [int]$Matches[1]; $m = [int]$Matches[2]
        if ($y -ge 2000 -and $y -le 2099 -and $m -ge 1 -and $m -le 12) {
            return @{ Year = $y; Month = $m }
        }
    }
    return $null
}

function Normalize-CompareText {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return "" }
    return ([regex]::Replace($Text.Trim(), "[\r\n;,\s]+", " ")).Trim().ToUpperInvariant()
}

function Get-ConsumableContentKey {
    param($Record)
    return @(
        [string]([int]$Record["year"]),
        [string]([int]$Record["month"]),
        (Normalize-CompareText ([string]$Record["receivedDate"])),
        (Normalize-CompareText ([string]$Record["itemName"])),
        (Normalize-CompareText ([string]$Record["quantity"])),
        (Normalize-CompareText ([string]$Record["roomUnit"])),
        (Normalize-CompareText ([string]$Record["installDate"])),
        (Normalize-CompareText ([string]$Record["notes"]))
    ) -join "|"
}

function Remove-ControlCharacters {
    param([string]$Text)
    if ($null -eq $Text) { return "" }
    return ([regex]::Replace([string]$Text, "[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]", "")).Trim()
}

function Protect-CsvFormulaCell {
    param([string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { return "" }
    $str = [string]$Value
    $firstChar = $str[0]
    if ($firstChar -eq '=' -or $firstChar -eq '+' -or $firstChar -eq '@' -or $firstChar -eq "`t" -or $firstChar -eq "`r") {
        return "'" + $str
    }
    if ($firstChar -eq '-' -and $str -notmatch '^-\d+(?:[.,]\d+)?$') {
        return "'" + $str
    }
    return $str
}

function Normalize-ConsumableRecordList {
    param([object[]]$Records)
    $indexed = New-Object System.Collections.Generic.List[object]
    $pos = 0
    foreach ($rec in @($Records)) {
        if ($null -eq $rec) { continue }
        $y = 0
        if (-not [int]::TryParse([string]$rec["year"], [ref]$y) -or $y -lt 2000 -or $y -gt 2099) { $y = (Get-Date).Year }
        $m = 0
        if (-not [int]::TryParse([string]$rec["month"], [ref]$m) -or $m -lt 1 -or $m -gt 12) { $m = 1 }
        $recId = ([string]$rec["id"]).Trim()
        if ([string]::IsNullOrWhiteSpace($recId)) { $recId = [guid]::NewGuid().ToString() }
        $cleanRec = @{
            id = $recId
            no = 0
            year = $y
            month = $m
            monthName = (Get-ConsumableMonthName -Month $m)
            sheetName = (Get-ConsumableSheetName -Month $m -Year $y)
            receivedDate = ([string]$rec["receivedDate"]).Trim()
            itemName = ([string]$rec["itemName"]).Trim()
            quantity = ([string]$rec["quantity"]).Trim()
            roomUnit = ([string]$rec["roomUnit"]).Trim()
            installDate = ([string]$rec["installDate"]).Trim()
            notes = ([string]$rec["notes"]).Trim()
        }
        [void]$indexed.Add([pscustomobject]@{ Year = $y; Month = $m; Pos = $pos; Rec = $cleanRec })
        $pos++
    }

    $sorted = @($indexed | Sort-Object Year, Month, Pos)
    $counters = @{}
    $finalList = New-Object System.Collections.Generic.List[object]
    foreach ($entry in $sorted) {
        $r = $entry.Rec
        $ymKey = "$($r['year'])-$($r['month'])"
        if (-not $counters.ContainsKey($ymKey)) { $counters[$ymKey] = 0 }
        $counters[$ymKey] = [int]$counters[$ymKey] + 1
        $r["no"] = [int]$counters[$ymKey]
        [void]$finalList.Add($r)
    }
    return $finalList.ToArray()
}

function ConvertTo-ConsumableRecord {
    param($Payload)
    if ($null -eq $Payload) { throw "Data barang habis pakai tidak ditemukan." }

    $insertMode = (Remove-ControlCharacters ([string](Get-ObjProp $Payload "insertMode"))).Trim().ToLowerInvariant()
    $itemName = Remove-ControlCharacters ([string](Get-ObjProp $Payload "itemName"))
    $roomUnit = Remove-ControlCharacters ([string](Get-ObjProp $Payload "roomUnit"))
    $receivedDate = Normalize-ConsumableDateValue -RawValue (Remove-ControlCharacters ([string](Get-ObjProp $Payload "receivedDate")))
    $installDate = Normalize-ConsumableDateValue -RawValue (Remove-ControlCharacters ([string](Get-ObjProp $Payload "installDate")))
    $quantity = Remove-ControlCharacters ([string](Get-ObjProp $Payload "quantity"))
    $notes = Remove-ControlCharacters ([string](Get-ObjProp $Payload "notes"))

    $isSubRow = ($insertMode -eq "subrow") -or ([string]::IsNullOrWhiteSpace($itemName) -and [string]::IsNullOrWhiteSpace($quantity))

    if ($isSubRow) {
        if ($itemName.Length -gt 200) { throw "Nama barang maksimal 200 karakter." }
        if ($quantity.Length -gt 40) { throw "Jumlah unit maksimal 40 karakter." }
        if ($receivedDate.Length -gt 40) { throw "Tanggal terima maksimal 40 karakter." }
        if ($roomUnit.Length -gt 150) { throw "Ruangan/unit maksimal 150 karakter." }
        if ($installDate.Length -gt 40) { throw "Tanggal pemasangan terlalu panjang." }
        if ($notes.Length -gt 500) { throw "Keterangan maksimal 500 karakter." }
        if ([string]::IsNullOrWhiteSpace($roomUnit) -and [string]::IsNullOrWhiteSpace($installDate) -and [string]::IsNullOrWhiteSpace($notes)) {
            throw "Sub-baris distribusi wajib mengisi minimal Ruangan/Unit, Tanggal Pemasangan, atau Keterangan."
        }
    } else {
        if ([string]::IsNullOrWhiteSpace($itemName) -or $itemName.Length -gt 200) {
            throw "Nama barang wajib diisi (maksimal 200 karakter)."
        }
        if ($insertMode -eq "batch" -and [string]::IsNullOrWhiteSpace($receivedDate)) {
            throw "Tanggal terima wajib diisi untuk batch baru."
        }
        if ($receivedDate.Length -gt 40) {
            throw "Tanggal terima maksimal 40 karakter."
        }
        if ([string]::IsNullOrWhiteSpace($quantity) -or $quantity.Length -gt 40) {
            throw "Jumlah unit wajib diisi (maksimal 40 karakter)."
        }
        if ($roomUnit.Length -gt 150) {
            throw "Ruangan/unit maksimal 150 karakter."
        }
        if ($installDate.Length -gt 40) { throw "Tanggal pemasangan terlalu panjang." }
        if ($notes.Length -gt 500) { throw "Keterangan maksimal 500 karakter." }
    }

    $year = 0
    $month = 0
    $rawYear = [string](Get-ObjProp $Payload "year")
    $rawMonth = [string](Get-ObjProp $Payload "month")
    [void][int]::TryParse($rawYear, [ref]$year)
    $month = Resolve-ConsumableMonthNumber -Text $rawMonth

    $dateYm = $null
    if (-not [string]::IsNullOrWhiteSpace($receivedDate)) {
        $dateYm = Get-ConsumableDateYearMonth -NormalizedDate $receivedDate
    }
    if ($null -eq $dateYm -and -not [string]::IsNullOrWhiteSpace($installDate)) {
        $dateYm = Get-ConsumableDateYearMonth -NormalizedDate $installDate
    }
    if ($year -lt 2000 -or $year -gt 2099) {
        $year = if ($null -ne $dateYm) { [int]$dateYm.Year } else { (Get-Date).Year }
    }
    if ($month -lt 1 -or $month -gt 12) {
        $month = if ($null -ne $dateYm) { [int]$dateYm.Month } else { (Get-Date).Month }
    }

    $recId = Remove-ControlCharacters ([string](Get-ObjProp $Payload "id"))
    if ([string]::IsNullOrWhiteSpace($recId)) {
        $recId = [guid]::NewGuid().ToString()
    } elseif ($recId -notmatch '^[a-zA-Z0-9\-_]{4,64}$') {
        throw "Format ID catatan tidak valid."
    }

    return @{
        id = $recId
        no = 0
        year = $year
        month = $month
        monthName = (Get-ConsumableMonthName -Month $month)
        sheetName = (Get-ConsumableSheetName -Month $month -Year $year)
        receivedDate = $receivedDate
        itemName = $itemName
        quantity = $quantity
        roomUnit = $roomUnit
        installDate = $installDate
        notes = $notes
    }
}
