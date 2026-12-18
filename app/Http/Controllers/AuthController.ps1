function Invoke-LoginPage {
    param($Context)

    $qp = Parse-QueryParams -QueryText $Context.Request.Query
    if ($null -ne $Context.Session -and -not $qp.ContainsKey("sleep")) {
        Send-HttpResponse -Stream $Context.Stream -StatusCode 302 -StatusText "Found" -ContentType "" -Body ([byte[]]@()) `
            -CacheControl "no-store" -ExtraHeadersText "Location: /pengendalian`r`n" -HeadOnly -CspNonce $Context.CspNonce
        return
    }

    $csrfPair = New-PreAuthCsrfPair
    $csrfCookieName = $SyncState.Config.Security.CsrfCookieName
    $cookieHeader = "Set-Cookie: $csrfCookieName=$($csrfPair.CookieValue); Path=/; HttpOnly; SameSite=Strict`r`n"

    $htmlBytes = Render-ViewHtmlBytes -ViewRelativePath "auth/login.html" -Tokens @{
        CSP_NONCE = $Context.CspNonce
        CSRF_TOKEN = $csrfPair.Token
        APP_NAME = $SyncState.Config.App.Name
        APP_VERSION = $SyncState.Config.App.Version
        APP_PORT = [string]$SyncState.Port
    }
    if ($null -eq $htmlBytes) {
        $notFound = [System.Text.Encoding]::UTF8.GetBytes("View auth/login.html tidak ditemukan.")
        Send-HttpResponse -Stream $Context.Stream -StatusCode 404 -StatusText "Not Found" -ContentType "text/plain; charset=utf-8" -Body $notFound -HeadOnly:$Context.IsHead -CspNonce $Context.CspNonce
        return
    }
    Send-PrivateHtmlBytesResponse -Stream $Context.Stream -Request $Context.Request -HtmlBytes $htmlBytes -HeadOnly:$Context.IsHead -ExtraHeadersText $cookieHeader -CspNonce $Context.CspNonce
}

function Invoke-AuthStatus {
    param($Context)

    $sess = $Context.Session
    $val = if ($null -ne $sess) {
        @{
            authenticated = $true
            profile = "pengendalian"
            localOnly = $true
            csrfToken = $sess["CsrfToken"]
        }
    } else {
        @{
            authenticated = $false
            profile = ""
            localOnly = $true
        }
    }
    Send-JsonResponse -Stream $Context.Stream -StatusCode 200 -StatusText "OK" -Value $val -HeadOnly:$Context.IsHead -CspNonce $Context.CspNonce
}

function Invoke-AuthChallenge {
    param($Context)

    $clientIp = $Context.ClientIp
    $lockRem = Get-AuthIpLockRemainingSec -ClientIp $clientIp
    if ($lockRem -gt 0) {
        Send-JsonResponse -Stream $Context.Stream -StatusCode 429 -StatusText "Too Many Requests" -Value @{
            error = "Terlalu banyak percobaan salah. Coba lagi dalam $lockRem detik."
            retryAfter = $lockRem
        } -CspNonce $Context.CspNonce
        return
    }

    $params = Get-AccessCodeChallengeParams
    if ($null -eq $params) {
        Send-JsonResponse -Stream $Context.Stream -StatusCode 503 -StatusText "Service Unavailable" -Value @{
            error = "Kode akses belum dikonfigurasi. Jalankan artisan.ps1 auth:set-code."
        } -CspNonce $Context.CspNonce
        return
    }

    $uaHash = Get-RequestUaHash -Request $Context.Request
    $csrfHeader = (Get-RequestHeader -Request $Context.Request -Name "x-csrf-token").Trim()
    $challenge = New-AuthChallenge -ClientIp $clientIp -UaHash $uaHash -CsrfToken $csrfHeader `
        -Mode $params.Mode -Salt $params.Salt -Iterations ([int]$params.Iterations)

    Send-JsonResponse -Stream $Context.Stream -StatusCode 200 -StatusText "OK" -Value $challenge -CspNonce $Context.CspNonce
}

function Invoke-AuthLogin {
    param($Context)

    $clientIp = $Context.ClientIp
    $lockRem = Get-AuthIpLockRemainingSec -ClientIp $clientIp
    if ($lockRem -gt 0) {
        Write-AuditLog -Event "AUTH_LOCKOUT" -Ip $clientIp -Path "/api/auth/login" -Method "POST" -Status 429 -Detail @{ retryAfter = $lockRem }
        Send-JsonResponse -Stream $Context.Stream -StatusCode 429 -StatusText "Too Many Requests" -Value @{
            error = "Terlalu banyak percobaan salah. Coba lagi dalam $lockRem detik."
            retryAfter = $lockRem
        } -CspNonce $Context.CspNonce
        return
    }

    try {
        $payloadText = [System.Text.Encoding]::UTF8.GetString($Context.Request.Body)
        $payload = ConvertFrom-FastJson -JsonText $payloadText
        $challengeId = ([string](Get-ObjProp $payload "challengeId")).Trim()
        $proof = ([string](Get-ObjProp $payload "proof")).Trim().ToLowerInvariant()
        $plainCode = [string](Get-ObjProp $payload "code")

        if (-not [string]::IsNullOrEmpty($plainCode) -or [string]::IsNullOrWhiteSpace($challengeId) -or [string]::IsNullOrWhiteSpace($proof)) {
            Send-JsonResponse -Stream $Context.Stream -StatusCode 400 -StatusText "Bad Request" -Value @{
                error = "Protokol autentikasi tidak valid. Muat ulang halaman login."
            } -CspNonce $Context.CspNonce
            return
        }

        if ($challengeId -notmatch '^[0-9a-fA-F]{32}$' -or $proof -notmatch '^[0-9a-f]{64}$') {
            Send-JsonResponse -Stream $Context.Stream -StatusCode 400 -StatusText "Bad Request" -Value @{
                error = "Format bukti autentikasi tidak valid."
            } -CspNonce $Context.CspNonce
            return
        }

        $uaHash = Get-RequestUaHash -Request $Context.Request
        $csrfHeader = (Get-RequestHeader -Request $Context.Request -Name "x-csrf-token").Trim()
        $ch = Resolve-AndConsumeAuthChallenge -ChallengeId $challengeId -ClientIp $clientIp -UaHash $uaHash -CsrfToken $csrfHeader
        if ($null -eq $ch) {
            Send-JsonResponse -Stream $Context.Stream -StatusCode 401 -StatusText "Unauthorized" -Value @{
                error = "Tantangan autentikasi kedaluwarsa atau sudah digunakan. Silakan coba lagi."
            } -CspNonce $Context.CspNonce
            return
        }

        $params = Get-AccessCodeChallengeParams
        if ($null -eq $params) {
            Send-JsonResponse -Stream $Context.Stream -StatusCode 503 -StatusText "Service Unavailable" -Value @{
                error = "Kode akses belum dikonfigurasi. Jalankan artisan.ps1 auth:set-code."
            } -CspNonce $Context.CspNonce
            return
        }

        $expectedProof = Get-HmacSha256HexFromKeyBytes -KeyBytes $params.KeyBytes -Message ("$($ch.Nonce):$csrfHeader")
        if (Test-ConstantTimeEquals -A $proof -B $expectedProof.ToLowerInvariant()) {
            Clear-AuthIpFailure -ClientIp $clientIp
            Remove-AuthSession -Request $Context.Request
            $newSess = New-AuthSession -ClientIp $clientIp -UaHash $uaHash

            $sessCookieName = $SyncState.Config.Security.SessionCookieName
            $maxAgeSec = [int]$SyncState.Config.Security.SessionAbsoluteHours * 3600
            $cookieHeader = "Set-Cookie: $sessCookieName=$($newSess.CookieValue); Path=/; Max-Age=$maxAgeSec; HttpOnly; SameSite=Strict`r`n"

            Write-AuditLog -Event "AUTH_LOGIN_SUCCESS" -Ip $clientIp -Path "/api/auth/login" -Method "POST" -Status 200 -Detail @{
                sessionIdPrefix = $newSess.SessionId.Substring(0, 8)
                challengeMode = $params.Mode
            }

            Send-JsonResponse -Stream $Context.Stream -StatusCode 200 -StatusText "OK" -Value @{
                ok = $true
                profile = "pengendalian"
                redirect = "/pengendalian"
                csrfToken = $newSess.CsrfToken
            } -ExtraHeadersText $cookieHeader -CspNonce $Context.CspNonce
        } else {
            Start-Sleep -Milliseconds 350
            $failInfo = Register-AuthIpFailure -ClientIp $clientIp
            if ($failInfo.RetryAfter -gt 0) {
                Write-SecurityLog -Level "WARN" -Code "AUTH_LOCKOUT" -Ip $clientIp -Message "Failures=$($failInfo.Count) RetryAfter=$($failInfo.RetryAfter)s"
                Write-AuditLog -Event "AUTH_LOCKOUT" -Ip $clientIp -Path "/api/auth/login" -Method "POST" -Status 429 -Detail @{
                    attempts = $failInfo.Count
                    retryAfter = $failInfo.RetryAfter
                }
                Send-JsonResponse -Stream $Context.Stream -StatusCode 429 -StatusText "Too Many Requests" -Value @{
                    error = "Terlalu banyak percobaan salah. Coba lagi dalam $($failInfo.RetryAfter) detik."
                    retryAfter = $failInfo.RetryAfter
                } -CspNonce $Context.CspNonce
            } else {
                Write-SecurityLog -Level "WARN" -Code "AUTH_FAILED" -Ip $clientIp -Message "Failures=$($failInfo.Count) Remaining=$($failInfo.Remaining)"
                Write-AuditLog -Event "AUTH_LOGIN_FAILED" -Ip $clientIp -Path "/api/auth/login" -Method "POST" -Status 401 -Detail @{
                    attempts = $failInfo.Count
                    remaining = $failInfo.Remaining
                }
                Send-JsonResponse -Stream $Context.Stream -StatusCode 401 -StatusText "Unauthorized" -Value @{
                    error = "Kode akses salah. Sisa percobaan: $($failInfo.Remaining)."
                    remainingAttempts = $failInfo.Remaining
                } -CspNonce $Context.CspNonce
            }
        }
    } catch {
        Send-JsonResponse -Stream $Context.Stream -StatusCode 400 -StatusText "Bad Request" -Value @{
            error = "Permintaan login tidak valid."
        } -CspNonce $Context.CspNonce
    }
}

function Invoke-AuthLogout {
    param($Context)

    Remove-AuthSession -Request $Context.Request
    $sessCookieName = $SyncState.Config.Security.SessionCookieName
    $clearCookie = "Set-Cookie: $sessCookieName=; Path=/; Max-Age=0; HttpOnly; SameSite=Strict`r`n"
    Write-AuditLog -Event "AUTH_LOGOUT" -Ip $Context.ClientIp -Path "/api/auth/logout" -Method "POST" -Status 200 -Detail @{}
    Send-JsonResponse -Stream $Context.Stream -StatusCode 200 -StatusText "OK" -Value @{ ok = $true } -ExtraHeadersText $clearCookie -CspNonce $Context.CspNonce
}
