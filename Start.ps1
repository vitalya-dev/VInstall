<#
    Start.ps1
    Единая точка входа VInstall.
    Определяет корень проекта, готовит каталоги, подключает скрипты и запускает меню.
#>

[CmdletBinding()]
param(
    [switch]$NoElevate
)

$ErrorActionPreference = 'Stop'

function Test-VInstallAdministrator {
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

$script:ConfigDir = Join-Path $script:ProjectRoot 'config'
$script:IniPath = Join-Path $script:ConfigDir 'minst.ini'
$script:SoftwareDir = Join-Path $script:ProjectRoot 'software'
$script:ScriptsDir = Join-Path $script:ProjectRoot 'scripts'
$script:LogDir = Join-Path $script:ProjectRoot 'logs'
$script:TempDir = Join-Path $script:ProjectRoot 'temp'
$script:LogFile = Join-Path $script:LogDir ('vinstall_{0}.log' -f (Get-Date -Format 'yyyy-MM-dd'))
$script:RunId = '{0}-{1}' -f (Get-Date -Format 'HHmmss'), $PID
$script:LogWriteErrorReported = $false

function Get-VInstallLogCaller {
    try {
        $frames = @(Get-PSCallStack)
        foreach ($frame in $frames) {
            $name = ''
            try { $name = [string]$frame.FunctionName } catch { }
            if ([string]::IsNullOrWhiteSpace($name)) {
                try { $name = [string]$frame.Command } catch { }
            }
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            if ($name -in @('Get-VInstallLogCaller', 'Write-VInstallLog', 'Write-VInstallErrorLog')) { continue }
            if ($name -eq '<ScriptBlock>') {
                try {
                    $scriptName = [System.IO.Path]::GetFileName([string]$frame.ScriptName)
                    if (-not [string]::IsNullOrWhiteSpace($scriptName)) { return $scriptName }
                } catch { }
            }
            return $name
        }
    } catch {
        # Стек вызовов недоступен — пишем без имени функции.
    }
    return ''
}

function Write-VInstallLog {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO',
        [string]$LogFile,
        [string]$Caller
    )

    if ([string]::IsNullOrWhiteSpace($LogFile)) { $LogFile = $script:LogFile }
    if ([string]::IsNullOrWhiteSpace($LogFile)) { return }

    if ([string]::IsNullOrWhiteSpace($Caller)) { $Caller = Get-VInstallLogCaller }

    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $headerParts = @($timestamp, "[$Level]")
    if (-not [string]::IsNullOrWhiteSpace($Caller)) { $headerParts += "[$Caller]" }
    $header = ($headerParts -join ' ')

    $normalized = $Message -replace "`r`n", "`n"
    $lines = @($normalized -split "`n")
    $outputLines = @($lines | ForEach-Object { "{0} {1}" -f $header, $_ })

    try {
        $logDirectory = Split-Path -Parent $LogFile
        if ($logDirectory -and -not (Test-Path -LiteralPath $logDirectory -PathType Container)) {
            New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
        }
        Add-Content -LiteralPath $LogFile -Value $outputLines -Encoding UTF8 -ErrorAction Stop
    } catch {
        # Ошибка записи лога не должна останавливать программу, но один раз сообщаем о ней в консоль.
        if (-not $script:LogWriteErrorReported) {
            $script:LogWriteErrorReported = $true
            try {
                Write-Host ("[ВНИМАНИЕ] Не удалось записать лог {0}: {1}" -f $LogFile, $_.Exception.Message) -ForegroundColor Yellow
            } catch { }
        }
    }
}

function Get-VInstallErrorDetails {
    <#
        Подробное описание ошибки одной строкой: тип исключения, сообщение,
        внутренние исключения, код, место в скрипте и стек вызовов PowerShell.
    #>
    param(
        $ErrorRecord
    )

    if ($null -eq $ErrorRecord) { return '' }

    $parts = New-Object System.Collections.ArrayList
    $exception = $null
    try { $exception = $ErrorRecord.Exception } catch { $exception = $null }
    if ($null -ne $exception) {
        [void]$parts.Add(("исключение: {0}" -f $exception.GetType().FullName))
        [void]$parts.Add(("сообщение: {0}" -f $exception.Message))
        $inner = $exception.InnerException
        $depth = 1
        while ($null -ne $inner -and $depth -le 4) {
            [void]$parts.Add(("внутренняя[{0}]: {1}: {2}" -f $depth, $inner.GetType().FullName, $inner.Message))
            $inner = $inner.InnerException
            $depth++
        }
    }

    try {
        if (-not [string]::IsNullOrWhiteSpace($ErrorRecord.FullyQualifiedErrorId)) {
            [void]$parts.Add(("код ошибки: {0}" -f $ErrorRecord.FullyQualifiedErrorId))
        }
    } catch { }

    try {
        $invocation = $ErrorRecord.InvocationInfo
        if ($null -ne $invocation) {
            $where = New-Object System.Collections.ArrayList
            if (-not [string]::IsNullOrWhiteSpace($invocation.ScriptName)) {
                [void]$where.Add([System.IO.Path]::GetFileName($invocation.ScriptName))
            }
            if ($invocation.ScriptLineNumber) {
                [void]$where.Add(("строка {0}" -f $invocation.ScriptLineNumber))
            }
            if (-not [string]::IsNullOrWhiteSpace([string]$invocation.Line)) {
                [void]$where.Add(("код: {0}" -f ([string]$invocation.Line).Trim()))
            }
            if ($where.Count -gt 0) {
                [void]$parts.Add(("место: {0}" -f ($where -join ', ')))
            }
        }
    } catch { }

    try {
        if (-not [string]::IsNullOrWhiteSpace($ErrorRecord.ScriptStackTrace)) {
            $stack = $ErrorRecord.ScriptStackTrace -replace "`r?`n", ' <- '
            [void]$parts.Add(("стек: {0}" -f $stack))
        }
    } catch { }

    return ($parts -join '; ')
}

