<#
    WiFi.ps1
    Импорт XML-профилей из wifi_profiles/ и подключение к ним.
    Содержимое профилей (включая пароли) в консоль и лог не выводится.
#>

function Invoke-NetshWlan {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Arguments
    )

    $netsh = Join-Path $env:SystemRoot 'System32\netsh.exe'
    if (-not (Test-Path -LiteralPath $netsh -PathType Leaf)) {
        throw "netsh.exe не найден: $netsh"
    }

    Write-VInstallLog -Message ("Wi-Fi: запуск {0} с аргументами: {1}" -f $netsh, $Arguments)
    $process = Start-Process -FilePath $netsh -ArgumentList $Arguments -Wait -PassThru -WindowStyle Hidden -ErrorAction Stop
    Write-VInstallLog -Message ("Wi-Fi: netsh завершён; PID: {0}; код: {1}" -f $process.Id, $process.ExitCode)
    return $process.ExitCode
}

function Get-VInstallWiFiAdapter {
    <#
        Возвращает первый найденный физический беспроводной адаптер или $null.
        Проверяет, что служба WlanSvc запущена и в системе есть Wi-Fi адаптер.
        Запасной вариант определения — netsh wlan show interfaces.
    #>
    try {
        $service = Get-Service -Name 'WlanSvc' -ErrorAction Stop
        if ($service.Status -ne 'Running') {
            return $null
        }
    } catch {
        return $null
    }

    try {
        $adapters = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object {
            $medium = 0
            if ($null -ne $_.PSObject.Properties['NdisPhysicalMedium']) {
                try { $medium = [int]$_.NdisPhysicalMedium } catch { $medium = 0 }
            }
            ($medium -eq 9 -or $medium -eq 1) -or
            ([string]$_.InterfaceDescription -match 'Wi-?Fi|Wireless|WLAN|802\.11|Беспроводн')
        })

        if ($adapters.Count -gt 0) {
            return [pscustomobject]@{
                Name        = [string]$adapters[0].Name
                Description = [string]$adapters[0].InterfaceDescription
                Status      = [string]$adapters[0].Status
            }
        }
    } catch {
        # Модуль NetAdapter недоступен — проверим через netsh.
    }

    try {
        $netsh = Join-Path $env:SystemRoot 'System32\netsh.exe'
        if (Test-Path -LiteralPath $netsh -PathType Leaf) {
            $output = @(& $netsh wlan show interfaces 2>$null)
            if ($LASTEXITCODE -eq 0 -and $output.Count -gt 0) {
                $text = ($output -join "`n")
                if ($text -match '(?im)^\s*(Name|Имя)\s*:') {
                    return [pscustomobject]@{
                        Name        = 'Wi-Fi'
                        Description = 'netsh wlan interface'
                        Status      = 'Unknown'
                    }
                }
            }
        }
    } catch {
        # netsh недоступен — адаптер не определён.
    }

    return $null
}

