function Invoke-AuthenticateMiddleware {
    param(
        $Context,
        [string]$ResponseMode = "json"
    )

    if ($null -ne $Context.Session) {
        return $true
    }

    if ($ResponseMode -eq "redirect") {
        Send-AuthRedirect -Stream $Context.Stream -CspNonce $Context.CspNonce
    } else {
        Send-UnauthorizedJson -Stream $Context.Stream -CspNonce $Context.CspNonce
    }
    return $false
}
