function Invoke-DashboardPage {
    param($Context)

    $sess = $Context.Session
    $csrfToken = if ($null -ne $sess) { [string]$sess["CsrfToken"] } else { "" }

    $htmlBytes = Render-ViewHtmlBytes -ViewRelativePath "consumables/index.html" -Tokens @{
        CSP_NONCE = $Context.CspNonce
        CSRF_TOKEN = $csrfToken
        APP_NAME = $SyncState.Config.App.Name
        APP_VERSION = $SyncState.Config.App.Version
        APP_PORT = [string]$SyncState.Port
    }
    if ($null -eq $htmlBytes) {
        $notFound = [System.Text.Encoding]::UTF8.GetBytes("View consumables/index.html tidak ditemukan.")
        Send-HttpResponse -Stream $Context.Stream -StatusCode 404 -StatusText "Not Found" -ContentType "text/plain; charset=utf-8" -Body $notFound -HeadOnly:$Context.IsHead -CspNonce $Context.CspNonce
        return
    }
    Send-PrivateHtmlBytesResponse -Stream $Context.Stream -Request $Context.Request -HtmlBytes $htmlBytes -HeadOnly:$Context.IsHead -CspNonce $Context.CspNonce
}

function Invoke-ListConsumables {
    param($Context)
    $bhpCacheEntry = Get-ConsumablesCacheEntry
    Send-CachedPayloadResponse -Stream $Context.Stream -Request $Context.Request -ContentType "application/json; charset=utf-8" -CacheEntry $bhpCacheEntry -HeadOnly:$Context.IsHead -CspNonce $Context.CspNonce
}

function Invoke-SaveConsumable {
    param($Context)

    $bhpRecord = $null
    $insertAfterId = ""
    try {
        $payloadText = [System.Text.Encoding]::UTF8.GetString($Context.Request.Body)
        $payload = ConvertFrom-FastJson -JsonText $payloadText
        $insertAfterId = (Remove-ControlCharacters ([string](Get-ObjProp $payload "insertAfterId"))).Trim()
        $bhpRecord = ConvertTo-ConsumableRecord -Payload $payload
    } catch {
        Send-JsonResponse -Stream $Context.Stream -StatusCode 400 -StatusText "Bad Request" -Value @{ error = $_.Exception.Message } -CspNonce $Context.CspNonce
        return
    }

    $entryOut = $null
    $isUpdate = $false
    [System.Threading.Monitor]::Enter($SyncState.ConsumablesDbLock)
    try {
        $items = @(Get-CachedConsumablesRecordsUnlocked)
        for ($index = 0; $index -lt $items.Count; $index++) {
            if ($items[$index]["id"] -eq $bhpRecord["id"]) {
                $items[$index] = $bhpRecord
                $isUpdate = $true
                break
            }
        }
        if (-not $isUpdate) {
            $nextList = New-Object System.Collections.Generic.List[object]($items.Count + 1)
            $inserted = $false
            for ($index = 0; $index -lt $items.Count; $index++) {
                [void]$nextList.Add($items[$index])
                if (-not $inserted -and -not [string]::IsNullOrWhiteSpace($insertAfterId) -and $items[$index]["id"] -eq $insertAfterId) {
                    [void]$nextList.Add($bhpRecord)
                    $inserted = $true
                }
            }
            if (-not $inserted) {
                [void]$nextList.Add($bhpRecord)
            }
            $items = $nextList.ToArray()
        }
        $entryOut = Save-ConsumablesRecordsAndRefreshCacheUnlocked -Records $items
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.ConsumablesDbLock)
    }

    $evtName = if ($isUpdate) { "ITEM_UPDATED" } else { "ITEM_CREATED" }
    Write-AuditLog -Event $evtName -Ip $Context.ClientIp -Path $Context.Request.Path -Method "POST" -Status 200 -Detail @{
        id = $bhpRecord["id"]
        sheet = $bhpRecord["sheetName"]
        itemName = $bhpRecord["itemName"]
        roomUnit = $bhpRecord["roomUnit"]
    }

    Send-CachedPayloadResponse -Stream $Context.Stream -Request $Context.Request -ContentType "application/json; charset=utf-8" -CacheEntry $entryOut -CspNonce $Context.CspNonce
}

