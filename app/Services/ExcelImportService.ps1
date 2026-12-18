function Parse-ConsumablesHeaderRow {
    param([object[]]$Cells)
    $map = @{}
    for ($col = 0; $col -lt $Cells.Length; $col++) {
        $rawVal = if ($Cells[$col] -is [System.Collections.IDictionary]) { [string]$Cells[$col]["Value"] } else { [string]$Cells[$col] }
        if ([string]::IsNullOrWhiteSpace($rawVal)) { continue }
        $norm = ([regex]::Replace($rawVal.TrimStart([char]0xFEFF), "[\r\n\t]+", " ")).Trim()
        $norm = ([regex]::Replace($norm, "\s+", " ")).ToUpperInvariant()
        $compact = ([regex]::Replace($norm, "[^A-Z0-9]", ""))

        if ($compact -in @("NO", "NOMOR", "NOUNIT") -and -not $map.ContainsKey("no")) { $map["no"] = $col }
        elseif ($compact -in @("SHEET", "NAMASHEET", "PERIODE") -and -not $map.ContainsKey("sheet")) { $map["sheet"] = $col }
        elseif ($compact -in @("TAHUN", "YEAR", "THN") -and -not $map.ContainsKey("year")) { $map["year"] = $col }
        elseif ($compact -in @("BULAN", "MONTH", "BLN") -and -not $map.ContainsKey("month")) { $map["month"] = $col }
        elseif (($compact -in @("TGLTERIMA", "TANGGALTERIMA", "TGLDITERIMA", "TERIMA") -or ($norm -match 'TGL.*TERIMA|TANGGAL.*TERIMA')) -and -not $map.ContainsKey("receivedDate")) { $map["receivedDate"] = $col }
        elseif (($compact -in @("NAMABARANG", "BARANG", "ITEM", "NAMAITEM", "PERANGKAT") -or ($norm -match 'NAMA\s*BARANG')) -and -not $map.ContainsKey("itemName")) { $map["itemName"] = $col }
        elseif (($compact -in @("JUMLAHUNIT", "JUMLAH", "QTY", "UNIT", "JML", "JMLUNIT") -or ($norm -match 'JUMLAH')) -and -not $map.ContainsKey("quantity")) { $map["quantity"] = $col }
        elseif (($compact -in @("RUANGANUNIT", "RUANGAN", "UNITRUANGAN", "LOKASI", "LOKASIUNIT", "RUANGUNIT", "RUANG") -or ($norm -match 'RUANG|LOKASI')) -and -not $map.ContainsKey("roomUnit")) { $map["roomUnit"] = $col }
        elseif (($compact -in @("TGLPEMASANGAN", "TANGGALPEMASANGAN", "TGLPASANG", "TANGGALPASANG", "PEMASANGAN") -or ($norm -match 'TGL.*PASANG|TANGGAL.*PASANG|PEMASANGAN')) -and -not $map.ContainsKey("installDate")) { $map["installDate"] = $col }
        elseif (($compact -in @("KETERANGAN", "KET", "CATATAN", "NOTES", "REMARKS") -or ($norm -match 'KETERANGAN|CATATAN')) -and -not $map.ContainsKey("notes")) { $map["notes"] = $col }
        elseif ($compact -eq "ID" -and -not $map.ContainsKey("id")) { $map["id"] = $col }
    }
    $hasCore = $map.ContainsKey("itemName") -and ($map.ContainsKey("receivedDate") -or $map.ContainsKey("quantity") -or $map.ContainsKey("roomUnit") -or $map.ContainsKey("installDate") -or $map.ContainsKey("notes"))
    if ($hasCore) { return $map }
    return $null
}

