function Purge-ExpiredSessionsUnlocked {
    param([int64]$NowTicks)
    $idleLimit = [TimeSpan]::FromMinutes($SyncState.Config.Security.SessionIdleMinutes).Ticks
    $absLimit = [TimeSpan]::FromHours($SyncState.Config.Security.SessionAbsoluteHours).Ticks
    $toRemove = New-Object System.Collections.Generic.List[string]

    foreach ($k in $SyncState.AuthSessions.Keys) {
        $sess = $SyncState.AuthSessions[$k]
        if ($null -eq $sess) {
            [void]$toRemove.Add([string]$k)
            continue
        }
        if (($NowTicks - [int64]$sess["LastSeenTicks"]) -gt $idleLimit -or
            ($NowTicks - [int64]$sess["CreatedTicks"]) -gt $absLimit) {
            [void]$toRemove.Add([string]$k)
        }
    }
    foreach ($rk in $toRemove) {
        $SyncState.AuthSessions.Remove($rk)
    }
}

function New-AuthSession {
    param(
        [string]$ClientIp,
        [string]$UaHash
    )

    $sessionId = Get-RandomHexBytes -ByteCount 32
    $csrfToken = Get-RandomHexBytes -ByteCount 32
    $nowTicks = [DateTime]::UtcNow.Ticks
    $maxConcurrent = [int]$SyncState.Config.Security.MaxConcurrentSessions

    [System.Threading.Monitor]::Enter($SyncState.AuthLock)
    try {
        Purge-ExpiredSessionsUnlocked -NowTicks $nowTicks

        while ($SyncState.AuthSessions.Count -ge $maxConcurrent) {
            $oldestKey = $null
            $oldestTick = [int64]::MaxValue
            foreach ($k in $SyncState.AuthSessions.Keys) {
                $s = $SyncState.AuthSessions[$k]
                if ($null -ne $s -and [int64]$s["LastSeenTicks"] -lt $oldestTick) {
                    $oldestTick = [int64]$s["LastSeenTicks"]
                    $oldestKey = [string]$k
                }
            }
            if ($null -ne $oldestKey) {
                $SyncState.AuthSessions.Remove($oldestKey)
            } else {
                break
            }
        }

        $SyncState.AuthSessions[$sessionId] = @{
            SessionId = $sessionId
            CsrfToken = $csrfToken
            CreatedTicks = $nowTicks
            LastSeenTicks = $nowTicks
            ClientIp = $ClientIp
            UaHash = $UaHash
            Profile = "pengendalian"
        }
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.AuthLock)
    }

    $cookieVal = New-SignedToken -Payload $sessionId
    return @{
        SessionId = $sessionId
        CookieValue = $cookieVal
        CsrfToken = $csrfToken
    }
}

function Get-ValidAuthSession {
    param(
        $Request,
        [string]$ClientIp
    )

    $cookieName = $SyncState.Config.Security.SessionCookieName
    $rawCookie = Get-RequestCookieValue -Request $Request -CookieName $cookieName
    if ([string]::IsNullOrWhiteSpace($rawCookie)) { return $null }

    $sessionId = Test-SignedToken -Token $rawCookie
    if ([string]::IsNullOrWhiteSpace($sessionId) -or $sessionId.Length -ne 64) {
        return $null
    }

    $nowTicks = [DateTime]::UtcNow.Ticks
    $idleLimit = [TimeSpan]::FromMinutes($SyncState.Config.Security.SessionIdleMinutes).Ticks
    $absLimit = [TimeSpan]::FromHours($SyncState.Config.Security.SessionAbsoluteHours).Ticks
    $uaHash = Get-RequestUaHash -Request $Request

    [System.Threading.Monitor]::Enter($SyncState.AuthLock)
    try {
        if (-not $SyncState.AuthSessions.ContainsKey($sessionId)) { return $null }
        $sess = $SyncState.AuthSessions[$sessionId]
        if ($null -eq $sess) { return $null }

        if (($nowTicks - [int64]$sess["LastSeenTicks"]) -gt $idleLimit -or
            ($nowTicks - [int64]$sess["CreatedTicks"]) -gt $absLimit) {
            $SyncState.AuthSessions.Remove($sessionId)
            return $null
        }
        if (-not [string]::IsNullOrWhiteSpace($ClientIp) -and $sess["ClientIp"] -ne $ClientIp) {
            return $null
        }
        if (-not (Test-ConstantTimeEquals -A ([string]$sess["UaHash"]) -B $uaHash)) {
            return $null
        }

        $sess["LastSeenTicks"] = $nowTicks
        return @{
            SessionId = $sessionId
            CsrfToken = [string]$sess["CsrfToken"]
            Profile = [string]$sess["Profile"]
            ClientIp = [string]$sess["ClientIp"]
        }
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.AuthLock)
    }
}

