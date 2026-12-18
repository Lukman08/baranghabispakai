function Invoke-HealthCheck {
    param($Context)

    $sPort = $SyncState.Port
    $info = @{
        ok = $true
        app = $SyncState.Config.App.Slug
        appName = $SyncState.Config.App.Name
        version = $SyncState.Config.App.Version
        apiVersion = $SyncState.Config.App.ApiVersion
        localOnly = $true
        sleepTimeoutMinutes = [int]$SyncState.Config.Security.SessionIdleMinutes
        serverIp = "127.0.0.1"
        port = $sPort
        localUrl = "http://localhost:$sPort"
    }
    Send-JsonResponse -Stream $Context.Stream -StatusCode 200 -StatusText "OK" -Value $info -Request $Context.Request -HeadOnly:$Context.IsHead -CspNonce $Context.CspNonce
}