function Write-VInstallErrorLog {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Context,
        $ErrorRecord,
        [string]$LogFile,
        [string]$Additional
    )

    $message = $Context
    if (-not [string]::IsNullOrWhiteSpace($Additional)) {
        $message = "{0}; {1}" -f $message, $Additional
    }
    $details = Get-VInstallErrorDetails -ErrorRecord $ErrorRecord
    if (-not [string]::IsNullOrWhiteSpace($details)) {
        $message = "{0}; детали: {1}" -f $message, $details
    }
    Write-VInstallLog -Message $message -Level 'ERROR' -LogFile $LogFile
}

if (-not $NoElevate -and -not (Test-VInstallAdministrator)) {
    Write-Host 'Требуются права администратора. Запрашиваю перезапуск...'
    Write-VInstallLog -Message ("Требуются права администратора — запрашиваю перезапуск через UAC; скрипт: {0}" -f $PSCommandPath) -Level 'WARN'
    try {
        $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
        $elevatedProcess = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $arguments -PassThru -ErrorAction Stop
        Write-VInstallLog -Message ("Запущен процесс с правами администратора; PID: {0}; аргументы: {1}" -f $elevatedProcess.Id, $arguments)
    } catch {
        Write-Host ("Не удалось получить права администратора: {0}" -f $_.Exception.Message) -ForegroundColor Red
        Write-Host 'Можно запустить с параметром -NoElevate, но установка программ может не работать.' -ForegroundColor Yellow
        Write-VInstallErrorLog -Context 'Не удалось получить права администратора (UAC)' -ErrorRecord $_ -Additional ("скрипт: {0}" -f $PSCommandPath)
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
    Write-VInstallLog -Message ("Не удалось настроить кодировку консоли UTF-8: {0}" -f $_.Exception.Message) -Level 'WARN'
}

foreach ($directory in @($script:LogDir, $script:TempDir)) {
    try {
        if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
            New-Item -ItemType Directory -Path $directory -Force | Out-Null
            Write-VInstallLog -Message ("Создан каталог: {0}" -f $directory)
        }
    } catch {
        Write-Host ("[ВНИМАНИЕ] Не удалось создать каталог {0}: {1}" -f $directory, $_.Exception.Message) -ForegroundColor Yellow
        Write-VInstallErrorLog -Context ("Не удалось создать каталог {0}" -f $directory) -ErrorRecord $_
    }
}

try {
    Set-Location -LiteralPath $script:ProjectRoot
} catch {
    Write-Host ("[ВНИМАНИЕ] Не удалось перейти в корень проекта: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
    Write-VInstallErrorLog -Context ("Не удалось перейти в корень проекта: {0}" -f $script:ProjectRoot) -ErrorRecord $_
}

foreach ($directory in @($script:ConfigDir, $script:SoftwareDir, (Join-Path $script:ProjectRoot 'integrations'), (Join-Path $script:ProjectRoot 'wifi_profiles'))) {
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
        Write-Host ("[ВНИМАНИЕ] Каталог не найден: {0}" -f $directory) -ForegroundColor Yellow
        Write-VInstallLog -Message ("Каталог не найден: {0}" -f $directory) -Level 'WARN'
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
    $osVersion = [Environment]::OSVersion.VersionString
    Write-VInstallLog -Message ("Старт VInstall. Сессия: {0}; корень: {1}; лог: {2}; ОС: {3}; PowerShell: {4}; 64-bit процесс: {5}; пользователь: {6}@{7}; админ: {8}" -f `
        $script:RunId, $script:ProjectRoot, $script:LogFile, $osVersion, $PSVersionTable.PSVersion, [Environment]::Is64BitProcess, $env:USERNAME, $env:COMPUTERNAME, (Test-VInstallAdministrator))

    Write-VInstallLog -Message ("Проверка файлов: config/minst.ini: {0}; software: {1}; integrations: {2}; wifi_profiles: {3}" -f `
        (Test-Path -LiteralPath $script:IniPath -PathType Leaf),
        (Test-Path -LiteralPath $script:SoftwareDir -PathType Container),
        (Test-Path -LiteralPath (Join-Path $script:ProjectRoot 'integrations') -PathType Container),
        (Test-Path -LiteralPath (Join-Path $script:ProjectRoot 'wifi_profiles') -PathType Container))

    foreach ($fileName in $scriptFiles) {
        $scriptPath = Join-Path $script:ScriptsDir $fileName
        if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
            throw "Не найден обязательный скрипт: $scriptPath"
        }
        Write-VInstallLog -Message ("Загрузка скрипта: {0}" -f $scriptPath)
        . $scriptPath
    }

    Show-MainMenu

    Write-VInstallLog -Message ("Выход из VInstall. Сессия: {0}" -f $script:RunId)
} catch {
    $message = $_.Exception.Message
    Write-VInstallErrorLog -Context ("Критическая ошибка (сессия {0})" -f $script:RunId) -ErrorRecord $_
    Write-Host ''
    Write-Host ("[КРИТИЧЕСКАЯ ОШИБКА] {0}" -f $message) -ForegroundColor Red
    if ($script:LogFile) {
        Write-Host ("Подробности в логе: {0}" -f $script:LogFile) -ForegroundColor Yellow
    }
    [void](Read-Host 'Нажмите Enter для выхода')
}
