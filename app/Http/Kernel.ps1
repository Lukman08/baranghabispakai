function Resolve-HttpRoute {
    param(
        [string]$Method,
        [string]$Path
    )

    $effectiveMethod = if ($Method -eq "HEAD") { "GET" } else { $Method }
    $routes = $SyncState.Routes

    foreach ($r in $routes) {
        if ($r.Method -ne $effectiveMethod) { continue }
        if ($r.MatchType -eq "Exact" -and [string]::Equals($Path, $r.Path, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $r
        }
    }
    foreach ($r in $routes) {
        if ($r.Method -ne $effectiveMethod) { continue }
        if ($r.MatchType -eq "Prefix" -and $Path.StartsWith($r.Path, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $r
        }
    }
    return $null
}

function Invoke-HttpMiddlewarePipeline {
    param(
        $Context,
        [string[]]$MiddlewareList
    )

    foreach ($mw in @($MiddlewareList)) {
        if ([string]::IsNullOrWhiteSpace($mw)) { continue }
        $parts = $mw.Split(":")
        $name = $parts[0].ToLowerInvariant()
        $arg = if ($parts.Length -gt 1) { $parts[1] } else { "" }

        switch ($name) {
            "throttle" {
                $bucket = if ($arg) { $arg } else { "api" }
                if (-not (Invoke-RateLimiterMiddleware -Context $Context -Bucket $bucket)) { return $false }
            }
            "auth" {
                $mode = if ($arg) { $arg } else { "json" }
                if (-not (Invoke-AuthenticateMiddleware -Context $Context -ResponseMode $mode)) { return $false }
            }
            "csrf" {
                $mode = if ($arg) { $arg } else { "session" }
                if (-not (Invoke-VerifyCsrfTokenMiddleware -Context $Context -Mode $mode)) { return $false }
            }
        }
    }
    return $true
}

function Invoke-HttpKernel {
    param([System.Net.Sockets.TcpClient]$Client)

    $Client.NoDelay = $true
    $Client.ReceiveTimeout = 3000
    $Client.SendTimeout = 5000
    $stream = $null
    $ctx = $null

    try {
        $stream = $Client.GetStream()
        $request = Read-HttpRequest -Stream $stream
        if ($null -eq $request) { return }

        $remoteAddress = $Client.Client.RemoteEndPoint.Address
        if ($remoteAddress.IsIPv4MappedToIPv6) { $remoteAddress = $remoteAddress.MapToIPv4() }
        $remoteIpText = $remoteAddress.ToString()

        $ctx = [pscustomobject]@{
            Stream = $stream
            Request = $request
            IsHead = ($request.Method -eq "HEAD")
            RemoteAddress = $remoteAddress
            ClientIp = $remoteIpText
            CspNonce = ""
            Session = $null
        }

        # Global Middleware 1 & 2
        if (-not (Invoke-EnforceSecurityHeadersMiddleware -Context $ctx)) { return }
        if (-not (Invoke-EnsureLocalServerMiddleware -Context $ctx)) { return }

        $method = $request.Method
        $path = $request.Path

        if ($method -eq "OPTIONS") {
            Send-HttpResponse -Stream $stream -StatusCode 204 -StatusText "No Content" -ContentType "" -Body ([byte[]]@()) `
                -ExtraHeadersText "Allow: GET, HEAD, POST, DELETE, OPTIONS`r`n" -HeadOnly -CspNonce $ctx.CspNonce
            return
        }

        # Legacy canonical redirects (hanya rute yang masih relevan untuk Barang Habis Pakai)
        if ($method -in @("GET", "HEAD")) {
            if ($path -ieq "/index.html" -or $path -ieq "/index") {
                Send-HttpResponse -Stream $stream -StatusCode 302 -StatusText "Found" -ContentType "" -Body ([byte[]]@()) `
                    -ExtraHeadersText "Location: /`r`n" -HeadOnly -CspNonce $ctx.CspNonce
                return
            }
            if ($path -ieq "/login.html" -or $path -ieq "/login/") {
                Send-HttpResponse -Stream $stream -StatusCode 302 -StatusText "Found" -ContentType "" -Body ([byte[]]@()) `
                    -ExtraHeadersText "Location: /login`r`n" -HeadOnly -CspNonce $ctx.CspNonce
                return
            }
            if ($path -ieq "/pengendalian.html" -or $path -ieq "/pengendalian/") {
                Send-HttpResponse -Stream $stream -StatusCode 302 -StatusText "Found" -ContentType "" -Body ([byte[]]@()) `
                    -ExtraHeadersText "Location: /pengendalian`r`n" -HeadOnly -CspNonce $ctx.CspNonce
                return
            }
        }

        # Resolve valid session if cookie present
        $ctx.Session = Get-ValidAuthSession -Request $request -ClientIp $remoteIpText

        # Route Dispatch
        $route = Resolve-HttpRoute -Method $method -Path $path
        if ($null -eq $route) {
            if ($method -notin @("GET", "HEAD", "POST", "DELETE", "OPTIONS")) {
                $body = [System.Text.Encoding]::UTF8.GetBytes("Method not allowed.")
                Send-HttpResponse -Stream $stream -StatusCode 405 -StatusText "Method Not Allowed" -ContentType "text/plain; charset=utf-8" -Body $body -CspNonce $ctx.CspNonce
            } else {
                $body = [System.Text.Encoding]::UTF8.GetBytes("Not found.")
                Send-HttpResponse -Stream $stream -StatusCode 404 -StatusText "Not Found" -ContentType "text/plain; charset=utf-8" -Body $body -HeadOnly:$ctx.IsHead -CspNonce $ctx.CspNonce
            }
            return
        }

        if (-not (Invoke-HttpMiddlewarePipeline -Context $ctx -MiddlewareList $route.Middleware)) {
            return
        }

        & $route.Handler -Context $ctx
    } catch {
        $errMsg = $_.Exception.Message
        try { Write-ErrorLog -Context "HttpKernel" -Message $errMsg } catch {}
        if ($null -ne $stream) {
            $safeMsg = if ($errMsg -match 'dikunci|Excel|digunakan') {
                $errMsg
            } else {
                "Gagal memproses permintaan di server. Periksa log aplikasi jika masalah berlanjut."
            }
            try {
                $nonceVal = if ($null -ne $ctx) { $ctx.CspNonce } else { "" }
                Send-JsonResponse -Stream $stream -StatusCode 500 -StatusText "Internal Server Error" -Value @{ error = $safeMsg } -CspNonce $nonceVal
            } catch {}
        }
    } finally {
        if ($null -ne $stream) { try { $stream.Dispose() } catch {} }
        try { $Client.Close() } catch {}
    }
}
