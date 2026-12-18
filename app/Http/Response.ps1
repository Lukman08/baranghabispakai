function Compress-GzipBytes {
    param([byte[]]$Data)
    if ($null -eq $Data -or $Data.Length -eq 0) { return ,[byte[]]@() }
    $memory = New-Object System.IO.MemoryStream
    try {
        $gzip = New-Object System.IO.Compression.GzipStream($memory, [System.IO.Compression.CompressionLevel]::Fastest, $true)
        try {
            $gzip.Write($Data, 0, $Data.Length)
        } finally {
            $gzip.Dispose()
        }
        return ,$memory.ToArray()
    } finally {
        $memory.Dispose()
    }
}

function Test-AcceptsGzip {
    param($Request)
    if ($null -eq $Request -or $null -eq $Request.Headers) { return $false }
    $accept = [string]$Request.Headers["accept-encoding"]
    return ($accept -match '\bgzip\b')
}

function Test-IfNoneMatch {
    param($Request, [string]$ETag)
    if ([string]::IsNullOrWhiteSpace($ETag) -or $null -eq $Request -or $null -eq $Request.Headers) { return $false }
    $headerValue = [string]$Request.Headers["if-none-match"]
    if ([string]::IsNullOrWhiteSpace($headerValue)) { return $false }
    foreach ($candidate in ($headerValue -split ",")) {
        $trimmed = $candidate.Trim()
        if ($trimmed -eq $ETag -or $trimmed -eq "W/$ETag" -or $trimmed -eq "*") { return $true }
    }
    return $false
}

function Get-SecurityHeadersBlock {
    param([string]$CspNonce = "")
    $scriptSrc = if ([string]::IsNullOrWhiteSpace($CspNonce)) {
        "script-src 'self'"
    } else {
        "script-src 'self' 'nonce-$CspNonce'"
    }
    $csp = "default-src 'self'; $scriptSrc; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'"

    return "X-Content-Type-Options: nosniff`r`n" +
        "X-Frame-Options: DENY`r`n" +
        "Referrer-Policy: no-referrer`r`n" +
        "Permissions-Policy: camera=(), microphone=(), geolocation=(), payment=(), usb=()`r`n" +
        "Cross-Origin-Opener-Policy: same-origin`r`n" +
        "Cross-Origin-Resource-Policy: same-origin`r`n" +
        "X-Permitted-Cross-Domain-Policies: none`r`n" +
        "Content-Security-Policy: $csp`r`n"
}

function Send-NotModifiedResponse {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        [string]$ETag,
        [string]$CspNonce = ""
    )
    $secHdrs = Get-SecurityHeadersBlock -CspNonce $CspNonce
    $header = "HTTP/1.1 304 Not Modified`r`n" +
        "ETag: $ETag`r`n" +
        "Cache-Control: no-cache`r`n" +
        "Vary: Accept-Encoding`r`n" +
        $secHdrs +
        "Connection: close`r`n`r`n"
    $headerBytes = [System.Text.Encoding]::ASCII.GetBytes($header)
    $Stream.Write($headerBytes, 0, $headerBytes.Length)
}

function Send-HttpResponse {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        [int]$StatusCode,
        [string]$StatusText,
        [string]$ContentType,
        [byte[]]$Body,
        [string]$ContentDisposition = "",
        [string]$ContentEncoding = "",
        [string]$ETag = "",
        [string]$CacheControl = "no-store",
        [switch]$VaryAcceptEncoding,
        [switch]$HeadOnly,
        [string]$ExtraHeadersText = "",
        [string]$CspNonce = ""
    )

    $extraHeaders = $ExtraHeadersText
    if (-not [string]::IsNullOrWhiteSpace($ContentDisposition)) {
        $extraHeaders += "Content-Disposition: $ContentDisposition`r`n"
    }
    if (-not [string]::IsNullOrWhiteSpace($ContentEncoding)) {
        $extraHeaders += "Content-Encoding: $ContentEncoding`r`n"
    }
    if (-not [string]::IsNullOrWhiteSpace($ETag)) {
        $extraHeaders += "ETag: $ETag`r`n"
    }
    if ($VaryAcceptEncoding) {
        $extraHeaders += "Vary: Accept-Encoding`r`n"
    }
    $len = if ($null -eq $Body) { 0 } else { $Body.Length }
    $ctHeader = if ([string]::IsNullOrWhiteSpace($ContentType)) { "" } else { "Content-Type: $ContentType`r`n" }
    $secHdrs = Get-SecurityHeadersBlock -CspNonce $CspNonce

    $header = "HTTP/1.1 $StatusCode $StatusText`r`n" +
        $ctHeader +
        "Content-Length: $len`r`n" +
        $extraHeaders +
        "Cache-Control: $CacheControl`r`n" +
        $secHdrs +
        "Connection: close`r`n`r`n"

    $headerBytes = [System.Text.Encoding]::ASCII.GetBytes($header)
    $Stream.Write($headerBytes, 0, $headerBytes.Length)
    if (-not $HeadOnly -and $len -gt 0) {
        $Stream.Write($Body, 0, $len)
    }
}

