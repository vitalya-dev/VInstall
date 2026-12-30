<#
    AutoSetup.ps1
    Последовательный автоматический сценарий.
    Каждый этап дожидается завершения и возвращает результат.
#>

function Invoke-AutoSetupPrograms {
    $items = @(Get-ProgramItems)

    if ($items.Count -eq 0) {
        return New-VInstallResult -Name 'Программы из software' -Ok $true -Skipped $true
    }

    $launched = 0
    $skipped = 0
    $launchErrors = 0
    $rebootNeeded = $false

    Write-VInstallLog -Message ("Авторежим: программ в software: {0} (Found: {1}, Ambiguous: {2}, NoKey: {3}, NotFound: {4})" -f `
        $items.Count,
        @($items | Where-Object { $_.Match.Status -eq 'Found' }).Count,
        @($items | Where-Object { $_.Match.Status -eq 'Ambiguous' }).Count,
        @($items | Where-Object { $_.Match.Status -eq 'NoKey' }).Count,
        @($items | Where-Object { $_.Match.Status -eq 'NotFound' }).Count)

    foreach ($item in $items) {
        Write-VInstallLog -Message ("Авторежим: разбор {0}; статус ключа: {1}; записей INI: {2}; вариантов ключей: {3}" -f `
            $item.Exe.Name, $item.Match.Status, @($item.Match.Entries).Count, @($item.Match.Keys).Count)

        switch ($item.Match.Status) {
            'Found' {
                $entry = $item.Match.Entries | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Key) } | Select-Object -First 1
                Write-VInstallLog -Message ("Авторежим: установка {0}; запись INI: {1}; ключ: {2}" -f $item.Exe.Name, $entry.Name, $entry.Key)
                $result = Invoke-VInstallProcess `
                    -FilePath $item.Exe.FullName `
                    -Arguments $entry.Key `
                    -WorkingDirectory (Split-Path -Parent $item.Exe.FullName) `
                    -DisplayName $entry.Name

                Show-VInstallResult -Result $result

                if ($result.Ok) {
                    $launched++
                    Write-VInstallLog -Message ("Авторежим: программа {0} завершена; код: {1}; длительность: {2}; перезагрузка: {3}" -f `
                        $item.Exe.Name, $result.ExitCode, $result.Duration, $result.RebootHint)
                } else {
                    $launchErrors++
                    Write-VInstallLog -Message ("Авторежим: ошибка установки {0}: {1}" -f $item.Exe.Name, $result.Error) -Level 'ERROR'
                }

                if ($result.RebootHint) {
                    $rebootNeeded = $true
                }
            }
            'Ambiguous' {
                Write-Host ("[ПРОПУЩЕНО] {0}: несколько разных ключей в minst.ini." -f $item.DisplayName) -ForegroundColor Yellow
                $keyList = @($item.Match.Keys | ForEach-Object { if ([string]::IsNullOrWhiteSpace($_)) { '(пусто)' } else { $_ } }) -join ' | '
                Write-VInstallLog -Message ("Авторежим: пропуск {0} (неоднозначные ключи: {1})" -f $item.Exe.Name, $keyList) -Level 'WARN'
                $skipped++
            }
            default {
                Write-Host ("[ПРОПУЩЕНО] {0}: тихий ключ не найден." -f $item.DisplayName) -ForegroundColor Yellow
                Write-VInstallLog -Message ("Авторежим: пропуск {0} (ключ не найден; статус: {1}; записей INI: {2})" -f `
                    $item.Exe.Name, $item.Match.Status, @($item.Match.Entries).Count) -Level 'WARN'
                $skipped++
            }
        }

        if ($rebootNeeded) { break }
    }

    $resultName = "Программы из software (запущено: $launched, пропущено: $skipped, ошибок запуска: $launchErrors)"

    if ($launchErrors -gt 0) {
        return New-VInstallResult -Name $resultName -Ok $false -Error "Не удалось запустить установщиков: $launchErrors" -RebootHint $rebootNeeded
    }

    return New-VInstallResult -Name $resultName -Ok $true -RebootHint $rebootNeeded
}