function Remove-AuthSession {
    param($Request)
    $cookieName = $SyncState.Config.Security.SessionCookieName
    $rawCookie = Get-RequestCookieValue -Request $Request -CookieName $cookieName
    if ([string]::IsNullOrWhiteSpace($rawCookie)) { return }

    $sessionId = Test-SignedToken -Token $rawCookie
    if ([string]::IsNullOrWhiteSpace($sessionId)) { return }

    [System.Threading.Monitor]::Enter($SyncState.AuthLock)
    try {
        if ($SyncState.AuthSessions.ContainsKey($sessionId)) {
            $SyncState.AuthSessions.Remove($sessionId)
        }
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.AuthLock)
    }
}

function New-PreAuthCsrfPair {
    $rawToken = Get-RandomHexBytes -ByteCount 32
    $signedCookie = New-SignedToken -Payload $rawToken
    return @{
        Token = $rawToken
        CookieValue = $signedCookie
    }
}

function Test-PreAuthCsrfPair {
    param(
        [string]$CookieValue,
        [string]$HeaderToken
    )
    if ([string]::IsNullOrWhiteSpace($CookieValue) -or [string]::IsNullOrWhiteSpace($HeaderToken)) {
        return $false
    }
    $verifiedPayload = Test-SignedToken -Token $CookieValue
    if ([string]::IsNullOrWhiteSpace($verifiedPayload) -or $verifiedPayload.Length -ne 64) {
        return $false
    }
    return (Test-ConstantTimeEquals -A $verifiedPayload -B $HeaderToken.Trim())
}

function Get-AuthIpLockRemainingSec {
    param([string]$ClientIp)
    if ([string]::IsNullOrWhiteSpace($ClientIp)) { return 0 }
    $nowTicks = [DateTime]::UtcNow.Ticks
    $resetWindow = [TimeSpan]::FromMinutes($SyncState.Config.Security.LockoutResetMinutes).Ticks

    [System.Threading.Monitor]::Enter($SyncState.AuthLock)
    try {
        if (-not $SyncState.AuthFailures.ContainsKey($ClientIp)) { return 0 }
        $entry = $SyncState.AuthFailures[$ClientIp]
        if ([int64]$entry["LockUntilTicks"] -gt $nowTicks) {
            return [int][math]::Ceiling(([int64]$entry["LockUntilTicks"] - $nowTicks) / [double][TimeSpan]::TicksPerSecond)
        }
        if ([int64]$entry["LockUntilTicks"] -gt 0 -and [int64]$entry["LockUntilTicks"] -le $nowTicks) {
            if (($nowTicks - [int64]$entry["LastFailTicks"]) -gt $resetWindow) {
                $SyncState.AuthFailures.Remove($ClientIp)
            } else {
                $entry["LockUntilTicks"] = 0L
            }
        }
        return 0
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.AuthLock)
    }
}

function Register-AuthIpFailure {
    param([string]$ClientIp)
    $nowTicks = [DateTime]::UtcNow.Ticks
    $resetWindow = [TimeSpan]::FromMinutes($SyncState.Config.Security.LockoutResetMinutes).Ticks
    $tiers = $SyncState.Config.Security.LockoutTiers

    [System.Threading.Monitor]::Enter($SyncState.AuthLock)
    try {
        $count = 1
        if ($SyncState.AuthFailures.ContainsKey($ClientIp)) {
            $prev = $SyncState.AuthFailures[$ClientIp]
            if (($nowTicks - [int64]$prev["LastFailTicks"]) -lt $resetWindow) {
                $count = [int]$prev["Count"] + 1
            }
        }

        $lockUntil = 0L
        $retryAfter = 0
        foreach ($tier in $tiers) {
            if ($count -ge [int]$tier["Attempts"]) {
                $retryAfter = [int]$tier["Seconds"]
                $lockUntil = $nowTicks + ([TimeSpan]::FromSeconds($retryAfter).Ticks)
                break
            }
        }

        $SyncState.AuthFailures[$ClientIp] = @{
            Count = $count
            LastFailTicks = $nowTicks
            LockUntilTicks = $lockUntil
        }

        return @{
            Count = $count
            Remaining = [math]::Max(0, 5 - $count)
            RetryAfter = $retryAfter
        }
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.AuthLock)
    }
}

