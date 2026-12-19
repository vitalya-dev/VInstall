<#
    Installer.ps1
    Запуск внешнего процесса с ожиданием завершения или в фоне, запись результата в лог.
    Не содержит логики меню и разбора INI.
#>

function New-VInstallResult {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [bool]$Ok = $true,
        [string]$Error,
        [object]$ExitCode,
        [object]$Duration,
        [bool]$RebootHint = $false,
        [bool]$Skipped = $false
    )

    return [pscustomobject]@{
        Name       = $Name
        Ok         = $Ok
        Error      = $Error
        ExitCode   = $ExitCode
        Duration   = $Duration
        RebootHint = $RebootHint
        Skipped    = $Skipped
    }
}

function Invoke-VInstallProcess {
    <#
        Запускает файл с аргументами, ждёт завершения и возвращает результат.
        Ждём только сам процесс через WaitForExit(): Start-Process -Wait также ждёт
        дочерние процессы, из-за чего установщики вроде PDF24 могут «зависнуть».
        Ok = $true означает, что процесс был запущен и завершён (код может быть любым).
        Ошибка запуска возвращается в поле Error, исключение наружу не выбрасывается.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,

        [string]$Arguments = '',

        [string]$WorkingDirectory,

        [string]$DisplayName,

        [string]$LogFile
    )

    if ([string]::IsNullOrWhiteSpace($DisplayName)) {
        $DisplayName = [System.IO.Path]::GetFileName($FilePath)
    }
    if ([string]::IsNullOrWhiteSpace($LogFile)) {
        $LogFile = $script:LogFile
    }

    $resolvedFilePath = $FilePath
    if (-not (Test-Path -LiteralPath $resolvedFilePath -PathType Leaf)) {
        $command = Get-Command -Name $FilePath -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $command -and -not [string]::IsNullOrWhiteSpace($command.Source)) {
            $resolvedFilePath = $command.Source
            Write-VInstallLog -Message ("Путь к файлу найден через PATH: {0} -> {1}" -f $FilePath, $resolvedFilePath) -LogFile $LogFile
        }
    }

    Write-VInstallLog -Message ("Проверка файла перед запуском: {0}; файл: {1}" -f $DisplayName, $resolvedFilePath) -LogFile $LogFile

    if (-not (Test-Path -LiteralPath $resolvedFilePath -PathType Leaf)) {
        $message = "Файл не найден: $FilePath"
        Write-VInstallLog -Message $message -Level 'ERROR' -LogFile $LogFile
        return New-VInstallResult -Name $DisplayName -Ok $false -Error $message
    }

    if ([string]::IsNullOrWhiteSpace($WorkingDirectory) -or
        -not (Test-Path -LiteralPath $WorkingDirectory -PathType Container)) {
        $WorkingDirectory = Split-Path -Parent $resolvedFilePath
    }

    Write-VInstallLog -Message ("Запуск: {0}; файл: {1}; аргументы: {2}; рабочий каталог: {3}" -f $DisplayName, $resolvedFilePath, $Arguments, $WorkingDirectory) -LogFile $LogFile
    Write-Host ("[ЗАПУСК] {0}" -f $DisplayName) -ForegroundColor Cyan
    if (-not [string]::IsNullOrWhiteSpace($Arguments)) {
        Write-Host ("          Аргументы: {0}" -f $Arguments)
    }

    $startedAt = Get-Date
    $process = $null

    try {
        $startParams = @{
            FilePath         = $resolvedFilePath
            WorkingDirectory = $WorkingDirectory
            PassThru         = $true
            ErrorAction      = 'Stop'
        }
        if (-not [string]::IsNullOrWhiteSpace($Arguments)) {
            $startParams['ArgumentList'] = $Arguments
        }

        $process = Start-Process @startParams
        Write-VInstallLog -Message ("Процесс запущен: {0}; PID: {1}; ожидание завершения" -f $DisplayName, $process.Id) -LogFile $LogFile
        $process.WaitForExit()

        $exitCode = $process.ExitCode
        $duration = (Get-Date) - $startedAt
        $rebootHint = ($exitCode -eq 3010 -or $exitCode -eq 1641)
        $rebootText = ''
        if ($rebootHint) { $rebootText = '; код обычно означает необходимость перезагрузки' }

        Write-VInstallLog -Message ("Завершено: {0}; PID: {1}; код: {2}{3}; длительность: {4}" -f `
            $DisplayName, $process.Id, $exitCode, $rebootText, $duration.ToString('hh\:mm\:ss')) -LogFile $LogFile

        return New-VInstallResult -Name $DisplayName -Ok $true -ExitCode $exitCode -Duration $duration -RebootHint $rebootHint
    } catch {
        $duration = (Get-Date) - $startedAt
        $message = $_.Exception.Message
        $pidText = if ($null -ne $process) { [string]$process.Id } else { 'не запущен' }
        Write-VInstallErrorLog -Context ("Ошибка запуска/ожидания {0}" -f $DisplayName) -ErrorRecord $_ -LogFile $LogFile `
            -Additional ("файл: {0}; аргументы: {1}; рабочий каталог: {2}; PID: {3}; длительность: {4}" -f $resolvedFilePath, $Arguments, $WorkingDirectory, $pidText, $duration.ToString('hh\:mm\:ss'))
        return New-VInstallResult -Name $DisplayName -Ok $false -Error $message -Duration $duration
    }
}

