function Get-AssetContentType {
    param([string]$FilePath)
    $extension = [System.IO.Path]::GetExtension($FilePath).ToLowerInvariant()
    switch ($extension) {
        ".css" { return "text/css; charset=utf-8" }
        ".js" { return "application/javascript; charset=utf-8" }
        ".json" { return "application/json; charset=utf-8" }
        ".svg" { return "image/svg+xml" }
        ".png" { return "image/png" }
        ".ico" { return "image/x-icon" }
        default { return $null }
    }
}

function Get-AssetCacheEntry {
    param([string]$FilePath)
    $stamp = [System.IO.File]::GetLastWriteTimeUtc($FilePath).Ticks
    $cached = $SyncState.AssetCache[$FilePath]
    if ($null -ne $cached -and $cached.Stamp -eq $stamp) {
        return $cached
    }
    $raw = [System.IO.File]::ReadAllBytes($FilePath)
    $gzip = if ($raw.Length -ge 512) { Compress-GzipBytes -Data $raw } else { $null }
    $etag = '"' + "ast-$stamp-$($raw.Length)" + '"'
    $entry = [pscustomobject]@{
        Stamp = $stamp
        RawBytes = $raw
        GzipBytes = $gzip
        ETag = $etag
    }
    $SyncState.AssetCache[$FilePath] = $entry
    return $entry
}

function Invoke-ServeAsset {
    param($Context)

    $reqPath = $Context.Request.Path
    if (-not $reqPath.StartsWith("/assets/", [System.StringComparison]::Ordinal)) {
        $body = [System.Text.Encoding]::UTF8.GetBytes("Not found.")
        Send-HttpResponse -Stream $Context.Stream -StatusCode 404 -StatusText "Not Found" -ContentType "text/plain; charset=utf-8" -Body $body -HeadOnly:$Context.IsHead -CspNonce $Context.CspNonce
        return
    }

    $rawRelative = [uri]::UnescapeDataString($reqPath.Substring("/assets/".Length))
    if ([string]::IsNullOrWhiteSpace($rawRelative) -or $rawRelative.IndexOf([char]0) -ge 0 -or $rawRelative.Contains("..")) {
        Write-AuditLog -Event "PATH_TRAVERSAL_BLOCKED" -Ip $Context.ClientIp -Path $reqPath -Method $Context.Request.Method -Status 403 -Detail @{}
        Send-ForbiddenJson -Stream $Context.Stream -Message "Path aset tidak valid." -CspNonce $Context.CspNonce
        return
    }

    $normRel = $rawRelative.Replace("\", "/").TrimStart("/")
    $publicAssets = $SyncState.Config.Security.PublicAssets
    $protectedAssets = $SyncState.Config.Security.ProtectedAssets

    $isPublic = ($normRel -in $publicAssets)
    $isProtected = ($normRel -in $protectedAssets)
    if (-not $isPublic -and -not $isProtected) {
        $body = [System.Text.Encoding]::UTF8.GetBytes("Not found.")
        Send-HttpResponse -Stream $Context.Stream -StatusCode 404 -StatusText "Not Found" -ContentType "text/plain; charset=utf-8" -Body $body -HeadOnly:$Context.IsHead -CspNonce $Context.CspNonce
        return
    }

    if ($isProtected -and $null -eq $Context.Session) {
        Send-UnauthorizedJson -Stream $Context.Stream -CspNonce $Context.CspNonce
        return
    }

    $assetsRoot = [System.IO.Path]::GetFullPath($SyncState.Config.App.AssetsPath).TrimEnd([System.IO.Path]::DirectorySeparatorChar) + [System.IO.Path]::DirectorySeparatorChar
    $relOs = $normRel.Replace("/", [System.IO.Path]::DirectorySeparatorChar)
    $candidate = [System.IO.Path]::GetFullPath((Join-Path $assetsRoot $relOs))
    if (-not $candidate.StartsWith($assetsRoot, [System.StringComparison]::OrdinalIgnoreCase) -or
        -not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
        $body = [System.Text.Encoding]::UTF8.GetBytes("Not found.")
        Send-HttpResponse -Stream $Context.Stream -StatusCode 404 -StatusText "Not Found" -ContentType "text/plain; charset=utf-8" -Body $body -HeadOnly:$Context.IsHead -CspNonce $Context.CspNonce
        return
    }

    $contentType = Get-AssetContentType -FilePath $candidate
    if ($null -eq $contentType) {
        Send-ForbiddenJson -Stream $Context.Stream -Message "Tipe file aset tidak diizinkan." -CspNonce $Context.CspNonce
        return
    }

    $assetEntry = Get-AssetCacheEntry -FilePath $candidate
    Send-CachedPayloadResponse -Stream $Context.Stream -Request $Context.Request -ContentType $contentType -CacheEntry $assetEntry -HeadOnly:$Context.IsHead -CspNonce $Context.CspNonce
}
