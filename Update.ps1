<#
    Update.ps1
    Обновление кода VInstall с GitHub.

    Если в проекте есть .git и в системе доступен Git, выполняется
    fast-forward обновление ветки main через origin. Иначе (или с ключом -Archive)
    скачивается архив ветки main с GitHub и обновляются только файлы кода:
    корневые файлы проекта и scripts\*.ps1.

    Пользовательские данные (config, software, integrations, wifi_profiles,
    logs, temp) не изменяются.
#>

[CmdletBinding()]
param(
    [switch]$Archive
)

$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
$branch = 'main'
$archiveUrl = 'https://github.com/vitalya-dev/VInstall/archive/refs/heads/main.zip'

function Invoke-GitUpdate {
    $git = Get-Command git.exe -ErrorAction SilentlyContinue
    if ($null -eq $git) {
        return $false
    }
    if (-not (Test-Path -LiteralPath (Join-Path $root '.git') -PathType Container)) {
        return $false
    }

    Write-Host 'Обновление кода через Git...'
    $safeRoot = $root -replace '\\', '/'

    $beforeArgs = @('-c', "safe.directory=$safeRoot", '-C', $root, 'rev-parse', 'HEAD')
    $before = & $git.Source @beforeArgs
    if ($LASTEXITCODE -ne 0) {
        throw 'Не удалось определить текущую версию репозитория Git.'
    }

    $fetchArgs = @('-c', "safe.directory=$safeRoot", '-C', $root, 'fetch', 'origin', $branch)
    & $git.Source @fetchArgs | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw 'Не удалось получить изменения с GitHub.'
    }

    $mergeArgs = @('-c', "safe.directory=$safeRoot", '-C', $root, 'merge', '--ff-only', "origin/$branch")
    & $git.Source @mergeArgs | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw 'Не удалось обновить код: локальные изменения мешают fast-forward или репозиторий повреждён.'
    }

    $afterArgs = @('-c', "safe.directory=$safeRoot", '-C', $root, 'rev-parse', 'HEAD')
    $after = & $git.Source @afterArgs
    if ($LASTEXITCODE -ne 0) {
        throw 'Не удалось определить версию репозитория после обновления.'
    }

    if ([string]$before -eq [string]$after) {
        Write-Host ("Код уже обновлён: {0}" -f ([string]$after).Trim())
    } else {
        Write-Host ("Код обновлён: {0} -> {1}" -f ([string]$before).Trim(), ([string]$after).Trim())
    }

    return $true
}

function Invoke-ArchiveUpdate {
    Write-Host 'Обновление кода из архива GitHub (без Git)...'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

    $tempRoot = Join-Path $root 'temp'
    if (-not (Test-Path -LiteralPath $tempRoot -PathType Container)) {
        New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
    }

    $workDir = Join-Path $tempRoot ('update_' + [Guid]::NewGuid().ToString('N'))
    $zipPath = Join-Path $workDir 'VInstall.zip'
    $extractDir = Join-Path $workDir 'extracted'

    New-Item -ItemType Directory -Path $workDir -Force | Out-Null

    try {
        Invoke-WebRequest -Uri $archiveUrl -OutFile $zipPath -UseBasicParsing
        Expand-Archive -LiteralPath $zipPath -DestinationPath $extractDir -Force

        $rootDirs = @(Get-ChildItem -LiteralPath $extractDir -Directory | Sort-Object Name)
        if ($rootDirs.Count -eq 0) {
            throw 'В скачанном архиве не найден каталог проекта.'
        }
        $sourceRoot = $rootDirs[0].FullName

        $rootFiles = @(
            'Start.ps1'
            'Update.ps1'
            'Update-Integrations.ps1'
            'start.bat'
            'update.bat'
            'update-integrations.bat'
            'AGENTS.md'
            'README.md'
            '.gitignore'
            '.gitattributes'
        )

        foreach ($fileName in $rootFiles) {
            $sourceFile = Join-Path $sourceRoot $fileName
            if (-not (Test-Path -LiteralPath $sourceFile -PathType Leaf)) {
                continue
            }
            $destinationFile = Join-Path $root $fileName
            Copy-Item -LiteralPath $sourceFile -Destination $destinationFile -Force
            Write-Host ("  обновлён {0}" -f $fileName)
        }

        $sourceScripts = Join-Path $sourceRoot 'scripts'
        if (-not (Test-Path -LiteralPath $sourceScripts -PathType Container)) {
            throw 'В скачанном архиве не найдена папка scripts.'
        }

        $destinationScripts = Join-Path $root 'scripts'
        if (-not (Test-Path -LiteralPath $destinationScripts -PathType Container)) {
            New-Item -ItemType Directory -Path $destinationScripts -Force | Out-Null
        }

        $scripts = @(Get-ChildItem -LiteralPath $sourceScripts -Filter '*.ps1' -File | Sort-Object Name)
        foreach ($script in $scripts) {
            Copy-Item -LiteralPath $script.FullName -Destination (Join-Path $destinationScripts $script.Name) -Force
            Write-Host ("  обновлён scripts\{0}" -f $script.Name)
        }

        Write-Host 'Код обновлён из архива GitHub (ветка main).'
    } finally {
        if (Test-Path -LiteralPath $workDir) {
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

try {
    $updatedByGit = $false
    if (-not $Archive) {
        $updatedByGit = Invoke-GitUpdate
    }

    if (-not $updatedByGit) {
        Invoke-ArchiveUpdate
    }

    exit 0
} catch {
    Write-Host ("Ошибка обновления: {0}" -f $_.Exception.Message) -ForegroundColor Red
    exit 1
}
