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

function Test-VInstallOfficeSetupRunning {
    <#
        Проверяет, идёт ли ещё установка/переустановка Office.
        Setup.exe из integrations/Office после старта передаёт работу Click-to-Run и может быстро завершиться,
        поэтому дополнительно проверяем процессы Click-to-Run и признак незавершённого streaming.
    #>
    $officeDir = Join-Path $script:ProjectRoot 'integrations\Office'
    $officePrefix = [System.IO.Path]::GetFullPath($officeDir).TrimEnd('\') + '\'

    $clickToRunDir = Get-VInstallOfficeClientFolder
    $clickToRunPrefix = $null
    if ($null -ne $clickToRunDir) {
        $clickToRunPrefix = [System.IO.Path]::GetFullPath($clickToRunDir).TrimEnd('\') + '\'
    }

    $processes = @()
    try {
        $processes = @(Get-CimInstance -ClassName Win32_Process `
            -Filter "Name = 'Setup.exe' OR Name = 'OfficeSetup.exe' OR Name = 'OfficeC2RClient.exe'" `
            -ErrorAction Stop)
    } catch {
        $processes = @(Get-Process -Name 'Setup', 'OfficeSetup', 'OfficeC2RClient' -ErrorAction SilentlyContinue)
    }

    foreach ($process in $processes) {
        $name = ''
        try {
            $name = [System.IO.Path]::GetFileNameWithoutExtension([string]$process.Name)
        } catch {
            $name = ''
        }

        if ($name -ieq 'OfficeC2RClient' -or $name -ieq 'OfficeSetup') {
            return $true
        }

        $path = $null
        try {
            if ($process.PSObject.Properties['ExecutablePath']) {
                $path = [string]$process.ExecutablePath
            }
            if ([string]::IsNullOrWhiteSpace($path) -and $process.PSObject.Properties['Path']) {
                $path = [string]$process.Path
            }
        } catch {
            continue
        }

        if ([string]::IsNullOrWhiteSpace($path)) { continue }

        try {
            $fullPath = [System.IO.Path]::GetFullPath($path)
            if ($fullPath.StartsWith($officePrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $true
            }
            if ($null -ne $clickToRunPrefix -and $fullPath.StartsWith($clickToRunPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $true
            }
        } catch {
            continue
        }
    }

    try {
        $configuration = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction Stop
        if ($null -ne $configuration.PSObject.Properties['StreamingFinished']) {
            $streamingFinished = [string]$configuration.StreamingFinished
            if ($streamingFinished -ieq 'False' -or $streamingFinished -eq '0') {
                return $true
            }
        }
    } catch {
        # Ключа Click-to-Run может не быть — значит, установка не идёт.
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
