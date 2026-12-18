function New-JsonSerializer {
    $ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $ser.MaxJsonLength = [int]::MaxValue
    return $ser
}

function ConvertTo-FastJson {
    param([object]$Value)
    $ser = New-JsonSerializer
    return $ser.Serialize($Value)
}

function ConvertFrom-FastJson {
    param([string]$JsonText)
    if ([string]::IsNullOrWhiteSpace($JsonText)) {
        throw "Payload JSON kosong."
    }
    $ser = New-JsonSerializer
    return $ser.DeserializeObject($JsonText)
}

function Get-ObjProp {
    param([object]$Obj, [string]$Name)
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [System.Collections.IDictionary]) {
        foreach ($k in $Obj.Keys) {
            if ([string]::Equals([string]$k, $Name, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $Obj[$k]
            }
        }
        return $null
    }
    $prop = $Obj.PSObject.Properties[$Name]
    if ($null -ne $prop) { return $prop.Value }
    return $null
}

function Parse-RequestTarget {
    param([string]$RawTarget)
    $target = [string]$RawTarget
    if ($target -match '^https?://[^/]+(.*)$') {
        $target = $Matches[1]
    }
    if ([string]::IsNullOrEmpty($target)) { $target = "/" }
    $qIndex = $target.IndexOf("?")
    if ($qIndex -ge 0) {
        return @{
            Path = $target.Substring(0, $qIndex)
            Query = $target.Substring($qIndex)
        }
    }
    return @{
        Path = $target
        Query = ""
    }
}

function Parse-QueryParams {
    param([string]$QueryText)
    $out = @{}
    if ([string]::IsNullOrWhiteSpace($QueryText)) { return $out }
    $trimmed = $QueryText.TrimStart("?")
    foreach ($pair in ($trimmed -split "&")) {
        if ([string]::IsNullOrWhiteSpace($pair)) { continue }
        $eq = $pair.IndexOf("=")
        if ($eq -ge 0) {
            $k = [uri]::UnescapeDataString($pair.Substring(0, $eq).Replace("+", " ")).Trim().ToLowerInvariant()
            $v = [uri]::UnescapeDataString($pair.Substring($eq + 1).Replace("+", " ")).Trim()
            if ($k) { $out[$k] = $v }
        } else {
            $k = [uri]::UnescapeDataString($pair.Replace("+", " ")).Trim().ToLowerInvariant()
            if ($k) { $out[$k] = "" }
        }
    }
    return $out
}

function Get-RequestCookieValue {
    param($Request, [string]$CookieName)
    if ($null -eq $Request -or $null -eq $Request.Headers -or -not $Request.Headers.ContainsKey("cookie")) { return "" }
    $raw = [string]$Request.Headers["cookie"]
    if ([string]::IsNullOrWhiteSpace($raw)) { return "" }
    foreach ($part in ($raw -split ";")) {
        $eq = $part.IndexOf("=")
        if ($eq -gt 0) {
            $name = $part.Substring(0, $eq).Trim()
            if ([string]::Equals($name, $CookieName, [System.StringComparison]::Ordinal)) {
                return $part.Substring($eq + 1).Trim()
            }
        }
    }
    return ""
}

function Get-RequestHeader {
    param($Request, [string]$Name)
    if ($null -eq $Request -or $null -eq $Request.Headers) { return "" }
    $key = $Name.ToLowerInvariant()
    if ($Request.Headers.ContainsKey($key)) {
        return ([string]$Request.Headers[$key]).Trim()
    }
    return ""
}

function Get-RequestUaHash {
    param($Request)
    $ua = Get-RequestHeader -Request $Request -Name "user-agent"
    return (Get-Sha256Hex -Text $ua)
}