function Clear-AuthIpFailure {
    param([string]$ClientIp)
    if ([string]::IsNullOrWhiteSpace($ClientIp)) { return }
    [System.Threading.Monitor]::Enter($SyncState.AuthLock)
    try {
        if ($SyncState.AuthFailures.ContainsKey($ClientIp)) {
            $SyncState.AuthFailures.Remove($ClientIp)
        }
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.AuthLock)
    }
}

function New-AuthChallenge {
    param(
        [string]$ClientIp,
        [string]$UaHash,
        [string]$CsrfToken,
        [string]$Mode,
        [string]$Salt,
        [int]$Iterations
    )

    $challengeId = Get-RandomHexBytes -ByteCount 16
    $nonce = Get-RandomHexBytes -ByteCount 32
    $nowTicks = [DateTime]::UtcNow.Ticks
    $ttlTicks = [TimeSpan]::FromSeconds(60).Ticks

    [System.Threading.Monitor]::Enter($SyncState.AuthLock)
    try {
        $expiredKeys = New-Object System.Collections.Generic.List[string]
        foreach ($k in $SyncState.AuthChallenges.Keys) {
            $entry = $SyncState.AuthChallenges[$k]
            if ($null -eq $entry -or ($nowTicks - [int64]$entry["CreatedTicks"]) -gt $ttlTicks) {
                [void]$expiredKeys.Add([string]$k)
            }
        }
        foreach ($ek in $expiredKeys) {
            $SyncState.AuthChallenges.Remove($ek)
        }

        while ($SyncState.AuthChallenges.Count -ge 64) {
            $oldestKey = $null
            $oldestTicks = [int64]::MaxValue
            foreach ($k in $SyncState.AuthChallenges.Keys) {
                $entry = $SyncState.AuthChallenges[$k]
                if ($null -ne $entry -and [int64]$entry["CreatedTicks"] -lt $oldestTicks) {
                    $oldestTicks = [int64]$entry["CreatedTicks"]
                    $oldestKey = [string]$k
                }
            }
            if ($null -ne $oldestKey) {
                $SyncState.AuthChallenges.Remove($oldestKey)
            } else {
                break
            }
        }

        $SyncState.AuthChallenges[$challengeId] = @{
            Nonce = $nonce
            ClientIp = $ClientIp
            UaHash = $UaHash
            CsrfToken = $CsrfToken
            Mode = $Mode
            CreatedTicks = $nowTicks
        }
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.AuthLock)
    }

    return @{
        challengeId = $challengeId
        challenge = $nonce
        mode = $Mode
        salt = $Salt
        iterations = $Iterations
    }
}

function Resolve-AndConsumeAuthChallenge {
    param(
        [string]$ChallengeId,
        [string]$ClientIp,
        [string]$UaHash,
        [string]$CsrfToken
    )

    if ([string]::IsNullOrWhiteSpace($ChallengeId)) { return $null }
    $nowTicks = [DateTime]::UtcNow.Ticks
    $ttlTicks = [TimeSpan]::FromSeconds(60).Ticks
    $ch = $null

    [System.Threading.Monitor]::Enter($SyncState.AuthLock)
    try {
        if (-not $SyncState.AuthChallenges.ContainsKey($ChallengeId)) {
            return $null
        }
        $ch = $SyncState.AuthChallenges[$ChallengeId]
        $SyncState.AuthChallenges.Remove($ChallengeId)
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.AuthLock)
    }

    if ($null -eq $ch) { return $null }
    if (($nowTicks - [int64]$ch["CreatedTicks"]) -gt $ttlTicks) { return $null }
    if (-not [string]::IsNullOrWhiteSpace($ClientIp) -and [string]$ch["ClientIp"] -ne $ClientIp) { return $null }
    if (-not (Test-ConstantTimeEquals -A ([string]$ch["UaHash"]) -B $UaHash)) { return $null }
    if (-not (Test-ConstantTimeEquals -A ([string]$ch["CsrfToken"]) -B $CsrfToken)) { return $null }

    return $ch
}
