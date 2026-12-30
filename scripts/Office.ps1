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