function Invoke-DeleteConsumable {
    param($Context)

    $id = [uri]::UnescapeDataString($Context.Request.Path.Substring("/api/consumables/items/".Length)).Trim()
    if ([string]::IsNullOrWhiteSpace($id) -or $id -notmatch '^[a-zA-Z0-9\-_]{4,64}$') {
        Send-JsonResponse -Stream $Context.Stream -StatusCode 400 -StatusText "Bad Request" -Value @{ error = "ID catatan tidak valid." } -CspNonce $Context.CspNonce
        return
    }

    $entryOut = $null
    $notFound = $false
    $deletedItem = $null
    [System.Threading.Monitor]::Enter($SyncState.ConsumablesDbLock)
    try {
        $items = @(Get-CachedConsumablesRecordsUnlocked)
        $remaining = New-Object System.Collections.Generic.List[object]
        foreach ($it in $items) {
            if ($it["id"] -eq $id) {
                $deletedItem = $it
            } else {
                [void]$remaining.Add($it)
            }
        }
        if ($null -eq $deletedItem) {
            $notFound = $true
        } else {
            try { $null = New-DatabaseBackup -Reason "pre-delete" -ActorIp $Context.ClientIp } catch {}
            $entryOut = Save-ConsumablesRecordsAndRefreshCacheUnlocked -Records $remaining.ToArray()
        }
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.ConsumablesDbLock)
    }

    if ($notFound) {
        Send-JsonResponse -Stream $Context.Stream -StatusCode 404 -StatusText "Not Found" -Value @{
            error = "Data tidak ditemukan di database pengendalianbaranghabispakai.csv."
        } -CspNonce $Context.CspNonce
        return
    }

    Write-AuditLog -Event "ITEM_DELETED" -Ip $Context.ClientIp -Path $Context.Request.Path -Method "DELETE" -Status 200 -Detail @{
        id = $id
        itemName = [string]$deletedItem["itemName"]
        sheet = [string]$deletedItem["sheetName"]
    }

    Send-CachedPayloadResponse -Stream $Context.Stream -Request $Context.Request -ContentType "application/json; charset=utf-8" -CacheEntry $entryOut -CspNonce $Context.CspNonce
}

function Invoke-ImportConsumables {
    param($Context)

    try {
        $qp = Parse-QueryParams -QueryText $Context.Request.Query
        $qYear = 0
        $qMonth = 0
        if ($qp.ContainsKey("year")) { [void][int]::TryParse($qp["year"], [ref]$qYear) }
        if ($qp.ContainsKey("month")) { $qMonth = Resolve-ConsumableMonthNumber -Text $qp["month"] }
        $qFilename = if ($qp.ContainsKey("filename")) { $qp["filename"] } else { "" }

        $importOut = Import-ConsumablesFileBytes -FileBytes $Context.Request.Body -FileName $qFilename -DefaultYear $qYear -DefaultMonth $qMonth -ActorIp $Context.ClientIp

        Write-AuditLog -Event "DATA_IMPORTED" -Ip $Context.ClientIp -Path $Context.Request.Path -Method "POST" -Status 200 -Detail @{
            file = $qFilename
            added = $importOut.Result.added
            skipped = $importOut.Result.skipped
            total = $importOut.Result.total
        }

        Send-JsonResponse -Stream $Context.Stream -StatusCode 200 -StatusText "OK" -Value $importOut.Result -Request $Context.Request -ETag $importOut.ETag -CspNonce $Context.CspNonce
    } catch {
        Send-JsonResponse -Stream $Context.Stream -StatusCode 400 -StatusText "Bad Request" -Value @{ error = $_.Exception.Message } -CspNonce $Context.CspNonce
    }
}

function Invoke-ExportConsumablesCsv {
    param($Context)

    $body = Get-ConsumablesExportCsvBytes
    $fileName = "pengendalianbaranghabispakai-" + (Get-Date -Format "yyyy-MM-dd") + ".csv"

    Write-AuditLog -Event "DATA_EXPORTED" -Ip $Context.ClientIp -Path $Context.Request.Path -Method "GET" -Status 200 -Detail @{
        format = "csv"
        bytes = $body.Length
    }

    Send-HttpResponse -Stream $Context.Stream -StatusCode 200 -StatusText "OK" `
        -ContentType "text/csv; charset=utf-8" `
        -Body $body -ContentDisposition "attachment; filename=`"$fileName`"" -HeadOnly:$Context.IsHead -CspNonce $Context.CspNonce
}

function Invoke-ListBackups {
    param($Context)

    $backups = @(Get-DatabaseBackups)
    $integrity = Test-DatabaseIntegrity
    Send-JsonResponse -Stream $Context.Stream -StatusCode 200 -StatusText "OK" -Value @{
        ok = $true
        backups = $backups
        integrity = $integrity
    } -Request $Context.Request -HeadOnly:$Context.IsHead -CspNonce $Context.CspNonce
}

function Invoke-CreateBackup {
    param($Context)

    try {
        $meta = New-DatabaseBackup -Reason "manual" -ActorIp $Context.ClientIp
        Send-JsonResponse -Stream $Context.Stream -StatusCode 200 -StatusText "OK" -Value @{
            ok = $true
            backup = $meta
        } -CspNonce $Context.CspNonce
    } catch {
        Send-JsonResponse -Stream $Context.Stream -StatusCode 500 -StatusText "Internal Server Error" -Value @{
            error = $_.Exception.Message
        } -CspNonce $Context.CspNonce
    }
}
