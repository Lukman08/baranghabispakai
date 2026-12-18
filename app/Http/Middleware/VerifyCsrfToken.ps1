function Invoke-VerifyCsrfTokenMiddleware {
    param(
        $Context,
        [string]$Mode = "session"
    )

    $req = $Context.Request
    $method = $req.Method
    if ($method -notin @("POST", "PUT", "PATCH", "DELETE")) {
        return $true
    }

    # 1. Sec-Fetch-Site check
    $sfs = (Get-RequestHeader -Request $req -Name "sec-fetch-site").ToLowerInvariant()
    if (-not [string]::IsNullOrWhiteSpace($sfs) -and $sfs -notin @("same-origin", "none")) {
        Write-AuditLog -Event "CSRF_REJECTED" -Ip $Context.ClientIp -Path $req.Path -Method $method -Status 403 -Detail @{ reason = "sec_fetch_site"; value = $sfs }
        Send-ForbiddenJson -Stream $Context.Stream -Message "Permintaan lintas situs diblokir (Sec-Fetch-Site)." -CspNonce $Context.CspNonce
        return $false
    }

    # 2. Origin / Host check
    $hostHdr = (Get-RequestHeader -Request $req -Name "host").ToLowerInvariant()
    $origin = Get-RequestHeader -Request $req -Name "origin"
    if (-not [string]::IsNullOrWhiteSpace($origin)) {
        if ($origin -eq "null") {
            Write-AuditLog -Event "CSRF_REJECTED" -Ip $Context.ClientIp -Path $req.Path -Method $method -Status 403 -Detail @{ reason = "origin_null" }
            Send-ForbiddenJson -Stream $Context.Stream -Message "Origin tidak valid." -CspNonce $Context.CspNonce
            return $false
        }
        if ($origin -match '^https?://([^/]+)') {
            $originHost = $Matches[1].ToLowerInvariant()
            if ($hostHdr -and $originHost -ne $hostHdr) {
                Write-AuditLog -Event "CSRF_REJECTED" -Ip $Context.ClientIp -Path $req.Path -Method $method -Status 403 -Detail @{ reason = "origin_mismatch"; origin = $originHost }
                Send-ForbiddenJson -Stream $Context.Stream -Message "Origin tidak cocok dengan host server." -CspNonce $Context.CspNonce
                return $false
            }
        } else {
            Send-ForbiddenJson -Stream $Context.Stream -Message "Format Origin tidak valid." -CspNonce $Context.CspNonce
            return $false
        }
    }

    # 3. X-Requested-With check
    $xrw = Get-RequestHeader -Request $req -Name "x-requested-with"
    if ($xrw -ne "XMLHttpRequest") {
        Write-AuditLog -Event "CSRF_REJECTED" -Ip $Context.ClientIp -Path $req.Path -Method $method -Status 403 -Detail @{ reason = "missing_xrw" }
        Send-ForbiddenJson -Stream $Context.Stream -Message "Header keamanan X-Requested-With tidak ditemukan." -CspNonce $Context.CspNonce
        return $false
    }

    # 4. Token verification
    $headerCsrf = Get-RequestHeader -Request $req -Name "x-csrf-token"
    if ($Mode -eq "preauth") {
        $csrfCookieName = $SyncState.Config.Security.CsrfCookieName
        $cookieCsrf = Get-RequestCookieValue -Request $req -CookieName $csrfCookieName
        if (-not (Test-PreAuthCsrfPair -CookieValue $cookieCsrf -HeaderToken $headerCsrf)) {
            Write-SecurityLog -Level "WARN" -Code "CSRF_PREAUTH_FAIL" -Ip $Context.ClientIp -Message "Path=$($req.Path)"
            Write-AuditLog -Event "CSRF_REJECTED" -Ip $Context.ClientIp -Path $req.Path -Method $method -Status 403 -Detail @{ reason = "preauth_token_mismatch" }
            Send-ForbiddenJson -Stream $Context.Stream -Message "Token keamanan CSRF login tidak valid atau kedaluwarsa. Muat ulang halaman login." -CspNonce $Context.CspNonce
            return $false
        }
        return $true
    }

    $sess = $Context.Session
    if ($null -eq $sess -or [string]::IsNullOrWhiteSpace([string]$sess["CsrfToken"])) {
        Send-UnauthorizedJson -Stream $Context.Stream -CspNonce $Context.CspNonce
        return $false
    }
    if (-not (Test-ConstantTimeEquals -A ([string]$sess["CsrfToken"]) -B $headerCsrf)) {
        Write-SecurityLog -Level "WARN" -Code "CSRF_SESSION_FAIL" -Ip $Context.ClientIp -Message "Path=$($req.Path)"
        Write-AuditLog -Event "CSRF_REJECTED" -Ip $Context.ClientIp -Path $req.Path -Method $method -Status 403 -Detail @{ reason = "session_token_mismatch" }
        Send-ForbiddenJson -Stream $Context.Stream -Message "Token CSRF sesi tidak valid. Silakan muat ulang halaman." -CspNonce $Context.CspNonce
        return $false
    }

    return $true
}