function Test-VInstallOfficeInstalled {
    <#
        Простая проверка, что Office установлен: запись в реестре или WINWORD.EXE
        в стандартных папках. Ничего не запускает и не меняет.
    #>
    $needles = @('Microsoft Office', 'Office 2021', 'Office 2019', 'Office 2016', 'Microsoft 365')
    $uninstallPaths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )

    foreach ($path in $uninstallPaths) {
        try {
            foreach ($app in @(Get-ItemProperty -Path $path -ErrorAction SilentlyContinue)) {
                $name = [string]$app.DisplayName
                if ([string]::IsNullOrWhiteSpace($name)) { continue }
                foreach ($needle in $needles) {
                    if ($name.IndexOf($needle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                        return $true
                    }
                }
            }
        } catch {
            # Раздел реестра может отсутствовать — проверяем дальше.
        }
    }

    $roots = @()
    if (-not [string]::IsNullOrWhiteSpace($env:ProgramFiles)) {
        $roots += (Join-Path $env:ProgramFiles 'Microsoft Office\root\Office16')
        $roots += (Join-Path $env:ProgramFiles 'Microsoft Office\Office16')
    }
    if (-not [string]::IsNullOrWhiteSpace(${env:ProgramFiles(x86)})) {
        $roots += (Join-Path ${env:ProgramFiles(x86)} 'Microsoft Office\root\Office16')
        $roots += (Join-Path ${env:ProgramFiles(x86)} 'Microsoft Office\Office16')
    }

    foreach ($root in $roots) {
        if (Test-Path -LiteralPath (Join-Path $root 'WINWORD.EXE') -PathType Leaf) {
            return $true
        }
    }

    return $false
}

function Test-VInstallOfficeShortcutsReady {
    <#
        Ярлыки Office в меню «Пуск» появляются ближе к концу установки/переустановки.
        Если Office уже был установлен, они есть сразу; во время переустановки могут отсутствовать.
    #>
    foreach ($shortcutName in @(Get-VInstallOfficeShortcutNames)) {
        if ($null -eq (Find-VInstallOfficeShortcut -ShortcutName $shortcutName)) {
            return $false
        }
    }

    return $true
}