function Read-HttpRequest {
    param([System.Net.Sockets.NetworkStream]$Stream)

    $maxHeader = [int]$SyncState.Config.Security.MaxHeaderBytes
    $maxBody = [int]$SyncState.Config.Security.MaxBodyBytes

    $rawBuffer = New-Object System.IO.MemoryStream
    $chunk = New-Object byte[] 8192
    $headerEndIndex = -1
    $alreadyReadBodyCount = 0
    $bodyStartOffset = 0
    try {
        while ($headerEndIndex -lt 0) {
            $bytesRead = $Stream.Read($chunk, 0, $chunk.Length)
            if ($bytesRead -le 0) { break }
            $prevLen = [int]$rawBuffer.Length
            $rawBuffer.Write($chunk, 0, $bytesRead)
            $buf = $rawBuffer.GetBuffer()
            $totalLen = [int]$rawBuffer.Length
            $scanStart = [math]::Max(0, $prevLen - 3)
            for ($i = $scanStart; $i -le ($totalLen - 4); $i++) {
                if ($buf[$i] -eq 13 -and $buf[$i + 1] -eq 10 -and $buf[$i + 2] -eq 13 -and $buf[$i + 3] -eq 10) {
                    $headerEndIndex = $i
                    break
                }
            }
            if ($headerEndIndex -lt 0 -and $totalLen -ge $maxHeader) {
                throw "Header permintaan terlalu besar."
            }
        }
        if ($headerEndIndex -lt 0) {
            if ($rawBuffer.Length -eq 0) { return $null }
            $headerText = [System.Text.Encoding]::ASCII.GetString($rawBuffer.GetBuffer(), 0, [int]$rawBuffer.Length)
            $bodyStartOffset = [int]$rawBuffer.Length
        } else {
            if ($headerEndIndex -gt $maxHeader) { throw "Header permintaan terlalu besar." }
            $headerText = [System.Text.Encoding]::ASCII.GetString($rawBuffer.GetBuffer(), 0, $headerEndIndex)
            $bodyStartOffset = $headerEndIndex + 4
            $alreadyReadBodyCount = [int]$rawBuffer.Length - $bodyStartOffset
        }

        $lines = $headerText -split "`r`n"
        if ($lines.Count -lt 1 -or [string]::IsNullOrWhiteSpace($lines[0])) { throw "Format permintaan tidak valid." }
        $requestParts = $lines[0].Split(" ")
        if ($requestParts.Count -lt 2) { throw "Baris permintaan tidak valid." }
        $requestHeaders = @{}
        for ($index = 1; $index -lt $lines.Count; $index++) {
            $separator = $lines[$index].IndexOf(":")
            if ($separator -gt 0) {
                $hdrName = $lines[$index].Substring(0, $separator).Trim().ToLowerInvariant()
                $hdrVal = $lines[$index].Substring($separator + 1).Trim()
                $requestHeaders[$hdrName] = $hdrVal
            }
        }

        $contentLength = 0
        if ($requestHeaders.ContainsKey("content-length") -and -not [int]::TryParse($requestHeaders["content-length"], [ref]$contentLength)) {
            throw "Panjang isi permintaan tidak valid."
        }
        if ($contentLength -lt 0 -or $contentLength -gt $maxBody) {
            throw "Isi permintaan terlalu besar (maksimal $([math]::Round($maxBody / 1048576, 1)) MB)."
        }

        $body = New-Object byte[] $contentLength
        $offset = 0
        if ($contentLength -gt 0 -and $alreadyReadBodyCount -gt 0) {
            $toCopy = [math]::Min($contentLength, $alreadyReadBodyCount)
            [System.Array]::Copy($rawBuffer.GetBuffer(), $bodyStartOffset, $body, 0, $toCopy)
            $offset = $toCopy
        }
    } finally {
        $rawBuffer.Dispose()
    }

    while ($offset -lt $contentLength) {
        $read = $Stream.Read($body, $offset, $contentLength - $offset)
        if ($read -le 0) { throw "Isi permintaan tidak lengkap." }
        $offset += $read
    }

    $parsedTarget = Parse-RequestTarget -RawTarget $requestParts[1]
    return [pscustomobject]@{
        Method = $requestParts[0].ToUpperInvariant()
        Path = $parsedTarget["Path"]
        Query = $parsedTarget["Query"]
        Headers = $requestHeaders
        Body = $body
    }
}
