<#
    Office.ps1
    Запуск установщика Microsoft Office из integrations/Office/.
    Запускается в фоне без ожидания и без наблюдения за процессом.
#>

function Get-OfficeSetupFile {
    <#
        Возвращает первый найденный Setup.exe в integrations/Office или $null.
    #>
    $officeDir = Join-Path $script:ProjectRoot 'integrations\Office'

    if (-not (Test-Path -LiteralPath $officeDir -PathType Container)) {
        return $null
    }

    $setups = @(Get-ChildItem -LiteralPath $officeDir -Filter 'Setup.exe' -File -Recurse -ErrorAction SilentlyContinue |
        Sort-Object { $_.FullName.Length })

    if ($setups.Count -eq 0) {
        return $null
    }

    return $setups[0]
}

function Get-VInstallOfficeClientFolder {
    <#
        Каталог Click-to-Run, куда Office распаковывает и запускает свои установочные процессы.
    #>
    if ([string]::IsNullOrWhiteSpace($env:CommonProgramFiles)) {
        return $null
    }

    $path = Join-Path $env:CommonProgramFiles 'Microsoft Shared\ClickToRun'
    if (Test-Path -LiteralPath $path -PathType Container) {
        return $path
    }

    return $null
}

function Get-VInstallOfficeConfigurationPaths {
    <#
        Пути ключа Click-to-Run: 64-битный Office пишет в HKLM:\SOFTWARE,
        32-битный — в HKLM:\SOFTWARE\WOW6432Node.
    #>
    return @(
        'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration'
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Office\ClickToRun\Configuration'
    )
}

function Test-VInstallOfficeConfigurationReady {
    <#
        Признаки завершённой установки по данным Click-to-Run:
        StreamingFinished = True и непустой VersionToReport.
        Пока установка идёт, этих значений либо нет, либо StreamingFinished = False.
        Установщик с ISO после этого ещё показывает окно «Office установлен — Закрыть»,
        но сама установка уже завершена.
    #>
    foreach ($configPath in @(Get-VInstallOfficeConfigurationPaths)) {
        try {
            $configuration = Get-ItemProperty -LiteralPath $configPath -ErrorAction Stop
        } catch {
            continue
        }

        $streamingFinished = ''
        if ($null -ne $configuration.PSObject.Properties['StreamingFinished']) {
            $streamingFinished = [string]$configuration.StreamingFinished
        }
        $version = ''
        if ($null -ne $configuration.PSObject.Properties['VersionToReport']) {
            $version = [string]$configuration.VersionToReport
        }

        if ($streamingFinished -ine 'True' -and $streamingFinished -ne '1') {
            continue
        }
        if ([string]::IsNullOrWhiteSpace($version)) {
            continue
        }

        return $true
    }

    return $false
}

