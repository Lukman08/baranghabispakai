function Invoke-RateLimiterMiddleware {
    param(
        $Context,
        [string]$Bucket = "api"
    )

    $limits = $SyncState.Config.Security.RateLimits
    $maxPerMin = if ($limits.ContainsKey($Bucket)) { [int]$limits[$Bucket] } else { 120 }
    $key = "$Bucket|$($Context.ClientIp)"
    $nowTicks = [DateTime]::UtcNow.Ticks
    $windowTicks = [TimeSpan]::FromMinutes(1).Ticks

    $blocked = $false
    $retryAfter = 60

    [System.Threading.Monitor]::Enter($SyncState.RateLock)
    try {
        if (-not $SyncState.RateWindows.ContainsKey($key)) {
            $SyncState.RateWindows[$key] = New-Object System.Collections.Generic.List[int64]
        }
        $list = $SyncState.RateWindows[$key]
        for ($i = $list.Count - 1; $i -ge 0; $i--) {
            if (($nowTicks - $list[$i]) -gt $windowTicks) {
                $list.RemoveAt($i)
            }
        }
        if ($list.Count -ge $maxPerMin) {
            $blocked = $true
            $oldest = $list[0]
            $elapsedSec = ([double]($nowTicks - $oldest)) / [double][TimeSpan]::TicksPerSecond
            $retryAfter = [math]::Max(1, [int][math]::Ceiling(60.0 - $elapsedSec))
        } else {
            [void]$list.Add($nowTicks)
        }
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.RateLock)
    }

    if ($blocked) {
        Write-SecurityLog -Level "WARN" -Code "RATE_LIMITED" -Ip $Context.ClientIp -Message "Bucket=$Bucket Path=$($Context.Request.Path) RetryAfter=$retryAfter"
        Write-AuditLog -Event "RATE_LIMITED" -Ip $Context.ClientIp -Path $Context.Request.Path -Method $Context.Request.Method -Status 429 -Detail @{
            bucket = $Bucket
            retryAfter = $retryAfter
        }
        Send-JsonResponse -Stream $Context.Stream -StatusCode 429 -StatusText "Too Many Requests" -Value @{
            error = "Terlalu banyak permintaan dalam waktu singkat. Coba lagi dalam $retryAfter detik."
            retryAfter = $retryAfter
        } -ExtraHeadersText "Retry-After: $retryAfter`r`n" -CspNonce $Context.CspNonce
        return $false
    }

    return $true
}
