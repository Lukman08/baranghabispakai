function Get-ViewTemplateEntry {
    param([string]$ViewRelativePath)

    $viewsRoot = $SyncState.Config.App.ViewsPath
    $cleanRel = $ViewRelativePath.Replace("/", [System.IO.Path]::DirectorySeparatorChar)
    $filePath = Join-Path $viewsRoot $cleanRel
    if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
        return $null
    }

    $stamp = [System.IO.File]::GetLastWriteTimeUtc($filePath).Ticks
    $cached = $SyncState.ViewCache[$ViewRelativePath]
    if ($null -ne $cached -and $cached.Stamp -eq $stamp) {
        return $cached
    }

    $templateText = [System.IO.File]::ReadAllText($filePath, [System.Text.Encoding]::UTF8)
    $entry = [pscustomobject]@{
        Stamp = $stamp
        Template = $templateText
    }
    $SyncState.ViewCache[$ViewRelativePath] = $entry
    return $entry
}

function Render-ViewHtmlBytes {
    param(
        [string]$ViewRelativePath,
        [hashtable]$Tokens = @{}
    )

    $entry = Get-ViewTemplateEntry -ViewRelativePath $ViewRelativePath
    if ($null -eq $entry) { return $null }

    $html = $entry.Template
    foreach ($k in $Tokens.Keys) {
        $placeholder = "{{" + $k + "}}"
        $val = [string]$Tokens[$k]
        $html = $html.Replace($placeholder, $val)
    }
    return ,[System.Text.Encoding]::UTF8.GetBytes($html)
}
