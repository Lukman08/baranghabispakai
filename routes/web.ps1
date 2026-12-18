function Get-WebRoutes {
    return @(
        @{
            Method = "GET"
            MatchType = "Exact"
            Path = "/"
            Handler = "Invoke-LoginPage"
            Middleware = @()
        },
        @{
            Method = "GET"
            MatchType = "Exact"
            Path = "/login"
            Handler = "Invoke-LoginPage"
            Middleware = @()
        },
        @{
            Method = "GET"
            MatchType = "Exact"
            Path = "/pengendalian"
            Handler = "Invoke-DashboardPage"
            Middleware = @("auth:redirect")
        },
        @{
            Method = "GET"
            MatchType = "Prefix"
            Path = "/assets/"
            Handler = "Invoke-ServeAsset"
            Middleware = @()
        }
    )
}