function Wait-VInstallOfficeInstalled {
    <#
        Ждёт, пока Office действительно установится.
        Нужно для авторежима: установка идёт в фоне, а записи в реестре и файлы Office
        могут остаться от прошлой установки или появиться ещё до окончания.

        Установка считается завершённой, когда:
        1) процессов установщика нет, Office определяется в системе и есть ярлыки в меню «Пуск»;
        2) либо установка уже завершена по данным Click-to-Run (StreamingFinished = True и VersionToReport),
           Office и ярлыки на месте, у процесса установщика есть окно, а все процессы установщика не расходуют
           ЦП не меньше 20 сек. — значит, висит окно «Office установлен — Закрыть»; окно закрывается
           автоматически, фоновые процессы без окна не завершаются;
        3) либо запасной вариант: те же условия без данных Click-to-Run при простое не меньше 60 сек.
           (на случай, если Click-to-Run не оставил ожидаемых значений в реестре).

        Простой определяется по времени ЦП процессов, а не по проценту загрузки:
        процесс, который показывает окно и ждёт кнопку, не увеличивает KernelModeTime/UserModeTime.

        Ожидание можно прервать нажатием любой клавиши: тогда функция сразу возвращает $null,
        а установка Office продолжается в фоне. При истечении MaxSeconds возвращается $false.
        $true возвращается, если установка подтверждена.
    #>
    param(
        [int]$MaxSeconds = 900,
        [int]$IntervalSeconds = 10
    )

    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    $announced = $false
    $lastLoggedState = ''
    $lastStateLogSeconds = -1e9
    $dialogCloseIdleSeconds = 20
    $idleFallbackSeconds = 60
    # Прирост времени ЦП меньше 0.1 сек. считаем шумом.
    $cpuActiveThresholdTicks = [int64](0.1 * [TimeSpan]::TicksPerSecond)
    $cpuSamples = @{}

    Write-VInstallLog -Message ("Авторежим: ожидание завершения установки Office; максимально {0} сек., интервал проверки {1} сек." -f $MaxSeconds, $IntervalSeconds)

    while ($true) {
        $setupProcesses = @(Get-VInstallOfficeSetupProcesses)
        $windowProcesses = @($setupProcesses | Where-Object { $_.HasWindow })
        $setupRunning = Test-VInstallOfficeSetupRunning
        $installed = Test-VInstallOfficeInstalled
        $shortcutsReady = if ($installed) { Test-VInstallOfficeShortcutsReady } else { $false }
        $configurationReady = if ($installed) { Test-VInstallOfficeConfigurationReady } else { $false }

        $nowSeconds = $timer.Elapsed.TotalSeconds
        $idleSeconds = 0.0
        if ($setupProcesses.Count -gt 0) {
            $newSamples = @{}
            $minIdle = [double]::MaxValue
            foreach ($item in $setupProcesses) {
                $sampleKey = [string]$item.ProcessId
                $since = $nowSeconds
                if ($cpuSamples.ContainsKey($sampleKey)) {
                    $previous = $cpuSamples[$sampleKey]
                    if ($item.CpuTicks -gt ($previous.CpuTicks + $cpuActiveThresholdTicks)) {
                        $since = $nowSeconds
                    } else {
                        $since = $previous.SinceSeconds
                    }
                }
                $newSamples[$sampleKey] = [pscustomobject]@{ CpuTicks = $item.CpuTicks; SinceSeconds = $since }
                $itemIdle = $nowSeconds - $since
                if ($itemIdle -lt $minIdle) {
                    $minIdle = $itemIdle
                }
            }
            $cpuSamples = $newSamples
            $idleSeconds = $minIdle
        } else {
            $cpuSamples = @{}
        }

        $elapsed = [int]$timer.Elapsed.TotalSeconds
        $processList = if ($setupProcesses.Count -gt 0) {
            ($setupProcesses | ForEach-Object { "{0}:{1}" -f $_.Name, $_.ProcessId }) -join ', '
        } else {
            'нет'
        }
        $stateText = "установщик запущен: $setupRunning; Office установлен: $installed; ярлыки Office: $shortcutsReady; признаки завершения Click-to-Run: $configurationReady; простой установщика: $([int]$idleSeconds) сек.; окон установщика: $($windowProcesses.Count); процессы: $processList"

        if ($elapsed -eq 0 -or $stateText -ne $lastLoggedState -or ($nowSeconds - $lastStateLogSeconds) -ge 60) {
            Write-VInstallLog -Message ("Авторежим: проверка Office (прошло {0} сек.): {1}" -f $elapsed, $stateText)
            $lastLoggedState = $stateText
            $lastStateLogSeconds = $nowSeconds
        }

        if (-not $setupRunning -and $installed -and $shortcutsReady) {
            Write-VInstallLog -Message ("Авторежим: ожидание Office завершено успешно за {0} сек.: {1}" -f $elapsed, $stateText)
            return $true
        }

        # Установка уже завершена, но висит окно «Office установлен — Закрыть», которое блокирует процесс.
        if ($installed -and $shortcutsReady -and $setupProcesses.Count -gt 0 -and $windowProcesses.Count -gt 0 -and
            ($idleSeconds -ge $dialogCloseIdleSeconds) -and
            ($configurationReady -or $idleSeconds -ge $idleFallbackSeconds)) {
            Write-Host '  Office установлен. Закрываю окно завершения установщика...' -ForegroundColor DarkGray
            Write-VInstallLog -Message ("Авторежим: установка Office завершена (простой установщика {0} сек.), закрываю окно завершения: {1}" -f [int]$idleSeconds, $stateText)
            $closed = Close-VInstallOfficeSetupWindow
            Write-VInstallLog -Message ("Авторежим: ожидание Office завершено за {0} сек.; окно установщика закрыто: {1}; {2}" -f $elapsed, $closed, $stateText)
            return $true
        }

        if (-not $announced) {
            if ($setupRunning -or $installed) {
                Write-Host '  Office ещё устанавливается. Жду завершения установки...' -ForegroundColor Yellow
                Write-VInstallLog -Message ("Авторежим: установка Office ещё идёт ({0}), ожидание завершения." -f $stateText)
            } else {
                Write-Host '  Office ещё не найден. Жду окончания установки...' -ForegroundColor Yellow
                Write-VInstallLog -Message ("Авторежим: Office пока не найден ({0}), ожидание завершения установки." -f $stateText) -Level 'WARN'
            }
            $announced = $true
        }

        $remaining = [int]($MaxSeconds - $timer.Elapsed.TotalSeconds)
        if ($remaining -le 0) {
            Write-VInstallLog -Message ("Авторежим: истекло время ожидания Office ({0} сек.): {1}" -f $MaxSeconds, $stateText) -Level 'WARN'
            return $false
        }

        Write-Host ("  Ожидание Office: осталось {0} сек. (любая клавиша — пропустить)" -f $remaining) -ForegroundColor DarkYellow
        $sleepSeconds = [int][Math]::Min($IntervalSeconds, [Math]::Max(1, $remaining))
        $skippedByUser = Wait-VInstallSecondsOrKey -Seconds $sleepSeconds
        if ($skippedByUser) {
            $elapsed = [int]$timer.Elapsed.TotalSeconds
            Write-Host '  Ожидание Office пропущено пользователем. Продолжаю сценарий.' -ForegroundColor Yellow
            Write-VInstallLog -Message ("Авторежим: ожидание Office прервано пользователем через {0} сек.: {1}" -f $elapsed, $stateText) -Level 'WARN'
            return $null
        }
    }
}

