function Read-DotEnvFile {
    param([string]$EnvPath)

    $values = @{}
    if ([string]::IsNullOrWhiteSpace($EnvPath) -or -not (Test-Path -LiteralPath $EnvPath -PathType Leaf)) {
        return $values
    }

    $lines = [System.IO.File]::ReadAllLines($EnvPath, [System.Text.Encoding]::UTF8)
    foreach ($rawLine in $lines) {
        if ($null -eq $rawLine) { continue }
        $line = $rawLine.Trim()
        if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith("#")) { continue }
        $eqIdx = $line.IndexOf("=")
        if ($eqIdx -le 0) { continue }

        $key = $line.Substring(0, $eqIdx).Trim()
        $val = $line.Substring($eqIdx + 1).Trim()
        if (($val.StartsWith('"') -and $val.EndsWith('"') -and $val.Length -ge 2) -or
            ($val.StartsWith("'") -and $val.EndsWith("'") -and $val.Length -ge 2)) {
            $val = $val.Substring(1, $val.Length - 2)
        }
        if (-not [string]::IsNullOrWhiteSpace($key)) {
            $values[$key] = $val
        }
    }
    return $values
}

function Get-EnvIntValue {
    param(
        [hashtable]$EnvMap,
        [string]$Key,
        [int]$DefaultValue,
        [int]$MinValue = 1,
        [int]$MaxValue = [int]::MaxValue
    )

    if ($null -eq $EnvMap -or -not $EnvMap.ContainsKey($Key)) { return $DefaultValue }
    $parsed = 0
    if ([int]::TryParse([string]$EnvMap[$Key], [ref]$parsed)) {
        if ($parsed -ge $MinValue -and $parsed -le $MaxValue) {
            return $parsed
        }
    }
    return $DefaultValue
}

function Get-AppConfig {
    param(
        [string]$RootPath,
        [hashtable]$EnvMap
    )

    $appName = if ($EnvMap.ContainsKey("APP_NAME") -and -not [string]::IsNullOrWhiteSpace($EnvMap["APP_NAME"])) {
        $EnvMap["APP_NAME"]
    } else {
        "Pengendalian Barang Habis Pakai - Instalasi IT"
    }
    $appEnv = if ($EnvMap.ContainsKey("APP_ENV") -and -not [string]::IsNullOrWhiteSpace($EnvMap["APP_ENV"])) {
        $EnvMap["APP_ENV"]
    } else {
        "production"
    }
    $appKey = if ($EnvMap.ContainsKey("APP_KEY")) { ([string]$EnvMap["APP_KEY"]).Trim() } else { "" }
    $appTimezone = if ($EnvMap.ContainsKey("APP_TIMEZONE") -and -not [string]::IsNullOrWhiteSpace($EnvMap["APP_TIMEZONE"])) {
        $EnvMap["APP_TIMEZONE"]
    } else {
        "Asia/Jakarta"
    }

    $port = Get-EnvIntValue -EnvMap $EnvMap -Key "APP_PORT" -DefaultValue 8765 -MinValue 1024 -MaxValue 65535
    $candidatePorts = @($port, 8780, 8767, 8768, 8865, 8876, 8965) | Select-Object -Unique

    return @{
        Name = $appName
        Slug = "baranghabispakai"
        Version = "2.0.0"
        ApiVersion = 5
        Env = $appEnv
        Key = $appKey
        Host = "127.0.0.1"
        Port = $port
        CandidatePorts = @($candidatePorts)
        Timezone = $appTimezone
        RootPath = $RootPath
        ViewsPath = (Join-Path (Join-Path $RootPath "resources") "views")
        PublicPath = (Join-Path $RootPath "public")
        AssetsPath = (Join-Path (Join-Path $RootPath "public") "assets")
        StoragePath = (Join-Path $RootPath "storage")
        LogsPath = (Join-Path (Join-Path $RootPath "storage") "logs")
        FrameworkPath = (Join-Path (Join-Path $RootPath "storage") "framework")
    }
}
