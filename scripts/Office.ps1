<#
    Office.ps1
    Запуск установщика Microsoft Office из integrations/Office/.
    Запускается в фоне без ожидания и без наблюдения за процессом.
#>

function Invoke-OfficeInstall {
    $officeDir = Join-Path $script:ProjectRoot 'integrations\Office'

    if (-not (Test-Path -LiteralPath $officeDir -PathType Container)) {
        return New-VInstallResult -Name 'Microsoft Office 2021' -Ok $false -Error "Каталог не найден: $officeDir"
    }

    $setups = @(Get-ChildItem -LiteralPath $officeDir -Filter 'Setup.exe' -File -Recurse -ErrorAction SilentlyContinue |
        Sort-Object { $_.FullName.Length })

    if ($setups.Count -eq 0) {
        return New-VInstallResult -Name 'Microsoft Office 2021' -Ok $false -Error "Setup.exe не найден в $officeDir"
    }

    $setup = $setups[0]
    Write-Host ("Office Setup: {0}" -f $setup.FullName)
    return Start-VInstallProcessBackground `
        -FilePath $setup.FullName `
        -Arguments '' `
        -WorkingDirectory $setup.DirectoryName `
        -DisplayName 'Microsoft Office 2021'
}