function Convert-ConsumablesGridToEntries {
    param(
        [object[]]$Rows,
        [string]$SheetNameHint = "",
        [int]$DefaultYear = 0,
        [int]$DefaultMonth = 0,
        [bool]$Date1904 = $false,
        [switch]$IncludeImportMeta
    )
    $entries = New-Object System.Collections.Generic.List[object]
    if ($null -eq $Rows -or $Rows.Count -eq 0) { return $entries.ToArray() }

    $headerIdx = -1
    $colMap = $null
    $titleYear = 0
    $titleMonth = 0
    $maxScan = [math]::Min($Rows.Count - 1, 20)

    for ($rIdx = 0; $rIdx -le $maxScan; $rIdx++) {
        $rowCells = @($Rows[$rIdx])
        $candidateMap = Parse-ConsumablesHeaderRow -Cells $rowCells
        if ($null -ne $candidateMap) {
            $headerIdx = $rIdx
            $colMap = $candidateMap
            break
        }
        $joined = (@($rowCells | ForEach-Object {
            if ($_ -is [System.Collections.IDictionary]) { [string]$_["Value"] } else { [string]$_ }
        }) -join " ").Trim()
        if (-not [string]::IsNullOrWhiteSpace($joined)) {
            if ($titleYear -eq 0 -and $joined -match '(?i)TAHUN\s*:?\s*(20\d{2})') {
                $titleYear = [int]$Matches[1]
            } elseif ($titleYear -eq 0 -and $joined -match '(?<!\d)(20\d{2})(?!\d)') {
                $titleYear = [int]$Matches[1]
            }
            if ($titleMonth -eq 0 -and $joined -match '(?i)BULAN\s*:?\s*([A-Za-z]+)') {
                $mFound = Resolve-ConsumableMonthNumber -Text $Matches[1]
                if ($mFound -gt 0) { $titleMonth = $mFound }
            }
        }
    }

    if ($headerIdx -lt 0 -or $null -eq $colMap) { return $entries.ToArray() }

    $sheetPeriod = Parse-ConsumablePeriodFromText -Text $SheetNameHint
    $resolvedSheetMonth = if ($sheetPeriod.Month -gt 0) { [int]$sheetPeriod.Month } elseif ($titleMonth -gt 0) { $titleMonth } else { 0 }
    $resolvedSheetYear = if ($sheetPeriod.Year -gt 0) { [int]$sheetPeriod.Year } elseif ($titleYear -gt 0) { $titleYear } else { 0 }

    for ($rIdx = $headerIdx + 1; $rIdx -lt $Rows.Count; $rIdx++) {
        $rowCells = @($Rows[$rIdx])
        if ($rowCells.Length -eq 0) { continue }

        $getCell = {
            param([string]$Key)
            if (-not $colMap.ContainsKey($Key)) { return @{ Value = ""; IsDate = $false } }
            $cIdx = [int]$colMap[$Key]
            if ($cIdx -lt 0 -or $cIdx -ge $rowCells.Length -or $null -eq $rowCells[$cIdx]) { return @{ Value = ""; IsDate = $false } }
            $cell = $rowCells[$cIdx]
            if ($cell -is [System.Collections.IDictionary]) {
                return @{ Value = ([string]$cell["Value"]); IsDate = [bool]$cell["IsDate"] }
            }
            return @{ Value = ([string]$cell); IsDate = $false }
        }

        $cItem = & $getCell "itemName"
        $cRecDate = & $getCell "receivedDate"
        $cQty = & $getCell "quantity"
        $cRoom = & $getCell "roomUnit"
        $cInstDate = & $getCell "installDate"
        $cNotes = & $getCell "notes"
        $cSheet = & $getCell "sheet"
        $cYear = & $getCell "year"
        $cMonth = & $getCell "month"
        $cId = & $getCell "id"

        $itemName = Remove-ControlCharacters ([string]$cItem.Value)
        $receivedDate = Normalize-ConsumableDateValue -RawValue (Remove-ControlCharacters ([string]$cRecDate.Value)) -IsExcelDateStyle $cRecDate.IsDate -Date1904 $Date1904 -AllowNumericSerial $true
        $quantity = Remove-ControlCharacters ([string]$cQty.Value)
        $roomUnit = Remove-ControlCharacters ([string]$cRoom.Value)
        $installDate = Normalize-ConsumableDateValue -RawValue (Remove-ControlCharacters ([string]$cInstDate.Value)) -IsExcelDateStyle $cInstDate.IsDate -Date1904 $Date1904 -AllowNumericSerial $true
        $notes = Remove-ControlCharacters ([string]$cNotes.Value)

        # Lewati baris template kosong (hanya nomor urut terisi)
        if ([string]::IsNullOrWhiteSpace($itemName) -and [string]::IsNullOrWhiteSpace($receivedDate) -and [string]::IsNullOrWhiteSpace($roomUnit) -and [string]::IsNullOrWhiteSpace($installDate) -and [string]::IsNullOrWhiteSpace($notes)) {
            continue
        }
        # Lewati baris header berulang atau baris total
        if ($itemName -match '^(?i)(NAMA\s*BARANG|TOTAL|JUMLAH\s*KESELURUHAN|GRAND\s*TOTAL)$' -and [string]::IsNullOrWhiteSpace($receivedDate)) {
            continue
        }

        $rowPeriod = Parse-ConsumablePeriodFromText -Text ([string]$cSheet.Value)
        $rowYear = 0
        if (-not [int]::TryParse(([string]$cYear.Value).Trim(), [ref]$rowYear) -or $rowYear -lt 2000 -or $rowYear -gt 2099) { $rowYear = 0 }
        $rowMonth = Resolve-ConsumableMonthNumber -Text ([string]$cMonth.Value)
        if ($rowMonth -eq 0 -and $rowPeriod.Month -gt 0) { $rowMonth = [int]$rowPeriod.Month }
        if ($rowYear -eq 0 -and $rowPeriod.Year -gt 0) { $rowYear = [int]$rowPeriod.Year }

        $dateYm = Get-ConsumableDateYearMonth -NormalizedDate $receivedDate
        if ($null -eq $dateYm) { $dateYm = Get-ConsumableDateYearMonth -NormalizedDate $installDate }

        $finalMonth = if ($rowMonth -gt 0) { $rowMonth } elseif ($resolvedSheetMonth -gt 0) { $resolvedSheetMonth } elseif ($null -ne $dateYm) { [int]$dateYm.Month } elseif ($DefaultMonth -ge 1 -and $DefaultMonth -le 12) { $DefaultMonth } else { (Get-Date).Month }
        $finalYear = if ($rowYear -gt 0) { $rowYear } elseif ($resolvedSheetYear -gt 0) { $resolvedSheetYear } elseif ($null -ne $dateYm) { [int]$dateYm.Year } elseif ($DefaultYear -ge 2000 -and $DefaultYear -le 2099) { $DefaultYear } else { (Get-Date).Year }

        $rawId = ([string]$cId.Value).Trim()
        $hasExplicitId = -not [string]::IsNullOrWhiteSpace($rawId)
        $recId = if ($hasExplicitId) { $rawId } else { [guid]::NewGuid().ToString() }

        $record = @{
            id = $recId
            no = 0
            year = $finalYear
            month = $finalMonth
            monthName = (Get-ConsumableMonthName -Month $finalMonth)
            sheetName = (Get-ConsumableSheetName -Month $finalMonth -Year $finalYear)
            receivedDate = $receivedDate
            itemName = $itemName
            quantity = $quantity
            roomUnit = $roomUnit
            installDate = $installDate
            notes = $notes
        }

        if ($IncludeImportMeta) {
            [void]$entries.Add(@{ Record = $record; HasExplicitId = $hasExplicitId })
        } else {
            [void]$entries.Add($record)
        }
    }

    return $entries.ToArray()
}

