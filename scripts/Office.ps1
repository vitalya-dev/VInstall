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

function Test-VInstallOfficeSetupRunning {
    <#
        Проверяет, идёт ли ещё установка Office: запущен ли Setup.exe из integrations/Office.
        Нужно потому, что записи в реестре и WINWORD.EXE появляются раньше окончания установки.
    #>
    $officeDir = Join-Path $script:ProjectRoot 'integrations\Office'
    $officePrefix = [System.IO.Path]::GetFullPath($officeDir).TrimEnd('\') + '\'

    try {
        $processes = @(Get-CimInstance -ClassName Win32_Process -Filter "Name = 'Setup.exe'" -ErrorAction Stop)
    } catch {
        $processes = @(Get-Process -Name 'Setup' -ErrorAction SilentlyContinue)
    }

    foreach ($process in $processes) {
        $path = $null
        try {
            $path = [string]$process.ExecutablePath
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
        } catch {
            continue
        }
    }

    return $false
}

function Invoke-OfficeInstall {
    $officeDir = Join-Path $script:ProjectRoot 'integrations\Office'

    if (-not (Test-Path -LiteralPath $officeDir -PathType Container)) {
        return New-VInstallResult -Name 'Microsoft Office 2021' -Ok $false -Error "Каталог не найден: $officeDir"
    }

    $setup = Get-OfficeSetupFile
    if ($null -eq $setup) {
        return New-VInstallResult -Name 'Microsoft Office 2021' -Ok $false -Error "Setup.exe не найден в $officeDir"
    }

    Write-Host ("Office Setup: {0}" -f $setup.FullName)
    return Start-VInstallProcessBackground `
        -FilePath $setup.FullName `
        -Arguments '' `
        -WorkingDirectory $setup.DirectoryName `
        -DisplayName 'Microsoft Office 2021'
}
