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

function Wait-VInstallOfficeDelay {
    <#
        Простое ожидание перед активацией: не дольше MaxSeconds или до нажатия любой клавиши.
        Ничего не проверяет и не закрывает окна установщика.
        Возвращает $true, если пользователь пропустил ожидание клавишей, и $false, если время вышло.
    #>
    param(
        [int]$MaxSeconds = 300,
        [int]$IntervalSeconds = 10
    )

    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    Write-VInstallLog -Message ("Авторежим: ожидание Office перед активацией; максимум {0} сек., интервал {1} сек., любая клавиша — пропустить." -f $MaxSeconds, $IntervalSeconds)

    while ($true) {
        $remaining = [int]($MaxSeconds - $timer.Elapsed.TotalSeconds)
        if ($remaining -le 0) {
            Write-VInstallLog -Message ("Авторежим: ожидание Office перед активацией завершено по времени ({0} сек.)." -f [int]$timer.Elapsed.TotalSeconds)
            return $false
        }

        Write-Host ("  Ожидание Office: осталось {0} сек. (любая клавиша — пропустить)" -f $remaining) -ForegroundColor DarkYellow
        $sleepSeconds = [int][Math]::Min($IntervalSeconds, [Math]::Max(1, $remaining))
        if (Wait-VInstallSecondsOrKey -Seconds $sleepSeconds) {
            $elapsed = [int]$timer.Elapsed.TotalSeconds
            Write-Host '  Ожидание Office пропущено пользователем. Продолжаю сценарий.' -ForegroundColor Yellow
            Write-VInstallLog -Message ("Авторежим: ожидание Office прервано пользователем через {0} сек." -f $elapsed) -Level 'WARN'
            return $true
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
        Если есть XML-профили Wi-Fi и появился Wi-Fi адаптер, импортирует профили
        и периодически повторяет подключение. На ПК без Wi-Fi адаптера просто проверяет интернет.
    #>
    param(
        [int]$MaxSeconds = 300,
        [int]$IntervalSeconds = 5,
        [int]$WiFiReconnectSeconds = 20
    )

    if (Test-VInstallInternetConnection) {
        Write-VInstallLog -Message 'Авторежим: интернет доступен сразу.'
        return $true
    }

    $wifiProfileNames = @(Get-VInstallWiFiProfileNames)
    $wifiProfileCount = $wifiProfileNames.Count
    $wifiAdapterLogged = $false
    $wifiImported = $false
    $wifiConnectAttempts = 0
    $nextWifiConnectSeconds = 0.0

    Write-Host '  Интернет недоступен. Жду подключения...' -ForegroundColor Yellow
    Write-VInstallLog -Message ("Авторежим: интернет недоступен, ожидание до {0} сек. (интервал проверки {1} сек.); Wi-Fi профилей: {2}." -f $MaxSeconds, $IntervalSeconds, $wifiProfileCount) -Level 'WARN'

    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    $checkNumber = 0
    while ($timer.Elapsed.TotalSeconds -lt $MaxSeconds) {
        $remaining = [int]($MaxSeconds - $timer.Elapsed.TotalSeconds)
        if ($remaining -le 0) { break }

        if ($wifiProfileCount -gt 0) {
            $adapter = Get-VInstallWiFiAdapter
            if ($null -ne $adapter) {
                if (-not $wifiAdapterLogged) {
                    $wifiAdapterLogged = $true
                    Write-Host ("  Wi-Fi адаптер найден: {0}" -f $adapter.Description) -ForegroundColor DarkGray
                    Write-VInstallLog -Message ("Авторежим: Wi-Fi адаптер найден: {0} ({1}); импортирую профили и подключаюсь." -f $adapter.Name, $adapter.Description)
                }

                $nowSeconds = $timer.Elapsed.TotalSeconds
                if (-not $wifiImported -and $nowSeconds -ge $nextWifiConnectSeconds) {
                    $wifiConnectAttempts++
                    Write-VInstallLog -Message ("Авторежим: импорт и подключение Wi-Fi профилей в ожидании интернета (попытка {0})." -f $wifiConnectAttempts)
                    $importResult = Invoke-WiFiImport
                    if ($null -eq $importResult -or $importResult.Ok) {
                        $wifiImported = $true
                    } else {
                        Write-VInstallLog -Message ("Авторежим: импорт Wi-Fi профилей завершился с ошибкой: {0}" -f $importResult.Error) -Level 'WARN'
                    }
                    $nextWifiConnectSeconds = $nowSeconds + $WiFiReconnectSeconds
                } elseif ($wifiImported -and $nowSeconds -ge $nextWifiConnectSeconds) {
                    $wifiConnectAttempts++
                    Write-VInstallLog -Message ("Авторежим: повторная попытка подключения Wi-Fi (попытка {0})." -f $wifiConnectAttempts)
                    Connect-VInstallWiFiProfiles -ProfileNames $wifiProfileNames
                    $nextWifiConnectSeconds = $nowSeconds + $WiFiReconnectSeconds
                }
            }
        }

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

    Write-VInstallLog -Message ("Авторежим: интернет не появился за {0} сек. (проверок: {1}; попыток Wi-Fi: {2})." -f $MaxSeconds, $checkNumber, $wifiConnectAttempts) -Level 'WARN'
    return $false
}

function Invoke-AutoSetupWiFiStage {
    <#
        Этап Wi-Fi в авторежиме: если беспроводного адаптера нет (стационарный ПК
        или драйвер ещё не установлен), этап пропускается без ошибки.
        Если адаптер появится позже, профили импортирует и подключение повторит
        Wait-VInstallInternetConnection.
    #>
    $adapter = Get-VInstallWiFiAdapter
    if ($null -eq $adapter) {
        Write-Host '  Wi-Fi адаптер не найден — импорт профилей пропущен.' -ForegroundColor DarkGray
        Write-VInstallLog -Message 'Авторежим: Wi-Fi адаптер не найден — этап Wi-Fi пропущен (стационарный ПК или драйвер ещё не установлен).' -Level 'WARN'
        return New-VInstallResult -Name 'Wi-Fi (адаптер не найден)' -Ok $true -Skipped $true
    }

    Write-VInstallLog -Message ("Авторежим: Wi-Fi адаптер найден: {0} ({1}); импорт профилей." -f $adapter.Name, $adapter.Description)
    return Invoke-WiFiImport
}

function Invoke-AutoSetupActivationStage {
    <#
        Перед активацией ждём Office и интернет.
        Отсутствие Office не отменяет активацию: это значит, что установка ещё идёт.
    #>
    Write-VInstallLog -Message 'Авторежим: этап активации — ожидание Office и интернета.'
    $officeStatus = 'ожидание 5 минут завершено'
    $officeSkipped = Wait-VInstallOfficeDelay -MaxSeconds 300 -IntervalSeconds 10

    if ($officeSkipped) {
        $officeStatus = 'ожидание пропущено пользователем'
        Write-Host '  Ожидание Office пропущено пользователем.' -ForegroundColor Yellow
        Write-VInstallLog -Message 'Авторежим: ожидание Office пропущено пользователем; запускаю дальнейшие шаги.' -Level 'WARN'
    } else {
        Write-Host '  Ожидание Office 5 минут завершено.' -ForegroundColor DarkGray
        Write-VInstallLog -Message 'Авторежим: ожидание Office 5 минут завершено; запускаю дальнейшие шаги.'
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
        [pscustomobject]@{ Number = 4; Title = 'Wi-Fi'; Action = { Invoke-AutoSetupWiFiStage }; BackgroundLaunch = $false },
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