function Get-ExcelColIndexFromCellRef {
    param([string]$CellRef)
    if ([string]::IsNullOrWhiteSpace($CellRef)) { return -1 }
    $idx = 0
    $hasLetter = $false
    for ($i = 0; $i -lt $CellRef.Length; $i++) {
        $ch = $CellRef[$i]
        if ($ch -ge 'A' -and $ch -le 'Z') {
            $hasLetter = $true
            $idx = ($idx * 26) + ([int]$ch - [int][char]'A' + 1)
        } elseif ($ch -ge 'a' -and $ch -le 'z') {
            $hasLetter = $true
            $idx = ($idx * 26) + ([int]$ch - [int][char]'a' + 1)
        } else {
            break
        }
    }
    if (-not $hasLetter) { return -1 }
    return ($idx - 1)
}

function Read-ZipEntryXmlDocument {
    param(
        [System.IO.Compression.ZipArchive]$Archive,
        [string]$EntryPath,
        [int]$MaxEntryBytes = 15728640
    )
    $normalized = $EntryPath.TrimStart("/").Replace("\", "/")
    $entry = $Archive.GetEntry($normalized)
    if ($null -eq $entry) {
        foreach ($cand in $Archive.Entries) {
            if ([string]::Equals($cand.FullName.Replace("\", "/"), $normalized, [System.StringComparison]::OrdinalIgnoreCase)) {
                $entry = $cand
                break
            }
        }
    }
    if ($null -eq $entry) { return $null }
    if ($entry.Length -gt $MaxEntryBytes) {
        throw "Entri XML di dalam berkas XLSX melebihi batas aman ($MaxEntryBytes byte)."
    }

    $es = $null
    $ms = $null
    $reader = $null
    try {
        $es = $entry.Open()
        $ms = New-Object System.IO.MemoryStream
        $buf = New-Object byte[] 16384
        $totalRead = 0
        while ($true) {
            $read = $es.Read($buf, 0, $buf.Length)
            if ($read -le 0) { break }
            $totalRead += $read
            if ($totalRead -gt $MaxEntryBytes) {
                throw "Ukuran dekompresi XML melebihi batas aman (potensi Zip-Bomb)."
            }
            $ms.Write($buf, 0, $read)
        }
        if ($ms.Length -eq 0) { return $null }
        $ms.Position = 0

        # Anti-XXE: DtdProcessing = Prohibit + XmlResolver = $null
        $settings = New-Object System.Xml.XmlReaderSettings
        $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
        $settings.XmlResolver = $null
        $settings.IgnoreWhitespace = $false

        $reader = [System.Xml.XmlReader]::Create($ms, $settings)
        $doc = New-Object System.Xml.XmlDocument
        $doc.XmlResolver = $null
        $doc.PreserveWhitespace = $false
        $doc.Load($reader)
        return $doc
    } finally {
        if ($null -ne $reader) { $reader.Close() }
        elseif ($null -ne $ms) { $ms.Dispose() }
        if ($null -ne $es) { $es.Dispose() }
    }
}

function Read-ConsumablesXlsxBytes {
    param(
        [byte[]]$XlsxBytes,
        [int]$DefaultYear = 0,
        [int]$DefaultMonth = 0
    )
    $limits = $SyncState.Config.Security.XlsxLimits
    $maxEntries = [int]$limits.MaxEntries
    $maxEntryBytes = [int]$limits.MaxEntryBytes
    $maxTotalBytes = [int64]$limits.MaxTotalUncompressedBytes

    $ms = New-Object System.IO.MemoryStream(, $XlsxBytes)
    $archive = $null
    try {
        $archive = New-Object System.IO.Compression.ZipArchive($ms, [System.IO.Compression.ZipArchiveMode]::Read, $false)

        if ($archive.Entries.Count -gt $maxEntries) {
            throw "Berkas XLSX memiliki terlalu banyak entri ($($archive.Entries.Count) > $maxEntries)."
        }
        [int64]$declaredTotal = 0
        foreach ($ent in $archive.Entries) {
            if ($ent.Length -gt $maxEntryBytes) {
                throw "Entri XLSX '$($ent.Name)' terlalu besar (melebihi batas keamanan)."
            }
            $declaredTotal += [int64]$ent.Length
            if ($declaredTotal -gt $maxTotalBytes) {
                throw "Total ukuran dekompresi XLSX melebihi batas aman (potensi Zip-Bomb)."
            }
        }

        # 1. Shared strings
        $sharedStrings = New-Object System.Collections.Generic.List[string]
        $sstDoc = Read-ZipEntryXmlDocument -Archive $archive -EntryPath "xl/sharedStrings.xml" -MaxEntryBytes $maxEntryBytes
        if ($null -ne $sstDoc -and $null -ne $sstDoc.DocumentElement) {
            foreach ($si in $sstDoc.DocumentElement.ChildNodes) {
                if ($si.LocalName -ne "si") { continue }
                $sbStr = New-Object System.Text.StringBuilder
                $tNodes = $si.SelectNodes(".//*[local-name()='t']")
                foreach ($tn in $tNodes) { [void]$sbStr.Append($tn.InnerText) }
                [void]$sharedStrings.Add($sbStr.ToString())
            }
        }

        # 2. Styles (date format detection)
        $customDateFmtIds = New-Object "System.Collections.Generic.HashSet[int]"
        $xfIsDate = New-Object System.Collections.Generic.List[bool]
        $stylesDoc = Read-ZipEntryXmlDocument -Archive $archive -EntryPath "xl/styles.xml" -MaxEntryBytes $maxEntryBytes
        if ($null -ne $stylesDoc -and $null -ne $stylesDoc.DocumentElement) {
            foreach ($nf in $stylesDoc.SelectNodes("//*[local-name()='numFmts']/*[local-name()='numFmt']")) {
                $fid = 0
                $fcode = [string]$nf.GetAttribute("formatCode")
                if ([int]::TryParse([string]$nf.GetAttribute("numFmtId"), [ref]$fid) -and -not [string]::IsNullOrWhiteSpace($fcode)) {
                    $cleanedFmt = [regex]::Replace($fcode, '"[^"]*"|\[[^\]]*\]|\\.', "")
                    if ($cleanedFmt -match '[dDyY]' -and $cleanedFmt -notmatch '@') {
                        [void]$customDateFmtIds.Add($fid)
                    }
                }
            }
            foreach ($xf in $stylesDoc.SelectNodes("//*[local-name()='cellXfs']/*[local-name()='xf']")) {
                $fid = 0
                $isDate = $false
                if ([int]::TryParse([string]$xf.GetAttribute("numFmtId"), [ref]$fid)) {
                    if (($fid -ge 14 -and $fid -le 22) -or ($fid -ge 45 -and $fid -le 47) -or $customDateFmtIds.Contains($fid)) {
                        $isDate = $true
                    }
                }
                [void]$xfIsDate.Add($isDate)
            }
        }

        # 3. Workbook + Relationships
        $wbDoc = Read-ZipEntryXmlDocument -Archive $archive -EntryPath "xl/workbook.xml" -MaxEntryBytes $maxEntryBytes
        if ($null -eq $wbDoc) { throw "File Excel (.xlsx) tidak valid: xl/workbook.xml tidak ditemukan." }

        $date1904 = $false
        $wbPr = $wbDoc.SelectSingleNode("//*[local-name()='workbookPr']")
        if ($null -ne $wbPr) {
            $d1904Attr = [string]$wbPr.GetAttribute("date1904")
            if ($d1904Attr -eq "1" -or $d1904Attr -eq "true") { $date1904 = $true }
        }

        $relMap = @{}
        $relsDoc = Read-ZipEntryXmlDocument -Archive $archive -EntryPath "xl/_rels/workbook.xml.rels" -MaxEntryBytes $maxEntryBytes
        if ($null -ne $relsDoc) {
            foreach ($rel in $relsDoc.SelectNodes("//*[local-name()='Relationship']")) {
                $rid = [string]$rel.GetAttribute("Id")
                $target = [string]$rel.GetAttribute("Target")
                if ($rid -and $target) { $relMap[$rid] = $target }
            }
        }

        $sheetSpecs = New-Object System.Collections.Generic.List[object]
        $workbookDetectedYear = 0
        foreach ($sh in $wbDoc.SelectNodes("//*[local-name()='sheets']/*[local-name()='sheet']")) {
            $shName = [string]$sh.GetAttribute("name")
            $rId = ""
            foreach ($attr in $sh.Attributes) {
                if ($attr.LocalName -eq "id") { $rId = [string]$attr.Value; break }
            }
            if ([string]::IsNullOrWhiteSpace($rId) -or -not $relMap.ContainsKey($rId)) { continue }
            $target = $relMap[$rId].TrimStart("/")
            if (-not $target.StartsWith("xl/", [System.StringComparison]::OrdinalIgnoreCase)) {
                $target = "xl/" + $target
            }
            $periodHint = Parse-ConsumablePeriodFromText -Text $shName
            if ($workbookDetectedYear -eq 0 -and $periodHint.Year -gt 0) {
                $workbookDetectedYear = [int]$periodHint.Year
            }
            [void]$sheetSpecs.Add([pscustomobject]@{ Name = $shName; Target = $target })
        }

        if ($sheetSpecs.Count -eq 0) {
            throw "File Excel (.xlsx) tidak memiliki worksheet yang dapat dibaca."
        }

        $fallbackYear = if ($workbookDetectedYear -gt 0) { $workbookDetectedYear } elseif ($DefaultYear -ge 2000 -and $DefaultYear -le 2099) { $DefaultYear } else { (Get-Date).Year }
        $allEntries = New-Object System.Collections.Generic.List[object]
        $sheetsWithData = New-Object System.Collections.Generic.List[string]
        $recognizedHeaderCount = 0

        foreach ($spec in $sheetSpecs) {
            $wsDoc = Read-ZipEntryXmlDocument -Archive $archive -EntryPath $spec.Target -MaxEntryBytes $maxEntryBytes
            if ($null -eq $wsDoc) { continue }
            $sheetData = $wsDoc.SelectSingleNode("//*[local-name()='sheetData']")
            if ($null -eq $sheetData) { continue }

            $gridRows = New-Object System.Collections.Generic.List[object]
            foreach ($rowNode in $sheetData.ChildNodes) {
                if ($rowNode.LocalName -ne "row") { continue }
                $rowCellsDict = @{}
                $maxCol = -1
                $seqCol = 0
                foreach ($cNode in $rowNode.ChildNodes) {
                    if ($cNode.LocalName -ne "c") { continue }
                    $cellRef = [string]$cNode.GetAttribute("r")
                    $colIdx = Get-ExcelColIndexFromCellRef -CellRef $cellRef
                    if ($colIdx -lt 0) { $colIdx = $seqCol }
                    $seqCol = $colIdx + 1
                    if ($colIdx -gt $maxCol) { $maxCol = $colIdx }

                    $cellType = [string]$cNode.GetAttribute("t")
                    $styleAttr = [string]$cNode.GetAttribute("s")
                    $isDateStyled = $false
                    $sIdx = 0
                    if (-not [string]::IsNullOrWhiteSpace($styleAttr) -and [int]::TryParse($styleAttr, [ref]$sIdx)) {
                        if ($sIdx -ge 0 -and $sIdx -lt $xfIsDate.Count) { $isDateStyled = $xfIsDate[$sIdx] }
                    }

                    $valText = ""
                    if ($cellType -eq "inlineStr") {
                        $sbInline = New-Object System.Text.StringBuilder
                        foreach ($tn in $cNode.SelectNodes(".//*[local-name()='t']")) { [void]$sbInline.Append($tn.InnerText) }
                        $valText = $sbInline.ToString()
                    } else {
                        $vNode = $null
                        foreach ($ch in $cNode.ChildNodes) {
                            if ($ch.LocalName -eq "v") { $vNode = $ch; break }
                        }
                        if ($null -ne $vNode) {
                            $rawV = $vNode.InnerText
                            if ($cellType -eq "s") {
                                $ssIdx = 0
                                if ([int]::TryParse($rawV, [ref]$ssIdx) -and $ssIdx -ge 0 -and $ssIdx -lt $sharedStrings.Count) {
                                    $valText = $sharedStrings[$ssIdx]
                                }
                            } else {
                                $valText = $rawV
                            }
                        }
                    }

                    $rowCellsDict[$colIdx] = @{ Value = $valText; IsDate = $isDateStyled }
                }

                if ($maxCol -lt 0) { continue }
                $rowArr = New-Object object[] ($maxCol + 1)
                for ($ci = 0; $ci -le $maxCol; $ci++) {
                    if ($rowCellsDict.ContainsKey($ci)) {
                        $rowArr[$ci] = $rowCellsDict[$ci]
                    } else {
                        $rowArr[$ci] = @{ Value = ""; IsDate = $false }
                    }
                }
                [void]$gridRows.Add($rowArr)
            }

            if ($gridRows.Count -eq 0) { continue }
            $gridArr = $gridRows.ToArray()
            $foundHdr = $false
            $scanLim = [math]::Min($gridArr.Length - 1, 20)
            for ($ri = 0; $ri -le $scanLim; $ri++) {
                if ($null -ne (Parse-ConsumablesHeaderRow -Cells $gridArr[$ri])) { $foundHdr = $true; break }
            }
            if ($foundHdr) { $recognizedHeaderCount++ }

            $sheetEntries = @(Convert-ConsumablesGridToEntries -Rows $gridArr -SheetNameHint $spec.Name -DefaultYear $fallbackYear -DefaultMonth $DefaultMonth -Date1904 $date1904 -IncludeImportMeta)
            if ($sheetEntries.Count -gt 0) {
                [void]$sheetsWithData.Add($spec.Name)
                foreach ($se in $sheetEntries) { [void]$allEntries.Add($se) }
            }
        }

        if ($recognizedHeaderCount -eq 0) {
            throw "Format Excel (.xlsx) tidak sesuai. Pastikan tabel memiliki kolom 'NAMA BARANG' beserta 'TGL TERIMA' / 'JUMLAH UNIT' / 'RUANGAN/UNIT'."
        }

        return @{
            Entries = $allEntries.ToArray()
            SheetsImported = $sheetsWithData.ToArray()
            TotalSheets = $sheetSpecs.Count
        }
    } finally {
        if ($null -ne $archive) { $archive.Dispose() }
        if ($null -ne $ms) { $ms.Dispose() }
    }
}

function Import-ConsumablesFileBytes {
    param(
        [byte[]]$FileBytes,
        [string]$FileName = "",
        [int]$DefaultYear = 0,
        [int]$DefaultMonth = 0,
        [string]$ActorIp = "127.0.0.1"
    )
    if ($null -eq $FileBytes -or $FileBytes.Length -eq 0) {
        throw "Berkas yang diunggah kosong atau tidak berisi data."
    }

    $isZip = ($FileBytes.Length -ge 4 -and $FileBytes[0] -eq 0x50 -and $FileBytes[1] -eq 0x4B -and $FileBytes[2] -eq 0x03 -and $FileBytes[3] -eq 0x04)
    $importedEntries = @()
    $sheetsImported = @()

    if ($isZip -or $FileName -match '\.xlsx$') {
        if (-not $isZip) {
            throw "File .xlsx tidak valid atau rusak. Pastikan Anda menyimpan file sebagai Excel Workbook (.xlsx)."
        }
        $xlsxResult = Read-ConsumablesXlsxBytes -XlsxBytes $FileBytes -DefaultYear $DefaultYear -DefaultMonth $DefaultMonth
        $importedEntries = @($xlsxResult.Entries)
        $sheetsImported = @($xlsxResult.SheetsImported)
    } else {
        $text = [System.Text.Encoding]::UTF8.GetString($FileBytes).TrimStart([char]0xFEFF)
        if ([string]::IsNullOrWhiteSpace($text)) {
            throw "File CSV kosong atau tidak berisi data."
        }
        $tempCsv = Join-Path $env:TEMP (".pengendalian-import-" + [guid]::NewGuid().ToString("N") + ".csv")
        try {
            $utf8Bom = New-Object System.Text.UTF8Encoding($true)
            [System.IO.File]::WriteAllText($tempCsv, $text, $utf8Bom)
            $importedEntries = @(Read-ConsumablesCsvFile -FilePath $tempCsv -FileNameHint $FileName -DefaultYear $DefaultYear -DefaultMonth $DefaultMonth -IncludeImportMeta)
        } finally {
            if (Test-Path -LiteralPath $tempCsv) { Remove-Item -LiteralPath $tempCsv -Force -ErrorAction SilentlyContinue }
        }
        if ($importedEntries.Count -eq 0) {
            $headerCheck = $text.ToUpperInvariant()
            if ($headerCheck -notmatch 'NAMA\s*BARANG') {
                throw "Format CSV tidak sesuai. Pastikan file memiliki kolom 'NAMA BARANG' (serta 'TGL TERIMA', 'JUMLAH UNIT', 'RUANGAN/UNIT')."
            }
        }
        $sheetSet = New-Object "System.Collections.Generic.HashSet[string]" ([System.StringComparer]::OrdinalIgnoreCase)
        $sheetList = New-Object System.Collections.Generic.List[string]
        foreach ($ent in $importedEntries) {
            $sn = [string]$ent["Record"]["sheetName"]
            if ($sn -and $sheetSet.Add($sn)) { [void]$sheetList.Add($sn) }
        }
        $sheetsImported = $sheetList.ToArray()
    }

    [System.Threading.Monitor]::Enter($SyncState.ConsumablesDbLock)
    try {
        $existing = @(Get-CachedConsumablesRecordsUnlocked)
        $existingIds = New-Object "System.Collections.Generic.HashSet[string]" ([System.StringComparer]::OrdinalIgnoreCase)
        $existingContentCounts = @{}
        $combined = New-Object System.Collections.Generic.List[object]

        foreach ($rec in $existing) {
            [void]$combined.Add($rec)
            $rid = [string]$rec["id"]
            if (-not [string]::IsNullOrWhiteSpace($rid)) { [void]$existingIds.Add($rid) }
            $ck = Get-ConsumableContentKey -Record $rec
            if ($existingContentCounts.ContainsKey($ck)) {
                $existingContentCounts[$ck] = [int]$existingContentCounts[$ck] + 1
            } else {
                $existingContentCounts[$ck] = 1
            }
        }

        $addedCount = 0
        $skippedCount = 0
        foreach ($entry in $importedEntries) {
            $candidate = $entry["Record"]
            $candId = [string]$candidate["id"]
            $ck = Get-ConsumableContentKey -Record $candidate

            if ($entry["HasExplicitId"] -and $existingIds.Contains($candId)) {
                $skippedCount++
                continue
            }
            if ($existingContentCounts.ContainsKey($ck) -and [int]$existingContentCounts[$ck] -gt 0) {
                $existingContentCounts[$ck] = [int]$existingContentCounts[$ck] - 1
                $skippedCount++
                continue
            }

            if ($existingIds.Contains($candId)) {
                $candId = [guid]::NewGuid().ToString()
                $candidate["id"] = $candId
            }
            [void]$existingIds.Add($candId)
            [void]$combined.Add($candidate)
            $addedCount++
        }

        if ($addedCount -gt 0) {
            try { $null = New-DatabaseBackup -Reason "pre-import" -ActorIp $ActorIp } catch {}
            $entryOut = Save-ConsumablesRecordsAndRefreshCacheUnlocked -Records $combined.ToArray()
            $finalItems = $entryOut.Items
            $etag = $entryOut.ETag
        } else {
            $entryOut = Get-ConsumablesCacheEntryUnlocked
            $finalItems = $entryOut.Items
            $etag = $entryOut.ETag
        }

        return @{
            Result = @{
                items = $finalItems
                added = $addedCount
                skipped = $skippedCount
                total = $finalItems.Length
                sheetsImported = [string[]]$sheetsImported
            }
            ETag = $etag
        }
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.ConsumablesDbLock)
    }
}
