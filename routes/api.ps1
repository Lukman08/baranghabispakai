function Get-ApiRoutes {
    return @(
        @{
            Method = "GET"
            MatchType = "Exact"
            Path = "/api/health"
            Handler = "Invoke-HealthCheck"
            Middleware = @("throttle:api")
        },
        @{
            Method = "GET"
            MatchType = "Exact"
            Path = "/api/server-info"
            Handler = "Invoke-HealthCheck"
            Middleware = @("throttle:api")
        },
        @{
            Method = "GET"
            MatchType = "Exact"
            Path = "/api/auth/status"
            Handler = "Invoke-AuthStatus"
            Middleware = @("throttle:api")
        },
        @{
            Method = "POST"
            MatchType = "Exact"
            Path = "/api/auth/challenge"
            Handler = "Invoke-AuthChallenge"
            Middleware = @("throttle:auth", "csrf:preauth")
        },
        @{
            Method = "POST"
            MatchType = "Exact"
            Path = "/api/auth/login"
            Handler = "Invoke-AuthLogin"
            Middleware = @("throttle:auth", "csrf:preauth")
        },
        @{
            Method = "POST"
            MatchType = "Exact"
            Path = "/api/auth/logout"
            Handler = "Invoke-AuthLogout"
            Middleware = @("throttle:api", "auth:json", "csrf:session")
        },
        @{
            Method = "GET"
            MatchType = "Exact"
            Path = "/api/consumables/items"
            Handler = "Invoke-ListConsumables"
            Middleware = @("throttle:api", "auth:json")
        },
        @{
            Method = "POST"
            MatchType = "Exact"
            Path = "/api/consumables/items"
            Handler = "Invoke-SaveConsumable"
            Middleware = @("throttle:api", "auth:json", "csrf:session")
        },
        @{
            Method = "DELETE"
            MatchType = "Prefix"
            Path = "/api/consumables/items/"
            Handler = "Invoke-DeleteConsumable"
            Middleware = @("throttle:api", "auth:json", "csrf:session")
        },
        @{
            Method = "POST"
            MatchType = "Exact"
            Path = "/api/consumables/import"
            Handler = "Invoke-ImportConsumables"
            Middleware = @("throttle:import", "auth:json", "csrf:session")
        },
        @{
            Method = "GET"
            MatchType = "Exact"
            Path = "/api/consumables/export"
            Handler = "Invoke-ExportConsumablesCsv"
            Middleware = @("throttle:api", "auth:json")
        },
        @{
            Method = "GET"
            MatchType = "Exact"
            Path = "/api/consumables/backups"
            Handler = "Invoke-ListBackups"
            Middleware = @("throttle:api", "auth:json")
        },
        @{
            Method = "POST"
            MatchType = "Exact"
            Path = "/api/consumables/backups"
            Handler = "Invoke-CreateBackup"
            Middleware = @("throttle:api", "auth:json", "csrf:session")
        }
    )
}
