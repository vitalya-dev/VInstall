<#
    Config.ps1
    Чтение config/minst.ini и поиск ключей тихой установки для EXE.
    Скрипт только читает INI и возвращает данные. Установщики здесь не запускаются.
#>

function Read-VInstallIniText {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $logEncoding = {
        param([string]$Name)
        if (Get-Command Write-VInstallLog -ErrorAction SilentlyContinue) {
            Write-VInstallLog -Message ("Чтение INI: {0}; размер: {1} байт; кодировка: {2}" -f $Path, $bytes.Length, $Name)
        }
    }
    if ($bytes.Length -eq 0) {
        & $logEncoding 'пустой файл'
        return ''
    }

    # UTF-16 LE / BE с BOM
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        & $logEncoding 'UTF-16 LE (BOM)'
        return [System.Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2)
    }
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
        & $logEncoding 'UTF-16 BE (BOM)'
        return [System.Text.Encoding]::BigEndianUnicode.GetString($bytes, 2, $bytes.Length - 2)
    }

    # UTF-8 с BOM
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        & $logEncoding 'UTF-8 (BOM)'
        return [System.Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3)
    }

    # UTF-16 LE без BOM: характерные нулевые байты в нечётных позициях
    if ($bytes.Length -ge 4 -and $bytes[1] -eq 0 -and $bytes[3] -eq 0) {
        & $logEncoding 'UTF-16 LE (без BOM)'
        return [System.Text.Encoding]::Unicode.GetString($bytes)
    }

    # Без BOM: сначала строгий UTF-8, при ошибке — CP1251
    try {
        $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
        $text = $strictUtf8.GetString($bytes)
        & $logEncoding 'UTF-8 (без BOM)'
        return $text
    } catch {
        & $logEncoding 'CP1251 (резервная)'
        return [System.Text.Encoding]::GetEncoding(1251).GetString($bytes)
    }
}

function Read-VInstallIni {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Файл INI не найден: $Path"
    }

    $text = Read-VInstallIniText -Path $Path
    $rawEntries = New-Object System.Collections.ArrayList
    $current = $null

    foreach ($rawLine in ($text -split "`r?`n")) {
        $line = $rawLine.Trim()
        if ($line.Length -eq 0) { continue }
        if ($line.StartsWith(';') -or $line.StartsWith('#')) { continue }

        if ($line -match '^\[(.+)\]$') {
            $current = @{
                Id    = $matches[1].Trim()
                Name  = $null
                Patch = $null
                Key   = $null
                Group = $null
            }
            [void]$rawEntries.Add($current)
            continue
        }

        if ($null -eq $current) { continue }

        $separator = $line.IndexOf('=')
        if ($separator -lt 1) { continue }

        $fieldName = $line.Substring(0, $separator).Trim()
        $fieldValue = $line.Substring($separator + 1).Trim()

        switch ($fieldName) {
            'Name'  { $current.Name = $fieldValue }
            'Patch' { $current.Patch = $fieldValue }
            'Key'   { $current.Key = $fieldValue }
            'Group' { $current.Group = $fieldValue }
        }
    }

    # Для меню нужны только записи программ: у них есть Name и Patch.
    $result = New-Object System.Collections.ArrayList
    foreach ($entry in $rawEntries) {
        if ([string]::IsNullOrWhiteSpace($entry.Name)) { continue }
        if ([string]::IsNullOrWhiteSpace($entry.Patch)) { continue }

        [void]$result.Add([pscustomobject]@{
            Id    = $entry.Id
            Name  = $entry.Name
            Patch = $entry.Patch
            Key   = if ($null -eq $entry.Key) { '' } else { $entry.Key }
            Group = $entry.Group
        })
    }

    if (Get-Command Write-VInstallLog -ErrorAction SilentlyContinue) {
        Write-VInstallLog -Message ("INI разобран: {0}; секций: {1}; записей с Name и Patch: {2}" -f $Path, $rawEntries.Count, $result.Count)
    }

    return @($result)
}