function Send-JsonResponse {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        [int]$StatusCode,
        [string]$StatusText,
        $Value,
        $Request = $null,
        [string]$ETag = "",
        [switch]$HeadOnly,
        [string]$ExtraHeadersText = "",
        [string]$CspNonce = ""
    )
    $json = ConvertTo-FastJson -Value $Value
    $body = [System.Text.Encoding]::UTF8.GetBytes($json)
    if ($null -ne $Request -and $body.Length -ge 512 -and (Test-AcceptsGzip -Request $Request)) {
        $gz = Compress-GzipBytes -Data $body
        if ($gz.Length -lt $body.Length) {
            Send-HttpResponse -Stream $Stream -StatusCode $StatusCode -StatusText $StatusText `
                -ContentType "application/json; charset=utf-8" -Body $gz -ContentEncoding "gzip" `
                -ETag $ETag -VaryAcceptEncoding -HeadOnly:$HeadOnly -ExtraHeadersText $ExtraHeadersText -CspNonce $CspNonce
            return
        }
    }
    Send-HttpResponse -Stream $Stream -StatusCode $StatusCode -StatusText $StatusText `
        -ContentType "application/json; charset=utf-8" -Body $body -ETag $ETag `
        -HeadOnly:$HeadOnly -ExtraHeadersText $ExtraHeadersText -CspNonce $CspNonce
}

function Send-CachedPayloadResponse {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        $Request,
        [string]$ContentType,
        $CacheEntry,
        [switch]$HeadOnly,
        [string]$CspNonce = ""
    )
    if (Test-IfNoneMatch -Request $Request -ETag $CacheEntry.ETag) {
        Send-NotModifiedResponse -Stream $Stream -ETag $CacheEntry.ETag -CspNonce $CspNonce
        return
    }
    $useGzip = (Test-AcceptsGzip -Request $Request) -and $null -ne $CacheEntry.GzipBytes -and ($CacheEntry.GzipBytes.Length -lt $CacheEntry.RawBytes.Length)
    if ($useGzip) {
        Send-HttpResponse -Stream $Stream -StatusCode 200 -StatusText "OK" -ContentType $ContentType `
            -Body $CacheEntry.GzipBytes -ContentEncoding "gzip" -ETag $CacheEntry.ETag -CacheControl "no-cache" -VaryAcceptEncoding -HeadOnly:$HeadOnly -CspNonce $CspNonce
    } else {
        Send-HttpResponse -Stream $Stream -StatusCode 200 -StatusText "OK" -ContentType $ContentType `
            -Body $CacheEntry.RawBytes -ETag $CacheEntry.ETag -CacheControl "no-cache" -VaryAcceptEncoding -HeadOnly:$HeadOnly -CspNonce $CspNonce
    }
}

function Send-PrivateHtmlBytesResponse {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        $Request,
        [byte[]]$HtmlBytes,
        [switch]$HeadOnly,
        [string]$ExtraHeadersText = "",
        [string]$CspNonce = ""
    )
    $useGzip = (Test-AcceptsGzip -Request $Request) -and $HtmlBytes.Length -ge 512
    if ($useGzip) {
        $gz = Compress-GzipBytes -Data $HtmlBytes
        if ($gz.Length -lt $HtmlBytes.Length) {
            Send-HttpResponse -Stream $Stream -StatusCode 200 -StatusText "OK" -ContentType "text/html; charset=utf-8" `
                -Body $gz -ContentEncoding "gzip" -CacheControl "private, no-store, no-cache, must-revalidate" `
                -VaryAcceptEncoding -HeadOnly:$HeadOnly -ExtraHeadersText $ExtraHeadersText -CspNonce $CspNonce
            return
        }
    }
    Send-HttpResponse -Stream $Stream -StatusCode 200 -StatusText "OK" -ContentType "text/html; charset=utf-8" `
        -Body $HtmlBytes -CacheControl "private, no-store, no-cache, must-revalidate" `
        -VaryAcceptEncoding -HeadOnly:$HeadOnly -ExtraHeadersText $ExtraHeadersText -CspNonce $CspNonce
}

function Send-UnauthorizedJson {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        [string]$CspNonce = ""
    )
    Send-JsonResponse -Stream $Stream -StatusCode 401 -StatusText "Unauthorized" -Value @{
        error = "Sesi tidak valid atau belum login. Silakan masukkan kode akses terlebih dahulu."
        unauthorized = $true
    } -CspNonce $CspNonce
}

function Send-ForbiddenJson {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        [string]$Message = "Akses ditolak.",
        [string]$CspNonce = ""
    )
    Send-JsonResponse -Stream $Stream -StatusCode 403 -StatusText "Forbidden" -Value @{
        error = $Message
        forbidden = $true
    } -CspNonce $CspNonce
}

function Send-AuthRedirect {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        [string]$CspNonce = ""
    )
    Send-HttpResponse -Stream $Stream -StatusCode 302 -StatusText "Found" -ContentType "" -Body ([byte[]]@()) `
        -CacheControl "no-store" -ExtraHeadersText "Location: /`r`n" -HeadOnly -CspNonce $CspNonce
}
