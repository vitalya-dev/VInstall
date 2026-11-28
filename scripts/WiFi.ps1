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

    $process = Start-Process -FilePath $netsh -ArgumentList $Arguments -Wait -PassThru -WindowStyle Hidden -ErrorAction Stop
    return $process.ExitCode
}

function Invoke-WiFiImport {
    $resultName = 'Wi-Fi'
    $wifiDir = Join-Path $script:ProjectRoot 'wifi_profiles'

    if (-not (Test-Path -LiteralPath $wifiDir -PathType Container)) {
        return New-VInstallResult -Name $resultName -Ok $false -Error "Каталог не найден: $wifiDir"
    }

    $profiles = @(Get-ChildItem -LiteralPath $wifiDir -Filter '*.xml' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($profiles.Count -eq 0) {
        return New-VInstallResult -Name $resultName -Ok $false -Error "В $wifiDir нет XML-профилей"
    }

    $added = 0
    $failed = 0
    $profileNames = New-Object System.Collections.ArrayList

    foreach ($profile in $profiles) {
        try {
            $exitCode = Invoke-NetshWlan -Arguments ('wlan add profile filename="{0}"' -f $profile.FullName)
        } catch {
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
            }
        } catch {
            Write-VInstallLog -Message ("Не удалось прочитать имя профиля {0}: {1}" -f $profile.Name, $_.Exception.Message) -Level 'WARN'
        }
    }

    foreach ($profileName in $profileNames) {
        try {
            $connectCode = Invoke-NetshWlan -Arguments ('wlan connect name="{0}"' -f $profileName)
            Write-VInstallLog -Message ("Отправлена команда подключения к Wi-Fi: {0} (код {1})" -f $profileName, $connectCode)
        } catch {
            Write-VInstallLog -Message ("Ошибка подключения к Wi-Fi {0}: {1}" -f $profileName, $_.Exception.Message) -Level 'WARN'
        }
    }

    $summary = "{0} (добавлено профилей: {1}, ошибок: {2})" -f $resultName, $added, $failed

    if ($failed -gt 0) {
        return New-VInstallResult -Name $summary -Ok $false -Error "Не удалось добавить профилей: $failed"
    }

    return New-VInstallResult -Name $summary -Ok $true
}
