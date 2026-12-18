function Invoke-EnforceSecurityHeadersMiddleware {
    param($Context)
    $Context.CspNonce = Get-RandomHexBytes -ByteCount 16
    return $true
}
