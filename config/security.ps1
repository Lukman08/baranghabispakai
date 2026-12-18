function Get-SecurityConfig {
    param(
        [string]$RootPath,
        [hashtable]$EnvMap
    )

    $storageDir = Join-Path $RootPath "storage"
    $frameworkDir = Join-Path $storageDir "framework"
    $logsDir = Join-Path $storageDir "logs"

    $sessionCookie = if ($EnvMap.ContainsKey("SESSION_COOKIE_NAME") -and -not [string]::IsNullOrWhiteSpace($EnvMap["SESSION_COOKIE_NAME"])) {
        ([string]$EnvMap["SESSION_COOKIE_NAME"]).Trim()
    } else { "bhp_sess" }

    $csrfCookie = if ($EnvMap.ContainsKey("CSRF_COOKIE_NAME") -and -not [string]::IsNullOrWhiteSpace($EnvMap["CSRF_COOKIE_NAME"])) {
        ([string]$EnvMap["CSRF_COOKIE_NAME"]).Trim()
    } else { "bhp_csrf" }

    $legacyHash = if ($EnvMap.ContainsKey("AUTH_LEGACY_SHA256")) {
        ([string]$EnvMap["AUTH_LEGACY_SHA256"]).Trim().ToLowerInvariant()
    } else { "" }

    return @{
        LoopbackOnly = $true
        AllowedHostNames = @("localhost", "127.0.0.1", "[::1]")
        SessionCookieName = $sessionCookie
        CsrfCookieName = $csrfCookie
        SessionIdleMinutes = (Get-EnvIntValue -EnvMap $EnvMap -Key "SESSION_IDLE_MINUTES" -DefaultValue 10 -MinValue 1 -MaxValue 240)
        SessionAbsoluteHours = (Get-EnvIntValue -EnvMap $EnvMap -Key "SESSION_ABSOLUTE_HOURS" -DefaultValue 8 -MinValue 1 -MaxValue 24)
        MaxConcurrentSessions = (Get-EnvIntValue -EnvMap $EnvMap -Key "SESSION_MAX_CONCURRENT" -DefaultValue 20 -MinValue 1 -MaxValue 200)
        Pbkdf2Iterations = (Get-EnvIntValue -EnvMap $EnvMap -Key "AUTH_PBKDF2_ITERATIONS" -DefaultValue 100000 -MinValue 10000 -MaxValue 500000)
        LegacySha256Hash = $legacyHash
        CredentialsPath = (Join-Path $frameworkDir "credentials.json")
        AuditLogPath = (Join-Path $logsDir "audit.log")
        SecurityLogPath = (Join-Path $logsDir "security.log")
        ErrorLogPath = (Join-Path $logsDir "error.log")
        StartupErrorLogPath = (Join-Path $logsDir "startup-error.log")
        ActivePortPath = (Join-Path $frameworkDir "active-port.txt")
        LockoutTiers = @(
            @{ Attempts = 10; Seconds = 600 },
            @{ Attempts = 8; Seconds = 180 },
            @{ Attempts = 5; Seconds = 60 }
        )
        LockoutResetMinutes = 30
        RateLimits = @{
            api = (Get-EnvIntValue -EnvMap $EnvMap -Key "RATE_LIMIT_API_PER_MIN" -DefaultValue 120 -MinValue 10 -MaxValue 2000)
            auth = (Get-EnvIntValue -EnvMap $EnvMap -Key "RATE_LIMIT_AUTH_PER_MIN" -DefaultValue 20 -MinValue 3 -MaxValue 100)
            import = (Get-EnvIntValue -EnvMap $EnvMap -Key "RATE_LIMIT_IMPORT_PER_MIN" -DefaultValue 10 -MinValue 2 -MaxValue 100)
        }
        MaxHeaderBytes = 16384
        MaxBodyBytes = (Get-EnvIntValue -EnvMap $EnvMap -Key "MAX_BODY_BYTES" -DefaultValue 10485760 -MinValue 1048576 -MaxValue 52428800)
        XlsxLimits = @{
            MaxEntries = 100
            MaxEntryBytes = 15728640
            MaxTotalUncompressedBytes = 31457280
        }
        PublicAssets = @(
            "js/theme-init.js",
            "css/login.css",
            "js/login.js"
        )
        ProtectedAssets = @(
            "css/consumables.css",
            "js/consumables.js"
        )
    }
}