function Start-VInstallProcessBackground {
    <#
        Запускает процесс и сразу возвращает управление.
        Код завершения не отслеживается: пользователь явно попросил не наблюдать за установкой.
        При успешном запуске возвращает $null, при ошибке — результат с полем Error.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,

        [string]$Arguments = '',

        [string]$WorkingDirectory,

        [string]$DisplayName,

        [string]$LogFile
    )

    if ([string]::IsNullOrWhiteSpace($DisplayName)) {
        $DisplayName = [System.IO.Path]::GetFileName($FilePath)
    }
    if ([string]::IsNullOrWhiteSpace($LogFile)) {
        $LogFile = $script:LogFile
    }

    $resolvedFilePath = $FilePath
    if (-not (Test-Path -LiteralPath $resolvedFilePath -PathType Leaf)) {
        $command = Get-Command -Name $FilePath -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $command -and -not [string]::IsNullOrWhiteSpace($command.Source)) {
            $resolvedFilePath = $command.Source
        }
    }

    if (-not (Test-Path -LiteralPath $resolvedFilePath -PathType Leaf)) {
        $command = Get-Command -Name $FilePath -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $command -and -not [string]::IsNullOrWhiteSpace($command.Source)) {
            $resolvedFilePath = $command.Source
            Write-VInstallLog -Message ("Путь к файлу найден через PATH: {0} -> {1}" -f $FilePath, $resolvedFilePath) -LogFile $LogFile
        }
    }

    Write-VInstallLog -Message ("Проверка файла перед фоновым запуском: {0}; файл: {1}" -f $DisplayName, $resolvedFilePath) -LogFile $LogFile

    if (-not (Test-Path -LiteralPath $resolvedFilePath -PathType Leaf)) {
        $message = "Файл не найден: $FilePath"
        Write-VInstallLog -Message $message -Level 'ERROR' -LogFile $LogFile
        return New-VInstallResult -Name $DisplayName -Ok $false -Error $message
    }

    if ([string]::IsNullOrWhiteSpace($WorkingDirectory) -or
        -not (Test-Path -LiteralPath $WorkingDirectory -PathType Container)) {
        $WorkingDirectory = Split-Path -Parent $resolvedFilePath
    }

    $startedAt = Get-Date

    try {
        $startParams = @{
            FilePath         = $resolvedFilePath
            WorkingDirectory = $WorkingDirectory
            PassThru         = $true
            ErrorAction      = 'Stop'
        }
        if (-not [string]::IsNullOrWhiteSpace($Arguments)) {
            $startParams['ArgumentList'] = $Arguments
        }

        Write-VInstallLog -Message ("Фоновый запуск: {0}; файл: {1}; аргументы: {2}; рабочий каталог: {3}" -f $DisplayName, $resolvedFilePath, $Arguments, $WorkingDirectory) -LogFile $LogFile
        $process = Start-Process @startParams

        Write-VInstallLog -Message ("Запущен в фоне без ожидания: {0}; PID: {1}; файл: {2}; аргументы: {3}" -f $DisplayName, $process.Id, $resolvedFilePath, $Arguments) -LogFile $LogFile
        Write-Host ("[ЗАПУСК] {0}. Установка идёт в фоне, можно пользоваться меню." -f $DisplayName) -ForegroundColor Cyan

        return $null
    } catch {
        $duration = (Get-Date) - $startedAt
        $message = $_.Exception.Message
        Write-VInstallErrorLog -Context ("Ошибка фонового запуска {0}" -f $DisplayName) -ErrorRecord $_ -LogFile $LogFile `
            -Additional ("файл: {0}; аргументы: {1}; рабочий каталог: {2}" -f $resolvedFilePath, $Arguments, $WorkingDirectory)
        return New-VInstallResult -Name $DisplayName -Ok $false -Error $message -Duration $duration
    }
}

function Show-VInstallResult {
    param(
        [Parameter(Mandatory = $true)]
        $Result
    )

    if ($Result.Skipped) {
        Write-Host ("[ПРОПУЩЕНО] {0}" -f $Result.Name) -ForegroundColor Yellow
        return
    }

    if ($Result.Error) {
        Write-Host ("[ОШИБКА] {0}: {1}" -f $Result.Name, $Result.Error) -ForegroundColor Red
        return
    }

    if ($null -ne $Result.ExitCode) {
        $durationText = ''
        if ($null -ne $Result.Duration) {
            $durationText = " Длительность: $($Result.Duration.ToString('hh\:mm\:ss'))."
        }
        Write-Host ("[ЗАВЕРШЕНО] {0}. Код завершения: {1}.{2}" -f $Result.Name, $Result.ExitCode, $durationText) -ForegroundColor Green
    } else {
        Write-Host ("[ГОТОВО] {0}." -f $Result.Name) -ForegroundColor Green
    }

    if ($Result.RebootHint) {
        Write-Host '[ВНИМАНИЕ] Установщик сообщил код, который обычно означает необходимость перезагрузки.' -ForegroundColor Yellow
    }
}
