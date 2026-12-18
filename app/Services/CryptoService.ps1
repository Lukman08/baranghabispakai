function Get-RandomBytes {
    param([int]$ByteCount = 32)
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    try {
        $buf = New-Object byte[] $ByteCount
        $rng.GetBytes($buf)
        return ,$buf
    } finally {
        $rng.Dispose()
    }
}

function Convert-BytesToHex {
    param([byte[]]$Bytes)
    $sb = New-Object System.Text.StringBuilder($Bytes.Length * 2)
    foreach ($b in $Bytes) {
        [void]$sb.Append($b.ToString("x2"))
    }
    return $sb.ToString()
}

function Convert-HexToBytes {
    param([string]$Hex)
    if ([string]::IsNullOrWhiteSpace($Hex)) { return [byte[]]@() }
    $clean = $Hex.Trim()
    if (($clean.Length % 2) -ne 0) { return [byte[]]@() }
    $len = $clean.Length / 2
    $bytes = New-Object byte[] $len
    for ($i = 0; $i -lt $len; $i++) {
        $bytes[$i] = [System.Convert]::ToByte($clean.Substring($i * 2, 2), 16)
    }
    return ,$bytes
}

function Get-RandomHexBytes {
    param([int]$ByteCount = 32)
    $bytes = Get-RandomBytes -ByteCount $ByteCount
    return (Convert-BytesToHex -Bytes $bytes)
}

function Get-Sha256Hex {
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes([string]$Text)
        $hashBytes = $sha.ComputeHash($bytes)
        return (Convert-BytesToHex -Bytes $hashBytes)
    } finally {
        $sha.Dispose()
    }
}

function Get-FileSha256Hex {
    param([string]$FilePath)
    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) { return "" }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $fs = $null
    try {
        $fs = New-Object System.IO.FileStream($FilePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $hashBytes = $sha.ComputeHash($fs)
        return (Convert-BytesToHex -Bytes $hashBytes)
    } finally {
        if ($null -ne $fs) { $fs.Dispose() }
        $sha.Dispose()
    }
}

function Get-HmacSha256HexFromKeyBytes {
    param(
        [byte[]]$KeyBytes,
        [string]$Message
    )
    if ($null -eq $KeyBytes -or $KeyBytes.Length -eq 0) { return "" }
    $hmac = New-Object System.Security.Cryptography.HMACSHA256(,$KeyBytes)
    try {
        $msgBytes = [System.Text.Encoding]::UTF8.GetBytes([string]$Message)
        $hashBytes = $hmac.ComputeHash($msgBytes)
        return (Convert-BytesToHex -Bytes $hashBytes)
    } finally {
        $hmac.Dispose()
    }
}

function Get-HmacSha256Hex {
    param(
        [string]$KeyHex,
        [string]$Message
    )
    $keyBytes = Convert-HexToBytes -Hex $KeyHex
    if ($keyBytes.Length -eq 0) {
        $keyBytes = [System.Text.Encoding]::UTF8.GetBytes([string]$KeyHex)
    }
    return (Get-HmacSha256HexFromKeyBytes -KeyBytes $keyBytes -Message $Message)
}

function Test-ConstantTimeEquals {
    param([string]$A, [string]$B)
    if ($null -eq $A -or $null -eq $B) { return $false }
    $ba = [System.Text.Encoding]::UTF8.GetBytes($A)
    $bb = [System.Text.Encoding]::UTF8.GetBytes($B)
    $maxLen = [math]::Max($ba.Length, $bb.Length)
    $diff = ($ba.Length -bxor $bb.Length)
    for ($i = 0; $i -lt $maxLen; $i++) {
        $xa = if ($i -lt $ba.Length) { $ba[$i] } else { 0 }
        $xb = if ($i -lt $bb.Length) { $bb[$i] } else { 0 }
        $diff = $diff -bor ($xa -bxor $xb)
    }
    return ($diff -eq 0)
}