function Test-VInstallInternetConnection {
    <#
        Быстрая проверка доступа в сеть. Только проверка, без загрузок.
    #>
    try {
        if (Test-Connection -ComputerName '8.8.8.8' -Count 1 -Quiet -ErrorAction SilentlyContinue) {
            return $true
        }
    } catch {
        # ICMP может быть запрещён — пробуем DNS.
    }

    try {
        $addresses = [System.Net.Dns]::GetHostAddresses('www.microsoft.com')
        if ($null -ne $addresses -and $addresses.Length -gt 0) {
            return $true
        }
    } catch {
        # Сети нет.
    }

    return $false
}

function Wait-VInstallInternetConnection {
    <#
        Ждёт появления сети, если сразу интернета нет.
        Ограничено по времени, чтобы авторежим не висел бесконечно.
    #>
    param(
        [int]$MaxSeconds = 300,
        [int]$IntervalSeconds = 5
    )

    if (Test-VInstallInternetConnection) {
        Write-VInstallLog -Message 'Авторежим: интернет доступен сразу.'
        return $true
    }

    Write-Host '  Интернет недоступен. Жду подключения...' -ForegroundColor Yellow
    Write-VInstallLog -Message ("Авторежим: интернет недоступен, ожидание до {0} сек. (интервал проверки {1} сек.)." -f $MaxSeconds, $IntervalSeconds) -Level 'WARN'

    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    $checkNumber = 0
    while ($timer.Elapsed.TotalSeconds -lt $MaxSeconds) {
        $remaining = [int]($MaxSeconds - $timer.Elapsed.TotalSeconds)
        if ($remaining -le 0) { break }

        Write-Host ("  Ожидание интернета: осталось {0} сек." -f $remaining) -ForegroundColor DarkYellow
        $sleepSeconds = [int][Math]::Min($IntervalSeconds, [Math]::Max(1, $remaining))
        Start-Sleep -Seconds $sleepSeconds

        $checkNumber++
        if (Test-VInstallInternetConnection) {
            Write-Host '  Интернет появился.' -ForegroundColor Green
            Write-VInstallLog -Message ("Авторежим: интернет появился (проверка {0})." -f $checkNumber)
            return $true
        }
        Write-VInstallLog -Message ("Авторежим: проверка интернета {0}: сети пока нет." -f $checkNumber)
    }

    Write-VInstallLog -Message ("Авторежим: интернет не появился за {0} сек. (проверок: {1})." -f $MaxSeconds, $checkNumber) -Level 'WARN'
    return $false
}

