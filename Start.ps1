<#
    Start.ps1
    Единая точка входа Minstall-tui.
    Определяет корень проекта, готовит каталоги, подключает скрипты и запускает меню.
#>

[CmdletBinding()]
param(
    [switch]$NoElevate
)

$ErrorActionPreference = 'Stop'

function Test-MinstAdministrator {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = [Security.Principal.WindowsPrincipal]::new($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

$script:ProjectRoot = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($script:ProjectRoot)) {
    $script:ProjectRoot = Split-Path -Parent $MyInvocation.MyCommand.Definition
}

if (-not $NoElevate -and -not (Test-MinstAdministrator)) {
    Write-Host 'Требуются права администратора. Запрашиваю перезапуск...'
    try {
        $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $arguments -ErrorAction Stop
    } catch {
        Write-Host ("Не удалось получить права администратора: {0}" -f $_.Exception.Message) -ForegroundColor Red
        Write-Host 'Можно запустить с параметром -NoElevate, но установка программ может не работать.' -ForegroundColor Yellow
        [void](Read-Host 'Нажмите Enter для выхода')
    }
    return
}

# Русский текст и вывод внешних программ в UTF-8.
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    [Console]::InputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
    & chcp.com 65001 | Out-Null
} catch {
    # Кодировку консоли не всегда можно изменить (например, в некоторых хостах).
}

$script:ConfigDir = Join-Path $script:ProjectRoot 'config'
$script:IniPath = Join-Path $script:ConfigDir 'minst.ini'
$script:SoftwareDir = Join-Path $script:ProjectRoot 'software'
$script:ScriptsDir = Join-Path $script:ProjectRoot 'scripts'
$script:LogDir = Join-Path $script:ProjectRoot 'logs'
$script:TempDir = Join-Path $script:ProjectRoot 'temp'

function Write-MinstLog {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO',
        [string]$LogFile
    )

    if ([string]::IsNullOrWhiteSpace($LogFile)) { $LogFile = $script:LogFile }
    if ([string]::IsNullOrWhiteSpace($LogFile)) { return }

    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message

    try {
        $logDirectory = Split-Path -Parent $LogFile
        if ($logDirectory -and -not (Test-Path -LiteralPath $logDirectory -PathType Container)) {
            New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
        }
        Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 -ErrorAction Stop
    } catch {
        # Ошибка логирования не должна останавливать программу.
    }
}

foreach ($directory in @($script:LogDir, $script:TempDir)) {
    try {
        if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
            New-Item -ItemType Directory -Path $directory -Force | Out-Null
        }
    } catch {
        Write-Host ("[ВНИМАНИЕ] Не удалось создать каталог {0}: {1}" -f $directory, $_.Exception.Message) -ForegroundColor Yellow
    }
}

$script:LogFile = Join-Path $script:LogDir ('minstall_{0}.log' -f (Get-Date -Format 'yyyy-MM-dd'))

try {
    Set-Location -LiteralPath $script:ProjectRoot
} catch {
    Write-Host ("[ВНИМАНИЕ] Не удалось перейти в корень проекта: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
}

foreach ($directory in @($script:ConfigDir, $script:SoftwareDir, (Join-Path $script:ProjectRoot 'integrations'), (Join-Path $script:ProjectRoot 'wifi_profiles'))) {
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
        Write-Host ("[ВНИМАНИЕ] Каталог не найден: {0}" -f $directory) -ForegroundColor Yellow
    }
}

$scriptFiles = @(
    'Config.ps1',
    'Installer.ps1',
    'Drivers.ps1',
    'Office.ps1',
    'Activation.ps1',
    'Debloat.ps1',
    'Shortcuts.ps1',
    'WiFi.ps1',
    'Defender.ps1',
    'AutoSetup.ps1',
    'Menu.ps1'
)

try {
    foreach ($fileName in $scriptFiles) {
        $scriptPath = Join-Path $script:ScriptsDir $fileName
        if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
            throw "Не найден обязательный скрипт: $scriptPath"
        }
        . $scriptPath
    }

    Write-MinstLog -Message ("Старт Minstall-tui. Корень: {0}; PowerShell: {1}; Админ: {2}" -f $script:ProjectRoot, $PSVersionTable.PSVersion, (Test-MinstAdministrator))

    Show-MainMenu

    Write-MinstLog -Message 'Выход из Minstall-tui.'
} catch {
    $message = $_.Exception.Message
    Write-MinstLog -Message ("Критическая ошибка: {0}" -f $message) -Level 'ERROR'
    Write-Host ''
    Write-Host ("[КРИТИЧЕСКАЯ ОШИБКА] {0}" -f $message) -ForegroundColor Red
    if ($script:LogFile) {
        Write-Host ("Подробности в логе: {0}" -f $script:LogFile) -ForegroundColor Yellow
    }
    [void](Read-Host 'Нажмите Enter для выхода')
}
