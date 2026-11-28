<#
    Debloat.ps1
    Запуск локальной копии Win11Debloat из integrations/Win11Debloat/.
#>

function Invoke-Debloat {
    $debloatDir = Join-Path $script:ProjectRoot 'integrations\Win11Debloat'

    if (-not (Test-Path -LiteralPath $debloatDir -PathType Container)) {
        return New-MinstResult -Name 'Win11Debloat' -Ok $false -Error "Каталог не найден: $debloatDir. Скопируйте Win11Debloat в integrations/Win11Debloat/."
    }

    $debloatScript = Get-ChildItem -LiteralPath $debloatDir -Filter 'Win11Debloat.ps1' -File -Recurse -ErrorAction SilentlyContinue |
        Select-Object -First 1

    if ($null -eq $debloatScript) {
        return New-MinstResult -Name 'Win11Debloat' -Ok $false -Error "Win11Debloat.ps1 не найден в $debloatDir"
    }

    Write-Host ("Win11Debloat: {0}" -f $debloatScript.FullName)

    $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -CLI -Silent -RunDefaults' -f $debloatScript.FullName

    return Invoke-MinstProcess `
        -FilePath 'powershell.exe' `
        -Arguments $arguments `
        -WorkingDirectory $debloatScript.DirectoryName `
        -DisplayName 'Win11Debloat'
}
