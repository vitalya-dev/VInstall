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

    foreach ($item in $items) {
        switch ($item.Match.Status) {
            'Found' {
                $entry = $item.Match.Entries | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Key) } | Select-Object -First 1
                $result = Invoke-VInstallProcess `
                    -FilePath $item.Exe.FullName `
                    -Arguments $entry.Key `
                    -WorkingDirectory (Split-Path -Parent $item.Exe.FullName) `
                    -DisplayName $entry.Name

                Show-VInstallResult -Result $result

                if ($result.Ok) {
                    $launched++
                } else {
                    $launchErrors++
                }

                if ($result.RebootHint) {
                    $rebootNeeded = $true
                }
            }
            'Ambiguous' {
                Write-Host ("[ПРОПУЩЕНО] {0}: несколько разных ключей в minst.ini." -f $item.DisplayName) -ForegroundColor Yellow
                Write-VInstallLog -Message ("Авторежим: пропуск {0} (неоднозначные ключи)" -f $item.Exe.Name) -Level 'WARN'
                $skipped++
            }
            default {
                Write-Host ("[ПРОПУЩЕНО] {0}: тихий ключ не найден." -f $item.DisplayName) -ForegroundColor Yellow
                Write-VInstallLog -Message ("Авторежим: пропуск {0} (ключ не найден)" -f $item.Exe.Name) -Level 'WARN'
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
        Установка считается завершённой, когда не видно процессов установщика Office
        (Setup.exe, Click-to-Run), Office определяется в системе и есть его ярлыки в меню «Пуск».
    #>
    param(
        [int]$MaxSeconds = 900,
        [int]$IntervalSeconds = 10
    )

    $deadline = (Get-Date).AddSeconds($MaxSeconds)
    $announced = $false

    while ($true) {
        $setupRunning = Test-VInstallOfficeSetupRunning
        $installed = Test-VInstallOfficeInstalled
        $shortcutsReady = if ($installed) { Test-VInstallOfficeShortcutsReady } else { $false }

        if (-not $setupRunning -and $installed -and $shortcutsReady) {
            if ($announced) {
                Write-VInstallLog -Message 'Авторежим: установка Office завершена, установщик не запущен, Office и его ярлыки найдены.'
            }
            return $true
        }

        if (-not $announced) {
            if ($setupRunning -or $installed) {
                Write-Host '  Office ещё устанавливается. Жду завершения установки...' -ForegroundColor Yellow
                Write-VInstallLog -Message 'Авторежим: установка Office ещё идёт, ожидание завершения.'
            } else {
                Write-Host '  Office ещё не найден. Жду окончания установки...' -ForegroundColor Yellow
                Write-VInstallLog -Message 'Авторежим: Office пока не найден, ожидание завершения установки.' -Level 'WARN'
            }
            $announced = $true
        }

        $remaining = [int](($deadline - (Get-Date)).TotalSeconds)
        if ($remaining -le 0) {
            return $false
        }

        Write-Host ("  Ожидание Office: осталось {0} сек." -f $remaining) -ForegroundColor DarkYellow
        $sleepSeconds = [int][Math]::Min($IntervalSeconds, [Math]::Max(1, $remaining))
        Start-Sleep -Seconds $sleepSeconds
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
        return $true
    }

    Write-Host '  Интернет недоступен. Жду подключения...' -ForegroundColor Yellow

    $deadline = (Get-Date).AddSeconds($MaxSeconds)
    while ((Get-Date) -lt $deadline) {
        $remaining = [int](($deadline - (Get-Date)).TotalSeconds)
        if ($remaining -le 0) { break }

        Write-Host ("  Ожидание интернета: осталось {0} сек." -f $remaining) -ForegroundColor DarkYellow
        $sleepSeconds = [int][Math]::Min($IntervalSeconds, [Math]::Max(1, $remaining))
        Start-Sleep -Seconds $sleepSeconds

        if (Test-VInstallInternetConnection) {
            Write-Host '  Интернет появился.' -ForegroundColor Green
            return $true
        }
    }

    return $false
}

function Invoke-AutoSetupActivationStage {
    <#
        Перед активацией ждём Office и интернет.
        Отсутствие Office не отменяет активацию: это значит, что установка ещё идёт.
    #>
    $officeOk = Wait-VInstallOfficeInstalled -MaxSeconds 900 -IntervalSeconds 10

    if ($officeOk) {
        Write-Host '  Office: найден' -ForegroundColor DarkGray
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
    }

    Write-VInstallLog -Message 'Авторежим: ожидание перед активацией завершено, запускаю MAS.'
    return Invoke-Activation -Mode Run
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

    Write-VInstallLog -Message 'Старт автоматического режима (все этапы)'

    $completed = 0
    foreach ($stage in $stages) {
        Write-Host ''
        Write-Host ("--- Этап {0}: {1} ---" -f $stage.Number, $stage.Title) -ForegroundColor Cyan
        Write-VInstallLog -Message ("Авторежим: этап {0} — {1}" -f $stage.Number, $stage.Title)

        $stageResult = & $stage.Action

        if ($null -eq $stageResult -and $stage.BackgroundLaunch) {
            # Успешный фоновый запуск не возвращает результат — это не ошибка этапа.
            Write-VInstallLog -Message ("Авторежим: этап {0} запущен в фоне, ожидание результата не требуется" -f $stage.Title)
            $completed++
            continue
        }

        if ($null -eq $stageResult) {
            $stageResult = New-VInstallResult -Name $stage.Title -Ok $false -Error 'Этап не вернул результат'
        }

        Show-VInstallResult -Result $stageResult

        if (-not $stageResult.Ok) {
            Write-Host '[ВНИМАНИЕ] Этап завершился с ошибкой, продолжаю выполнение сценария.' -ForegroundColor Yellow
            Write-VInstallLog -Message ("Авторежим: ошибка на этапе {0}, продолжаю" -f $stage.Title) -Level 'WARN'
        }

        if ($stageResult.RebootHint) {
            Write-Host ''
            Write-Host '[ВНИМАНИЕ] Установщик сообщил, что требуется перезагрузка.' -ForegroundColor Yellow
            Write-Host 'Автоматический режим остановлен, чтобы не продолжать без перезагрузки.' -ForegroundColor Yellow
            Write-VInstallLog -Message ("Авторежим остановлен: требуется перезагрузка после этапа {0}" -f $stage.Title) -Level 'WARN'
            return New-VInstallResult -Name 'Автоматический режим' -Ok $true -RebootHint $true
        }

        $completed++
    }

    Write-VInstallLog -Message ("Авторежим завершён. Выполнено этапов: {0}" -f $completed)
    return New-VInstallResult -Name ("Автоматический режим завершён (выполнено этапов: {0})" -f $completed) -Ok $true
}
