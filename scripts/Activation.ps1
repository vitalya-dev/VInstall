<#
    Activation.ps1
    Запуск локальной версии Microsoft Activation Scripts из integrations/MAS/.
    При необходимости распаковывает локальный архив (пароль 1) через 7z.exe.
#>

function Find-MasAioScript {
    param(
        [Parameter(Mandatory = $true)]
        [string]$MasDir
    )

    $relativePaths = @(
        'MAS\All-In-One-Version-KL\MAS_AIO.cmd',
        'All-In-One-Version-KL\MAS_AIO.cmd'
    )

    foreach ($relativePath in $relativePaths) {
        $candidate = Join-Path $MasDir $relativePath
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return $candidate
        }
    }

    return $null
}

function Invoke-Activation {
    $masDir = Join-Path $script:ProjectRoot 'integrations\MAS'

    if (-not (Test-Path -LiteralPath $masDir -PathType Container)) {
        return New-MinstResult -Name 'Microsoft Activation Scripts' -Ok $false -Error "Каталог не найден: $masDir"
    }

    $masScript = Find-MasAioScript -MasDir $masDir

    if ($null -eq $masScript) {
        $zipPath = Join-Path $masDir 'Microsoft-Activation-Scripts.zip'
        $sevenZip = Join-Path $masDir '7z.exe'

        if (-not (Test-Path -LiteralPath $zipPath -PathType Leaf)) {
            return New-MinstResult -Name 'Microsoft Activation Scripts' -Ok $false -Error "MAS_AIO.cmd не найден, архив не найден: $zipPath"
        }
        if (-not (Test-Path -LiteralPath $sevenZip -PathType Leaf)) {
            return New-MinstResult -Name 'Microsoft Activation Scripts' -Ok $false -Error "MAS_AIO.cmd не найден, 7z.exe не найден: $sevenZip"
        }

        Write-Host 'Распаковка Microsoft Activation Scripts...'
        $extractResult = Invoke-MinstProcess `
            -FilePath $sevenZip `
            -Arguments ("x `"{0}`" -o`"{1}`" -p1 -y" -f $zipPath, $masDir) `
            -WorkingDirectory $masDir `
            -DisplayName 'Распаковка MAS'

        if (-not $extractResult.Ok -or $extractResult.ExitCode -ne 0) {
            return New-MinstResult -Name 'Microsoft Activation Scripts' -Ok $false -Error "Не удалось распаковать архив MAS"
        }

        $masScript = Find-MasAioScript -MasDir $masDir
        if ($null -eq $masScript) {
            return New-MinstResult -Name 'Microsoft Activation Scripts' -Ok $false -Error 'После распаковки MAS_AIO.cmd не найден'
        }
    }

    Write-Host ("MAS: {0}" -f $masScript)

    $arguments = '/c "{0}" /Z-WindowsESUOffice' -f $masScript

    return Invoke-MinstProcess `
        -FilePath $env:ComSpec `
        -Arguments $arguments `
        -WorkingDirectory (Split-Path -Parent $masScript) `
        -DisplayName 'Microsoft Activation Scripts'
}
