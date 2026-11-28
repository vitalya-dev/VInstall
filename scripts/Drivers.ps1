<#
    Drivers.ps1
    Запуск Snappy Driver Installer из integrations/SDI/.
    Запускается в фоне без ожидания и без наблюдения за процессом.
#>

function Invoke-DriverInstall {
    $sdiDir = Join-Path $script:ProjectRoot 'integrations\SDI'

    if (-not (Test-Path -LiteralPath $sdiDir -PathType Container)) {
        return New-VInstallResult -Name 'Snappy Driver Installer' -Ok $false -Error "Каталог не найден: $sdiDir"
    }

    $sdiExe = $null
    foreach ($pattern in @('SDI_x64_*.exe', 'SDI_*.exe')) {
        $candidate = Get-ChildItem -LiteralPath $sdiDir -Filter $pattern -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $candidate) {
            $sdiExe = $candidate
            break
        }
    }

    if ($null -eq $sdiExe) {
        return New-VInstallResult -Name 'Snappy Driver Installer' -Ok $false -Error "SDI EXE не найден в $sdiDir"
    }

    Write-Host ("SDI: {0}" -f $sdiExe.FullName)
    return Start-VInstallProcessBackground `
        -FilePath $sdiExe.FullName `
        -Arguments '-autoinstall' `
        -WorkingDirectory $sdiDir `
        -DisplayName 'Snappy Driver Installer'
}
