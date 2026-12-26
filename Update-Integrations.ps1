<#
    Update-Integrations.ps1
    Обновление папки integrations на флешке из рабочей копии VInstall на компьютере разработчика.

    Источник: папка integrations проекта VInstall на локальном диске (по умолчанию ищется
    автоматически среди дисков, можно указать явно через -Source).
    Назначение: папка integrations рядом с этим скриптом (на флешке).

    Копируются только новые или более свежие файлы источника (robocopy /E /XO).
    Файлы на флешке, которых нет в источнике, не удаляются.
    Служебные logs и sdi.cfg не синхронизируются.
#>

[CmdletBinding()]
param(
    [string]$Source = ''
)

$ErrorActionPreference = 'Stop'

$projectRoot = $PSScriptRoot
$destinationDir = Join-Path $projectRoot 'integrations'

function Find-DevProjectRoot {
    $currentRoot = [System.IO.Path]::GetFullPath($projectRoot).TrimEnd('\')
    $drives = @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue |
        Where-Object { $_.Root -and $_.Root -match '^[A-Za-z]:\\$' } |
        Sort-Object Name)

    foreach ($drive in $drives) {
        $driveRoot = $drive.Root
        $candidates = @(
            (Join-Path $driveRoot 'Install\VInstall'),
            (Join-Path $driveRoot 'VInstall'),
            (Join-Path $driveRoot 'Projects\VInstall'),
            (Join-Path $driveRoot 'dev\VInstall')
        )

        foreach ($candidate in $candidates) {
            try {
                $fullCandidate = [System.IO.Path]::GetFullPath($candidate).TrimEnd('\')
            } catch {
                continue
            }
            if ($fullCandidate -ieq $currentRoot) {
                continue
            }
            if (-not (Test-Path -LiteralPath (Join-Path $fullCandidate '.git') -PathType Container)) {
                continue
            }
            if (-not (Test-Path -LiteralPath (Join-Path $fullCandidate 'scripts\AutoSetup.ps1') -PathType Leaf)) {
                continue
            }
            if (-not (Test-Path -LiteralPath (Join-Path $fullCandidate 'integrations') -PathType Container)) {
                continue
            }
            return $fullCandidate
        }
    }

    return $null
}

try {
    $sourceRoot = $Source
    if ([string]::IsNullOrWhiteSpace($sourceRoot)) {
        $sourceRoot = Find-DevProjectRoot
    }

    if ([string]::IsNullOrWhiteSpace($sourceRoot)) {
        throw 'Не найден проект VInstall на локальном диске. Укажите путь вручную: .\Update-Integrations.ps1 -Source "X:\путь\к\VInstall"'
    }

    $sourceRoot = [System.IO.Path]::GetFullPath($sourceRoot)
    $sourceDir = Join-Path $sourceRoot 'integrations'

    if (-not (Test-Path -LiteralPath $sourceDir -PathType Container)) {
        throw ("Не найдена папка integrations в источнике: {0}" -f $sourceDir)
    }

    $fullDestinationDir = [System.IO.Path]::GetFullPath($destinationDir)
    if ($fullDestinationDir -ieq [System.IO.Path]::GetFullPath($sourceDir).TrimEnd('\')) {
        throw 'Источник и назначение совпадают.'
    }

    $robocopy = Get-Command robocopy.exe -ErrorAction SilentlyContinue
    if ($null -eq $robocopy) {
        throw 'robocopy.exe не найден в системе.'
    }

    if (-not (Test-Path -LiteralPath $destinationDir -PathType Container)) {
        New-Item -ItemType Directory -Path $destinationDir -Force | Out-Null
    }

    Write-Host ("Источник:   {0}" -f $sourceDir)
    Write-Host ("Назначение: {0}" -f $destinationDir)
    Write-Host 'Копирую новые и более свежие файлы integrations...'

    $robocopyArgs = @(
        $sourceDir
        $destinationDir
        '/E'
        '/XO'
        '/FFT'
        '/R:2'
        '/W:2'
        '/NP'
        '/NDL'
        '/XD'
        'logs'
        '/XF'
        'sdi.cfg'
    )
    & $robocopy.Source @robocopyArgs
    $robocopyCode = $LASTEXITCODE

    if ($robocopyCode -ge 8) {
        throw ("robocopy завершился с ошибкой, код {0}." -f $robocopyCode)
    }

    if ($robocopyCode -eq 0) {
        Write-Host 'Папка integrations уже актуальна.'
    } else {
        Write-Host 'Папка integrations обновлена.'
    }

    exit 0
} catch {
    Write-Host ("Ошибка обновления integrations: {0}" -f $_.Exception.Message) -ForegroundColor Red
    exit 1
}