function Get-VInstallWiFiProfileNames {
    <#
        Возвращает уникальные имена профилей из XML в wifi_profiles/.
        Содержимое профилей и пароли не логируются.
    #>
    $wifiDir = Join-Path $script:ProjectRoot 'wifi_profiles'
    $names = New-Object System.Collections.ArrayList

    if (-not (Test-Path -LiteralPath $wifiDir -PathType Container)) {
        return @()
    }

    $profiles = @(Get-ChildItem -LiteralPath $wifiDir -Filter '*.xml' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    foreach ($profile in $profiles) {
        try {
            [xml]$xml = [System.IO.File]::ReadAllText($profile.FullName)
            $profileName = [string]$xml.WLANProfile.name
            if ([string]::IsNullOrWhiteSpace($profileName)) { continue }

            $alreadyKnown = $false
            foreach ($known in $names) {
                if ([string]::Equals($known, $profileName, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $alreadyKnown = $true
                    break
                }
            }
            if (-not $alreadyKnown) {
                [void]$names.Add($profileName)
            }
        } catch {
            Write-VInstallLog -Message ("Не удалось прочитать имя профиля {0}: {1}" -f $profile.Name, $_.Exception.Message) -Level 'WARN'
        }
    }

    return @($names)
}

function Connect-VInstallWiFiProfiles {
    <#
        Отправляет netsh wlan connect для указанных профилей (или для всех профилей из wifi_profiles/).
        Используется при импорте и при повторных попытках подключения в ожидании интернета.
    #>
    param(
        [string[]]$ProfileNames
    )

    if ($null -eq $ProfileNames -or $ProfileNames.Count -eq 0) {
        $ProfileNames = @(Get-VInstallWiFiProfileNames)
    }

    foreach ($profileName in $ProfileNames) {
        if ([string]::IsNullOrWhiteSpace($profileName)) { continue }

        try {
            Write-VInstallLog -Message ("Wi-Fi: подключение к профилю {0}" -f $profileName)
            $connectCode = Invoke-NetshWlan -Arguments ('wlan connect name="{0}"' -f $profileName)
            $connectLevel = if ($connectCode -eq 0) { 'INFO' } else { 'WARN' }
            Write-VInstallLog -Message ("Отправлена команда подключения к Wi-Fi: {0} (код {1})" -f $profileName, $connectCode) -Level $connectLevel
        } catch {
            Write-VInstallErrorLog -Context ("Ошибка подключения к Wi-Fi {0}" -f $profileName) -ErrorRecord $_ -Additional ("профиль: {0}" -f $profileName)
        }
    }
}

function Invoke-WiFiImport {
    $resultName = 'Wi-Fi'
    $wifiDir = Join-Path $script:ProjectRoot 'wifi_profiles'
    Write-VInstallLog -Message ("Wi-Fi: импорт профилей из {0}" -f $wifiDir)

    if (-not (Test-Path -LiteralPath $wifiDir -PathType Container)) {
        Write-VInstallLog -Message ("Wi-Fi: каталог профилей не найден: {0}" -f $wifiDir) -Level 'ERROR'
        return New-VInstallResult -Name $resultName -Ok $false -Error "Каталог не найден: $wifiDir"
    }

    $profiles = @(Get-ChildItem -LiteralPath $wifiDir -Filter '*.xml' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($profiles.Count -eq 0) {
        Write-VInstallLog -Message ("Wi-Fi: в {0} нет XML-профилей" -f $wifiDir) -Level 'ERROR'
        return New-VInstallResult -Name $resultName -Ok $false -Error "В $wifiDir нет XML-профилей"
    }
    Write-VInstallLog -Message ("Wi-Fi: найдено XML-профилей: {0}" -f $profiles.Count)

    $added = 0
    $failed = 0
    $profileNames = New-Object System.Collections.ArrayList

    foreach ($profile in $profiles) {
        try {
            $exitCode = Invoke-NetshWlan -Arguments ('wlan add profile filename="{0}"' -f $profile.FullName)
        } catch {
            Write-VInstallErrorLog -Context ("Wi-Fi: ошибка добавления профиля {0}" -f $profile.Name) -ErrorRecord $_
            return New-VInstallResult -Name $resultName -Ok $false -Error $_.Exception.Message
        }

        if ($exitCode -eq 0) {
            $added++
            Write-VInstallLog -Message ("Wi-Fi профиль добавлен: {0}" -f $profile.Name)
        } else {
            $failed++
            Write-VInstallLog -Message ("Wi-Fi профиль не добавлен: {0} (код {1})" -f $profile.Name, $exitCode) -Level 'WARN'
        }

        try {
            [xml]$xml = [System.IO.File]::ReadAllText($profile.FullName)
            $profileName = [string]$xml.WLANProfile.name
            if (-not [string]::IsNullOrWhiteSpace($profileName)) {
                [void]$profileNames.Add($profileName)
                Write-VInstallLog -Message ("Wi-Fi: имя профиля из {0}: {1}" -f $profile.Name, $profileName)
            }
        } catch {
            Write-VInstallLog -Message ("Не удалось прочитать имя профиля {0}: {1}" -f $profile.Name, $_.Exception.Message) -Level 'WARN'
        }
    }

    Connect-VInstallWiFiProfiles -ProfileNames @($profileNames)

    $summary = "{0} (добавлено профилей: {1}, ошибок: {2})" -f $resultName, $added, $failed

    if ($failed -gt 0) {
        return New-VInstallResult -Name $summary -Ok $false -Error "Не удалось добавить профилей: $failed"
    }

    return New-VInstallResult -Name $summary -Ok $true
}