function Resolve-VInstallPatchPath {
    param(
        [string]$Patch,
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    if ([string]::IsNullOrWhiteSpace($Patch)) { return $null }

    # {Patch} в MInstAll — корень каталога MInstAll, рядом с которым лежит software.
    $resolved = $Patch.Replace('{Patch}', $ProjectRoot)
    $resolved = $resolved.Replace('{patch}', $ProjectRoot)
    $resolved = [System.Environment]::ExpandEnvironmentVariables($resolved)
    $resolved = $resolved -replace '/', '\'

    if (-not [System.IO.Path]::IsPathRooted($resolved)) {
        $resolved = Join-Path $ProjectRoot $resolved
    }

    try {
        return [System.IO.Path]::GetFullPath($resolved)
    } catch {
        if (Get-Command Write-VInstallLog -ErrorAction SilentlyContinue) {
            Write-VInstallLog -Message ("Не удалось нормализовать путь Patch «{0}»: {1}" -f $Patch, $_.Exception.Message) -Level 'WARN'
        }
        return $resolved
    }
}

function Get-VInstallMatches {
    <#
        Ищет все записи INI, относящиеся к указанному EXE.
        Сопоставление — по имени файла из Patch и по разрешённому пути (без учёта регистра).
        Status:
          Found     — найдена одна уникальная пара аргументов;
          Ambiguous — найдено несколько разных ключей;
          NoKey     — записи есть, но ключ не задан;
          NotFound  — записей нет.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Entries,

        [Parameter(Mandatory = $true)]
        [string]$ExePath,

        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $fileName = [System.IO.Path]::GetFileName($ExePath)
    $normalizedExePath = $ExePath
    try {
        $normalizedExePath = [System.IO.Path]::GetFullPath($ExePath)
    } catch {
        # Оставляем исходный путь, если его нельзя нормализовать.
    }

    $matched = New-Object System.Collections.ArrayList

    foreach ($entry in $Entries) {
        if ([string]::IsNullOrWhiteSpace($entry.Patch)) { continue }

        $patchFileName = [System.IO.Path]::GetFileName(($entry.Patch -replace '/', '\'))
        $fileMatches = [string]::Equals($patchFileName, $fileName, [System.StringComparison]::OrdinalIgnoreCase)

        $pathMatches = $false
        if (-not $fileMatches) {
            $resolvedPatch = Resolve-VInstallPatchPath -Patch $entry.Patch -ProjectRoot $ProjectRoot
            if (-not [string]::IsNullOrWhiteSpace($resolvedPatch)) {
                $pathMatches = [string]::Equals($resolvedPatch, $normalizedExePath, [System.StringComparison]::OrdinalIgnoreCase)
            }
        }

        if ($fileMatches -or $pathMatches) {
            [void]$matched.Add($entry)
        }
    }

    $keys = New-Object System.Collections.ArrayList
    foreach ($entry in $matched) {
        if ([string]::IsNullOrWhiteSpace($entry.Key)) { continue }

        $alreadyKnown = $false
        foreach ($knownKey in $keys) {
            if ([string]::Equals($knownKey, $entry.Key, [System.StringComparison]::OrdinalIgnoreCase)) {
                $alreadyKnown = $true
                break
            }
        }
        if (-not $alreadyKnown) {
            [void]$keys.Add($entry.Key)
        }
    }

    $status = 'NotFound'
    if ($matched.Count -gt 0) {
        if ($keys.Count -gt 1) {
            $status = 'Ambiguous'
        } elseif ($keys.Count -eq 1) {
            $status = 'Found'
        } else {
            $status = 'NoKey'
        }
    }

    return [pscustomobject]@{
        ExePath  = $ExePath
        FileName = $fileName
        Entries  = @($matched)
        Keys     = @($keys)
        Status   = $status
    }
}

function Get-VInstallDisplayName {
    param(
        [Parameter(Mandatory = $true)]
        $Match
    )

    if ($Match.Entries.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($Match.Entries[0].Name)) {
        return $Match.Entries[0].Name
    }
    return [System.IO.Path]::GetFileNameWithoutExtension($Match.ExePath)
}
