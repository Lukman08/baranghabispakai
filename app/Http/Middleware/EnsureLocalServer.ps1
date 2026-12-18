function Invoke-EnsureLocalServerMiddleware {
    param($Context)

    $addr = $Context.RemoteAddress
    if ($null -eq $addr -or -not [System.Net.IPAddress]::IsLoopback($addr)) {
        Write-SecurityLog -Level "ALERT" -Code "REMOTE_IP_BLOCKED" -Ip $Context.ClientIp -Message "Koneksi non-loopback ditolak."
        Write-AuditLog -Event "HOST_REJECTED" -Ip $Context.ClientIp -Path $Context.Request.Path -Method $Context.Request.Method -Status 403 -Detail @{
            reason = "non_loopback_ip"
        }
        Send-ForbiddenJson -Stream $Context.Stream -Message "Akses ditolak. Aplikasi ini hanya berjalan di komputer server lokal." -CspNonce $Context.CspNonce
        return $false
    }

    $hostHdr = Get-RequestHeader -Request $Context.Request -Name "host"
    if (-not [string]::IsNullOrWhiteSpace($hostHdr)) {
        $hostOnly = $hostHdr.ToLowerInvariant()
        if ($hostOnly -match '^\[::1\](:\d+)?$') {
            return $true
        }
        $colonIdx = $hostOnly.IndexOf(":")
        $namePart = if ($colonIdx -ge 0) { $hostOnly.Substring(0, $colonIdx) } else { $hostOnly }
        $allowed = $SyncState.Config.Security.AllowedHostNames
        if ($namePart -notin $allowed) {
            Write-SecurityLog -Level "ALERT" -Code "HOST_HEADER_BLOCKED" -Ip $Context.ClientIp -Message "Host header tidak diizinkan: $hostHdr"
            Write-AuditLog -Event "HOST_REJECTED" -Ip $Context.ClientIp -Path $Context.Request.Path -Method $Context.Request.Method -Status 403 -Detail @{
                reason = "invalid_host_header"
                host = $hostHdr
            }
            Send-ForbiddenJson -Stream $Context.Stream -Message "Host header tidak diizinkan oleh kebijakan keamanan lokal." -CspNonce $Context.CspNonce
            return $false
        }
    }

    return $true
}
