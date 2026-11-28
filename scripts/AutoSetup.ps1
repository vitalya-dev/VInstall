<#
    AutoSetup.ps1
    Последовательный автоматический сценарий.
    Каждый этап дожидается завершения и возвращает результат.
#>

function Invoke-AutoSetupPrograms {
    $items = @(Get-ProgramItems)

    if ($items.Count -eq 0) {
        return New-MinstResult -Name 'Программы из software' -Ok $true -Skipped $true
    }

    $launched = 0
    $skipped = 0
    $launchErrors = 0
    $rebootNeeded = $false

    foreach ($item in $items) {
        switch ($item.Match.Status) {
            'Found' {
                $entry = $item.Match.Entries | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Key) } | Select-Object -First 1
                $result = Invoke-MinstProcess `
                    -FilePath $item.Exe.FullName `
                    -Arguments $entry.Key `
                    -WorkingDirectory (Split-Path -Parent $item.Exe.FullName) `
                    -DisplayName $entry.Name

                Show-MinstResult -Result $result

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
                Write-MinstLog -Message ("Авторежим: пропуск {0} (неоднозначные ключи)" -f $item.Exe.Name) -Level 'WARN'
                $skipped++
            }
            default {
                Write-Host ("[ПРОПУЩЕНО] {0}: тихий ключ не найден." -f $item.DisplayName) -ForegroundColor Yellow
                Write-MinstLog -Message ("Авторежим: пропуск {0} (ключ не найден)" -f $item.Exe.Name) -Level 'WARN'
                $skipped++
            }
        }

        if ($rebootNeeded) { break }
    }

    $resultName = "Программы из software (запущено: $launched, пропущено: $skipped, ошибок запуска: $launchErrors)"

    if ($launchErrors -gt 0) {
        return New-MinstResult -Name $resultName -Ok $false -Error "Не удалось запустить установщиков: $launchErrors" -RebootHint $rebootNeeded
    }

    return New-MinstResult -Name $resultName -Ok $true -RebootHint $rebootNeeded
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
    Write-Host '  6. Активация (MAS)'
    Write-Host '  7. Ярлыки и значки'
    Write-Host ''

    $stages = @(
        [pscustomobject]@{ Number = 1; Title = 'Драйверы (SDI)'; Action = { Invoke-DriverInstall } },
        [pscustomobject]@{ Number = 2; Title = 'Программы из software'; Action = { Invoke-AutoSetupPrograms } },
        [pscustomobject]@{ Number = 3; Title = 'Microsoft Office 2021'; Action = { Invoke-OfficeInstall } },
        [pscustomobject]@{ Number = 4; Title = 'Wi-Fi'; Action = { Invoke-WiFiImport } },
        [pscustomobject]@{ Number = 5; Title = 'Win11Debloat'; Action = { Invoke-Debloat } },
        [pscustomobject]@{ Number = 6; Title = 'Активация (MAS)'; Action = { Invoke-Activation } },
        [pscustomobject]@{ Number = 7; Title = 'Ярлыки и значки'; Action = { Invoke-Shortcuts } }
    )

    $skipInput = Read-MinstInput 'Номера этапов, которые нужно ПРОПУСТИТЬ (через запятую), или Enter — все'
    $skip = @()
    if (-not [string]::IsNullOrWhiteSpace($skipInput)) {
        foreach ($part in ($skipInput -split ',')) {
            $number = 0
            if ([int]::TryParse($part.Trim(), [ref]$number)) {
                $skip += $number
            }
        }
    }

    if (-not (Confirm-MinstAction 'Запустить автоматический режим?')) {
        return New-MinstResult -Name 'Автоматический режим' -Ok $true -Skipped $true
    }

    Write-MinstLog -Message 'Старт автоматического режима'

    $completed = 0
    foreach ($stage in $stages) {
        if ($skip -contains $stage.Number) {
            Write-Host ("[ПРОПУЩЕНО] Этап {0}: {1}" -f $stage.Number, $stage.Title) -ForegroundColor Yellow
            Write-MinstLog -Message ("Авторежим: этап {0} пропущен пользователем" -f $stage.Title) -Level 'WARN'
            continue
        }

        Write-Host ''
        Write-Host ("--- Этап {0}: {1} ---" -f $stage.Number, $stage.Title) -ForegroundColor Cyan
        Write-MinstLog -Message ("Авторежим: этап {0} — {1}" -f $stage.Number, $stage.Title)

        $stageResult = & $stage.Action
        if ($null -eq $stageResult) {
            $stageResult = New-MinstResult -Name $stage.Title -Ok $false -Error 'Этап не вернул результат'
        }

        Show-MinstResult -Result $stageResult

        if (-not $stageResult.Ok) {
            if (-not (Confirm-MinstAction 'Этап завершился с ошибкой. Продолжить выполнение сценария?')) {
                Write-MinstLog -Message ("Авторежим остановлен на этапе: {0}" -f $stage.Title) -Level 'ERROR'
                return New-MinstResult -Name 'Автоматический режим' -Ok $false -Error ("Остановлен на этапе: {0}" -f $stage.Title)
            }
        }

        if ($stageResult.RebootHint) {
            Write-Host ''
            Write-Host '[ВНИМАНИЕ] Установщик сообщил, что требуется перезагрузка.' -ForegroundColor Yellow
            Write-Host 'Автоматический режим остановлен, чтобы не продолжать без перезагрузки.' -ForegroundColor Yellow
            Write-MinstLog -Message ("Авторежим остановлен: требуется перезагрузка после этапа {0}" -f $stage.Title) -Level 'WARN'
            return New-MinstResult -Name 'Автоматический режим' -Ok $true -RebootHint $true
        }

        $completed++
    }

    Write-MinstLog -Message ("Авторежим завершён. Выполнено этапов: {0}" -f $completed)
    return New-MinstResult -Name ("Автоматический режим завершён (выполнено этапов: {0})" -f $completed) -Ok $true
}
