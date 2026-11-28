<#
    Defender.ps1
    Открывает раздел "Защита от вирусов и угроз" Защитника Windows.
    Настройки безопасности не изменяются.
#>

function Invoke-DefenderSettings {
    $resultName = 'Защитник Windows'

    try {
        Start-Process -FilePath 'windowsdefender://threat' -ErrorAction Stop
        Write-VInstallLog -Message 'Открыт раздел Защитника Windows: windowsdefender://threat'
        return New-VInstallResult -Name $resultName -Ok $true
    } catch {
        return New-VInstallResult -Name $resultName -Ok $false -Error $_.Exception.Message
    }
}
