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

    foreach ($profileName in $profileNames) {
        try {
            Write-VInstallLog -Message ("Wi-Fi: подключение к профилю {0}" -f $profileName)
            $connectCode = Invoke-NetshWlan -Arguments ('wlan connect name="{0}"' -f $profileName)
            $connectLevel = if ($connectCode -eq 0) { 'INFO' } else { 'WARN' }
            Write-VInstallLog -Message ("Отправлена команда подключения к Wi-Fi: {0} (код {1})" -f $profileName, $connectCode) -Level $connectLevel
        } catch {
            Write-VInstallErrorLog -Context ("Ошибка подключения к Wi-Fi {0}" -f $profileName) -ErrorRecord $_ -Additional ("профиль: {0}" -f $profileName)
        }
    }

    $summary = "{0} (добавлено профилей: {1}, ошибок: {2})" -f $resultName, $added, $failed

    if ($failed -gt 0) {
        return New-VInstallResult -Name $summary -Ok $false -Error "Не удалось добавить профилей: $failed"
    }

    return New-VInstallResult -Name $summary -Ok $true
}