function Invoke-AutoSetupActivationStage {
    <#
        Перед активацией ждём Office и интернет.
        Отсутствие Office не отменяет активацию: это значит, что установка ещё идёт.
    #>
    Write-VInstallLog -Message 'Авторежим: этап активации — ожидание Office и интернета.'
    $officeStatus = 'не найден после ожидания 15 минут'
    $officeOk = Wait-VInstallOfficeInstalled -MaxSeconds 900 -IntervalSeconds 10

    if ($null -eq $officeOk) {
        $officeStatus = 'ожидание пропущено пользователем'
        Write-Host '[ПРОПУСК] Ожидание Office прервано пользователем. Активацию запускаем всё равно.' -ForegroundColor Yellow
        Write-VInstallLog -Message 'Авторежим: ожидание Office пропущено пользователем; активация запускается всё равно.' -Level 'WARN'
    } elseif ($officeOk) {
        $officeStatus = 'найден'
        Write-Host '  Office: найден' -ForegroundColor DarkGray
        Write-VInstallLog -Message 'Авторежим: ожидание Office завершено успешно.'
    } else {
        Write-Host '[ВНИМАНИЕ] Office не найден после ожидания 15 минут. Активацию запускаем всё равно.' -ForegroundColor Yellow
        Write-VInstallLog -Message 'Авторежим: Office не найден после ожидания 15 минут; активация запускается всё равно.' -Level 'WARN'
    }

    $internetOk = Wait-VInstallInternetConnection -MaxSeconds 300 -IntervalSeconds 5

    if (-not $internetOk) {
        Write-Host '[ВНИМАНИЕ] Интернет недоступен после ожидания 5 минут. Запускаем активацию всё равно.' -ForegroundColor Yellow
        Write-VInstallLog -Message 'Авторежим: интернет недоступен после ожидания 5 минут; активация запускается всё равно.' -Level 'WARN'
    } else {
        Write-Host '  Интернет: доступен' -ForegroundColor DarkGray
        Write-VInstallLog -Message 'Авторежим: ожидание интернета завершено успешно.'
    }

    Write-VInstallLog -Message ("Авторежим: ожидание перед активацией завершено (Office: {0}; интернет: {1}), запускаю MAS." -f $officeStatus, $internetOk)
    $activationResult = Invoke-Activation -Mode Run
    if ($null -eq $activationResult) {
        Write-VInstallLog -Message 'Авторежим: MAS запущен в фоне.'
    } else {
        Write-VInstallLog -Message ("Авторежим: результат запуска MAS: Ok={0}; Error={1}" -f $activationResult.Ok, $activationResult.Error) -Level $(if ($activationResult.Ok) { 'INFO' } else { 'ERROR' })
    }
    return $activationResult
}