function Get-VInstallOfficeSetupProcesses {
    <#
        Возвращает процессы установщика Office, относящиеся к integrations/Office и Click-to-Run.
        Для каждого процесса отдаёт PID, имя, путь, суммарное время ЦП (KernelModeTime + UserModeTime),
        признак наличия окна (HasWindow) и заголовок окна (WindowTitle).
        Время ЦП нужно, чтобы отличить идущую установку от окна «Office установлен — Закрыть»,
        которое висит без нагрузки и ждёт нажатия кнопки.
    #>
    $officeDir = Join-Path $script:ProjectRoot 'integrations\Office'
    $officePrefix = [System.IO.Path]::GetFullPath($officeDir).TrimEnd('\') + '\'

    $clickToRunDir = Get-VInstallOfficeClientFolder
    $clickToRunPrefix = $null
    if ($null -ne $clickToRunDir) {
        $clickToRunPrefix = [System.IO.Path]::GetFullPath($clickToRunDir).TrimEnd('\') + '\'
    }

    $rawProcesses = @()
    try {
        $rawProcesses = @(Get-CimInstance -ClassName Win32_Process `
            -Filter "Name = 'Setup.exe' OR Name = 'Setup32.exe' OR Name = 'Setup64.exe' OR Name = 'OfficeSetup.exe' OR Name = 'OfficeC2RClient.exe'" `
            -ErrorAction Stop)
    } catch {
        $rawProcesses = @(Get-Process -Name 'Setup', 'Setup32', 'Setup64', 'OfficeSetup', 'OfficeC2RClient' -ErrorAction SilentlyContinue)
    }

    $result = @()
    foreach ($process in $rawProcesses) {
        $processId = 0
        $name = ''
        $path = $null
        $cpuTicks = [int64]0

        $hasWindow = $false
        $windowTitle = ''

        try {
            if ($process.PSObject.Properties['ProcessId']) {
                $processId = [int]$process.ProcessId
                $name = [System.IO.Path]::GetFileNameWithoutExtension([string]$process.Name)
                $path = [string]$process.ExecutablePath
                if ($process.PSObject.Properties['KernelModeTime'] -and $process.PSObject.Properties['UserModeTime']) {
                    $cpuTicks = [int64]$process.KernelModeTime + [int64]$process.UserModeTime
                }
            } else {
                $processId = [int]$process.Id
                $name = [string]$process.ProcessName
                $path = [string]$process.Path
                $cpuTicks = [int64]$process.TotalProcessorTime.Ticks
            }
        } catch {
            continue
        }

        try {
            $liveProcess = Get-Process -Id $processId -ErrorAction Stop
            if ($liveProcess.MainWindowHandle -ne [IntPtr]::Zero) {
                $hasWindow = $true
                $windowTitle = [string]$liveProcess.MainWindowTitle
            }
        } catch {
            # Процесс уже завершился или недоступен — окна нет.
        }

        if ($name -ieq 'OfficeC2RClient' -or $name -ieq 'OfficeSetup') {
            $result += [pscustomobject]@{ ProcessId = $processId; Name = $name; Path = $path; CpuTicks = $cpuTicks; HasWindow = $hasWindow; WindowTitle = $windowTitle }
            continue
        }

        if ([string]::IsNullOrWhiteSpace($path)) { continue }

        try {
            $fullPath = [System.IO.Path]::GetFullPath($path)
            if ($fullPath.StartsWith($officePrefix, [System.StringComparison]::OrdinalIgnoreCase) -or
                ($null -ne $clickToRunPrefix -and $fullPath.StartsWith($clickToRunPrefix, [System.StringComparison]::OrdinalIgnoreCase))) {
                $result += [pscustomobject]@{ ProcessId = $processId; Name = $name; Path = $path; CpuTicks = $cpuTicks; HasWindow = $hasWindow; WindowTitle = $windowTitle }
            }
        } catch {
            continue
        }
    }

    return $result
}

function Close-VInstallOfficeSetupWindow {
    <#
        Установщик Office с ISO после завершения установки показывает окно
        «Office установлен — Закрыть» и не завершается, пока его не закроют.
        Сначала закрываем главное окно процесса, если оно не закрылось за 10 секунд — завершаем процесс.
        Вызывать только после того, как установка Office подтверждена.
    #>
    $processes = @(Get-VInstallOfficeSetupProcesses)
    if ($processes.Count -eq 0) {
        return $true
    }

    # Закрываем и при необходимости завершаем только процессы с окном.
    # Фоновые OfficeSetup.exe/OfficeC2RClient.exe без окна не трогаем: они могут
    # обслуживать установку или обновление и не являются окном «Office установлен — Закрыть».
    $targets = @($processes | Where-Object { $_.HasWindow })
    if ($targets.Count -eq 0) {
        Write-VInstallLog -Message ("Office: окно завершения установщика не найдено; процессов установщика: {0}; PID: {1}" -f `
            $processes.Count, (($processes | ForEach-Object { $_.ProcessId }) -join ', ')) -Level 'WARN'
        return $false
    }

    Write-VInstallLog -Message ("Office: закрываю окно завершения установщика; процессов с окном: {0}; PID: {1}; заголовки: {2}" -f `
        $targets.Count,
        (($targets | ForEach-Object { $_.ProcessId }) -join ', '),
        (($targets | ForEach-Object { $_.WindowTitle }) -join ' | '))

    foreach ($item in $targets) {
        try {
            $process = Get-Process -Id $item.ProcessId -ErrorAction Stop
            if ($process.MainWindowHandle -ne [IntPtr]::Zero) {
                [void]$process.CloseMainWindow()
            }
        } catch {
            Write-VInstallLog -Message ("Office: не удалось закрыть окно процесса PID {0}: {1}" -f $item.ProcessId, $_.Exception.Message) -Level 'WARN'
        }
    }

    $targetIds = @($targets | ForEach-Object { $_.ProcessId })
    $deadline = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $deadline) {
        $alive = @($targetIds | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
        if ($alive.Count -eq 0) {
            Write-VInstallLog -Message 'Office: окно завершения установщика закрыто.'
            return $true
        }
        Start-Sleep -Seconds 1
    }

    foreach ($processId in $targetIds) {
        if (-not (Get-Process -Id $processId -ErrorAction SilentlyContinue)) {
            continue
        }
        try {
            Stop-Process -Id $processId -Force -ErrorAction Stop
            Write-VInstallLog -Message ("Office: процесс установщика PID {0} завершён принудительно." -f $processId) -Level 'WARN'
        } catch {
            Write-VInstallLog -Message ("Office: не удалось завершить процесс PID {0}: {1}" -f $processId, $_.Exception.Message) -Level 'WARN'
        }
    }

    Start-Sleep -Seconds 2
    $alive = @($targetIds | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
    if ($alive.Count -eq 0) {
        Write-VInstallLog -Message 'Office: окно завершения установщика закрыто.'
        return $true
    }

    Write-VInstallLog -Message ("Office: окно завершения установщика не удалось закрыть; PID: {0}" -f ($alive -join ', ')) -Level 'WARN'
    return $false
}

function Test-VInstallOfficeSetupRunning {
    <#
        Проверяет, идёт ли ещё установка/переустановка Office.
        Setup.exe из integrations/Office после старта передаёт работу Click-to-Run и может быстро завершиться,
        поэтому дополнительно проверяем процессы Click-to-Run и признак незавершённого streaming.
    #>
    if (@(Get-VInstallOfficeSetupProcesses).Count -gt 0) {
        return $true
    }

    foreach ($configPath in @(Get-VInstallOfficeConfigurationPaths)) {
        try {
            $configuration = Get-ItemProperty -LiteralPath $configPath -ErrorAction Stop
        } catch {
            continue
        }

        if ($null -ne $configuration.PSObject.Properties['StreamingFinished']) {
            $streamingFinished = [string]$configuration.StreamingFinished
            if ($streamingFinished -ieq 'False' -or $streamingFinished -eq '0') {
                return $true
            }
        }
    }

    return $false
}

function Invoke-OfficeInstall {
    $officeDir = Join-Path $script:ProjectRoot 'integrations\Office'
    Write-VInstallLog -Message ("Office: поиск Setup.exe в {0}" -f $officeDir)

    if (-not (Test-Path -LiteralPath $officeDir -PathType Container)) {
        Write-VInstallLog -Message ("Office: каталог не найден: {0}" -f $officeDir) -Level 'ERROR'
        return New-VInstallResult -Name 'Microsoft Office 2021' -Ok $false -Error "Каталог не найден: $officeDir"
    }

    $setup = Get-OfficeSetupFile
    if ($null -eq $setup) {
        Write-VInstallLog -Message ("Office: Setup.exe не найден в {0}" -f $officeDir) -Level 'ERROR'
        return New-VInstallResult -Name 'Microsoft Office 2021' -Ok $false -Error "Setup.exe не найден в $officeDir"
    }

    Write-VInstallLog -Message ("Office: найден установщик: {0}" -f $setup.FullName)
    Write-Host ("Office Setup: {0}" -f $setup.FullName)
    return Start-VInstallProcessBackground `
        -FilePath $setup.FullName `
        -Arguments '' `
        -WorkingDirectory $setup.DirectoryName `
        -DisplayName 'Microsoft Office 2021'
}