function Get-Pbkdf2DerivedBytes {
    param(
        [string]$Password,
        [byte[]]$SaltBytes,
        [int]$Iterations = 100000,
        [int]$OutputBytes = 32,
        [string]$Algorithm = "SHA256"
    )
    $pwBytes = [System.Text.Encoding]::UTF8.GetBytes([string]$Password)
    $kdf = $null
    try {
        if ($Algorithm -eq "SHA256") {
            try {
                $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($pwBytes, $SaltBytes, $Iterations, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
            } catch {
                $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($pwBytes, $SaltBytes, $Iterations)
            }
        } else {
            $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($pwBytes, $SaltBytes, $Iterations)
        }
        return ,$kdf.GetBytes($OutputBytes)
    } finally {
        if ($null -ne $kdf) { $kdf.Dispose() }
    }
}

function New-Pbkdf2PasswordHash {
    param(
        [string]$Password,
        [int]$Iterations = 100000
    )
    $saltBytes = Get-RandomBytes -ByteCount 16
    $derived = Get-Pbkdf2DerivedBytes -Password $Password -SaltBytes $saltBytes -Iterations $Iterations -OutputBytes 32 -Algorithm "SHA256"
    $saltB64 = [System.Convert]::ToBase64String($saltBytes)
    $hashB64 = [System.Convert]::ToBase64String($derived)
    return "pbkdf2_sha256`$$Iterations`$$saltB64`$$hashB64"
}

function Test-Pbkdf2PasswordHash {
    param(
        [string]$Password,
        [string]$EncodedHash
    )
    if ([string]::IsNullOrWhiteSpace($EncodedHash)) { return $false }
    $parts = $EncodedHash.Split('$')
    if ($parts.Length -ne 4 -or $parts[0] -ne "pbkdf2_sha256") { return $false }
    $iter = 0
    if (-not [int]::TryParse($parts[1], [ref]$iter) -or $iter -lt 1000) { return $false }
    try {
        $saltBytes = [System.Convert]::FromBase64String($parts[2])
        $expectedBytes = [System.Convert]::FromBase64String($parts[3])
        $actualBytes = Get-Pbkdf2DerivedBytes -Password $Password -SaltBytes $saltBytes -Iterations $iter -OutputBytes $expectedBytes.Length -Algorithm "SHA256"
        $expectedHex = Convert-BytesToHex -Bytes $expectedBytes
        $actualHex = Convert-BytesToHex -Bytes $actualBytes
        return (Test-ConstantTimeEquals -A $actualHex -B $expectedHex)
    } catch {
        return $false
    }
}

function Save-CredentialHash {
    param([string]$EncodedHash)
    $credPath = $SyncState.Config.Security.CredentialsPath
    $dir = Split-Path -Parent $credPath
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        [void](New-Item -ItemType Directory -Path $dir -Force)
    }
    $obj = @{
        algorithm = "pbkdf2_sha256"
        hash = $EncodedHash
        updatedAt = [DateTime]::UtcNow.ToString("o")
    }
    $json = ConvertTo-FastJson -Value $obj
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $tmp = $credPath + "." + [guid]::NewGuid().ToString("N") + ".tmp"
    $bak = $tmp + ".bak"
    try {
        [System.IO.File]::WriteAllText($tmp, $json, $utf8NoBom)
        if (Test-Path -LiteralPath $credPath -PathType Leaf) {
            [System.IO.File]::Replace($tmp, $credPath, $bak)
        } else {
            [System.IO.File]::Move($tmp, $credPath)
        }
    } finally {
        if (Test-Path -LiteralPath $bak) { Remove-Item -LiteralPath $bak -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
}

function Set-AccessCode {
    param([string]$NewCode)
    if ([string]::IsNullOrWhiteSpace($NewCode) -or $NewCode.Length -lt 4 -or $NewCode.Length -gt 128) {
        throw "Kode akses baru harus antara 4 hingga 128 karakter."
    }
    $iter = $SyncState.Config.Security.Pbkdf2Iterations
    $encoded = New-Pbkdf2PasswordHash -Password $NewCode -Iterations $iter
    [System.Threading.Monitor]::Enter($SyncState.AuthLock)
    try {
        Save-CredentialHash -EncodedHash $encoded
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.AuthLock)
    }
    return $encoded
}

function Test-AccessCode {
    param(
        [string]$SubmittedCode,
        [string]$ClientIp = "127.0.0.1"
    )
    if ([string]::IsNullOrWhiteSpace($SubmittedCode)) { return $false }
    $credPath = $SyncState.Config.Security.CredentialsPath

    [System.Threading.Monitor]::Enter($SyncState.AuthLock)
    try {
        if (Test-Path -LiteralPath $credPath -PathType Leaf) {
            try {
                $raw = [System.IO.File]::ReadAllText($credPath, [System.Text.Encoding]::UTF8)
                $cred = ConvertFrom-FastJson -JsonText $raw
                $storedHash = [string](Get-ObjProp $cred "hash")
                if (-not [string]::IsNullOrWhiteSpace($storedHash)) {
                    return (Test-Pbkdf2PasswordHash -Password $SubmittedCode -EncodedHash $storedHash)
                }
            } catch {}
        }

        $legacyHash = $SyncState.Config.Security.LegacySha256Hash
        if ([string]::IsNullOrWhiteSpace($legacyHash)) { return $false }

        $submittedSha = Get-Sha256Hex -Text $SubmittedCode
        if (Test-ConstantTimeEquals -A $submittedSha -B $legacyHash) {
            try {
                $iter = $SyncState.Config.Security.Pbkdf2Iterations
                $upgraded = New-Pbkdf2PasswordHash -Password $SubmittedCode -Iterations $iter
                Save-CredentialHash -EncodedHash $upgraded
                Write-AuditLog -Event "CREDENTIAL_UPGRADED" -Ip $ClientIp -Path "/api/auth/login" -Method "POST" -Status 200 -Detail @{
                    algorithm = "pbkdf2_sha256"
                    iterations = $iter
                }
            } catch {}
            return $true
        }
        return $false
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.AuthLock)
    }
}