function Invoke-AutoSetup {
    Clear-Host
    Write-Host '==================================================='
    Write-Host '              АВТОМАТИЧЕСКИЙ РЕЖИМ'
    Write-Host '==================================================='
    Write-Host ''
    Write-Host 'Этапы:'
    Write-Host '  1. Драйверы (SDI)'
    Write-Host '  2. Все программы из software'
    Write-Host '  3. Microsoft Office 2021'
    Write-Host '  4. Wi-Fi'
    Write-Host '  5. Win11Debloat'
    Write-Host '  6. Активация (MAS, после ожидания Office и интернета)'
    Write-Host '  7. Ярлыки и значки'
    Write-Host ''

    $stages = @(
        [pscustomobject]@{ Number = 1; Title = 'Драйверы (SDI)'; Action = { Invoke-DriverInstall }; BackgroundLaunch = $true },
        [pscustomobject]@{ Number = 2; Title = 'Программы из software'; Action = { Invoke-AutoSetupPrograms }; BackgroundLaunch = $false },
        [pscustomobject]@{ Number = 3; Title = 'Microsoft Office 2021'; Action = { Invoke-OfficeInstall }; BackgroundLaunch = $true },
        [pscustomobject]@{ Number = 4; Title = 'Wi-Fi'; Action = { Invoke-WiFiImport }; BackgroundLaunch = $false },
        [pscustomobject]@{ Number = 5; Title = 'Win11Debloat'; Action = { Invoke-Debloat -Mode Run }; BackgroundLaunch = $true },
        [pscustomobject]@{ Number = 6; Title = 'Активация (MAS)'; Action = { Invoke-AutoSetupActivationStage }; BackgroundLaunch = $true },
        [pscustomobject]@{ Number = 7; Title = 'Ярлыки и значки'; Action = { Invoke-Shortcuts }; BackgroundLaunch = $false }
    )

    $autoTimer = [System.Diagnostics.Stopwatch]::StartNew()
    Write-VInstallLog -Message ("Старт автоматического режима (все этапы). Этапов: {0}" -f $stages.Count)
    foreach ($stage in $stages) {
        Write-VInstallLog -Message ("Авторежим: план этапа {0}: {1}; фоновый запуск: {2}" -f $stage.Number, $stage.Title, $stage.BackgroundLaunch)
    }

    $completed = 0
    $failed = 0
    foreach ($stage in $stages) {
        $stageTimer = [System.Diagnostics.Stopwatch]::StartNew()
        Write-Host ''
        Write-Host ("--- Этап {0}: {1} ---" -f $stage.Number, $stage.Title) -ForegroundColor Cyan
        Write-VInstallLog -Message ("Авторежим: этап {0} — {1}" -f $stage.Number, $stage.Title)

        $stageResult = $null
        try {
            $stageResult = & $stage.Action
        } catch {
            Write-VInstallErrorLog -Context ("Авторежим: исключение на этапе {0} ({1})" -f $stage.Number, $stage.Title) -ErrorRecord $_
            $stageResult = New-VInstallResult -Name $stage.Title -Ok $false -Error $_.Exception.Message -Duration $stageTimer.Elapsed
        }
        $stageDuration = $stageTimer.Elapsed

        if ($null -eq $stageResult -and $stage.BackgroundLaunch) {
            # Успешный фоновый запуск не возвращает результат — это не ошибка этапа.
            Write-VInstallLog -Message ("Авторежим: этап {0} запущен в фоне, ожидание результата не требуется; длительность: {1}" -f $stage.Title, $stageDuration.ToString('hh\:mm\:ss'))
            $completed++
            continue
        }

        if ($null -eq $stageResult) {
            $stageResult = New-VInstallResult -Name $stage.Title -Ok $false -Error 'Этап не вернул результат'
            Write-VInstallLog -Message ("Авторежим: этап {0} не вернул результат" -f $stage.Title) -Level 'ERROR'
        }

        Show-VInstallResult -Result $stageResult

        Write-VInstallLog -Message ("Авторежим: итог этапа {0} ({1}): Ok={2}; Error={3}; ExitCode={4}; Skipped={5}; RebootHint={6}; длительность: {7}" -f `
            $stage.Number, $stage.Title, $stageResult.Ok, $stageResult.Error, $stageResult.ExitCode, $stageResult.Skipped, $stageResult.RebootHint, $stageDuration.ToString('hh\:mm\:ss'))

        if (-not $stageResult.Ok) {
            $failed++
            Write-Host '[ВНИМАНИЕ] Этап завершился с ошибкой, продолжаю выполнение сценария.' -ForegroundColor Yellow
            Write-VInstallLog -Message ("Авторежим: ошибка на этапе {0} ({1}): {2}; продолжаю" -f $stage.Number, $stage.Title, $stageResult.Error) -Level 'WARN'
        }

        if ($stageResult.RebootHint) {
            Write-Host ''
            Write-Host '[ВНИМАНИЕ] Установщик сообщил, что требуется перезагрузка.' -ForegroundColor Yellow
            Write-Host 'Автоматический режим остановлен, чтобы не продолжать без перезагрузки.' -ForegroundColor Yellow
            Write-VInstallLog -Message ("Авторежим остановлен: требуется перезагрузка после этапа {0} ({1})" -f $stage.Number, $stage.Title) -Level 'WARN'
            return New-VInstallResult -Name 'Автоматический режим' -Ok $true -RebootHint $true -Duration $autoTimer.Elapsed
        }

        $completed++
    }

    $autoDuration = $autoTimer.Elapsed
    Write-VInstallLog -Message ("Авторежим завершён. Выполнено этапов: {0}; с ошибками: {1}; длительность: {2}" -f $completed, $failed, $autoDuration.ToString('hh\:mm\:ss'))
    return New-VInstallResult -Name ("Автоматический режим завершён (выполнено этапов: {0})" -f $completed) -Ok $true -Duration $autoDuration
}