function Get-AccessCodeChallengeParams {
    $credPath = $SyncState.Config.Security.CredentialsPath

    [System.Threading.Monitor]::Enter($SyncState.AuthLock)
    try {
        if (Test-Path -LiteralPath $credPath -PathType Leaf) {
            try {
                $raw = [System.IO.File]::ReadAllText($credPath, [System.Text.Encoding]::UTF8)
                $cred = ConvertFrom-FastJson -JsonText $raw
                $storedHash = [string](Get-ObjProp $cred "hash")
                if (-not [string]::IsNullOrWhiteSpace($storedHash)) {
                    $parts = $storedHash.Split('$')
                    if ($parts.Length -eq 4 -and $parts[0] -eq "pbkdf2_sha256") {
                        $iter = 0
                        if ([int]::TryParse($parts[1], [ref]$iter) -and $iter -ge 1000) {
                            $keyBytes = [System.Convert]::FromBase64String($parts[3])
                            return @{
                                Mode = "pbkdf2"
                                Iterations = $iter
                                Salt = [string]$parts[2]
                                KeyBytes = $keyBytes
                            }
                        }
                    }
                }
            } catch {}
        }

        $legacyHash = $SyncState.Config.Security.LegacySha256Hash
        if (-not [string]::IsNullOrWhiteSpace($legacyHash) -and $legacyHash -match '^[0-9a-fA-F]{64}$') {
            $keyBytes = Convert-HexToBytes -Hex $legacyHash
            return @{
                Mode = "sha256"
                Iterations = 0
                Salt = ""
                KeyBytes = $keyBytes
            }
        }
        return $null
    } finally {
        [System.Threading.Monitor]::Exit($SyncState.AuthLock)
    }
}

function New-SignedToken {
    param([string]$Payload)
    $key = $SyncState.Config.App.Key
    $sig = Get-HmacSha256Hex -KeyHex $key -Message $Payload
    return "$Payload.$sig"
}

function Test-SignedToken {
    param([string]$Token)
    if ([string]::IsNullOrWhiteSpace($Token)) { return $null }
    $dotIdx = $Token.LastIndexOf(".")
    if ($dotIdx -le 0 -or $dotIdx -ge ($Token.Length - 1)) { return $null }
    $payload = $Token.Substring(0, $dotIdx)
    $sig = $Token.Substring($dotIdx + 1)
    if ($sig.Length -ne 64) { return $null }
    $expectedSig = Get-HmacSha256Hex -KeyHex $SyncState.Config.App.Key -Message $payload
    if (-not (Test-ConstantTimeEquals -A $sig.ToLowerInvariant() -B $expectedSig.ToLowerInvariant())) {
        return $null
    }
    return $payload
}
