<#
    Activation.ps1
    Запуск локальной версии Microsoft Activation Scripts из integrations/MAS/.
    При необходимости распаковывает локальный архив (пароль 1) через 7z.exe.
    Поддерживает восстановление из локального архива и загрузку свежей копии из интернета.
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

    $found = Get-ChildItem -LiteralPath $MasDir -Filter 'MAS_AIO.cmd' -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $found) { return $found.FullName }
    return $null
}

function Save-VInstallDownload {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Url,
        [Parameter(Mandatory = $true)]
        [string]$Destination
    )

    $destDir = Split-Path -Parent $Destination
    if ($destDir -and -not (Test-Path -LiteralPath $destDir -PathType Container)) {
        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
    }

    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13 } catch {
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    }

    Write-Host ("Загрузка: {0}" -f $Url)
    Write-VInstallLog -Message ("Загрузка: {0} -> {1}" -f $Url, $Destination)

    try {
        if (Get-Command Invoke-WebRequest -ErrorAction SilentlyContinue) {
            Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing -ErrorAction Stop
        } else {
            $client = New-Object System.Net.WebClient
            try { $client.DownloadFile($Url, $Destination) } finally { $client.Dispose() }
        }
    } catch {
        throw "Не удалось загрузить ${Url}: $($_.Exception.Message)"
    }

    if (-not (Test-Path -LiteralPath $Destination -PathType Leaf)) {
        throw "Файл не был загружен: $Destination"
    }
}

function Update-MasFromInternet {
    $masDir = Join-Path $script:ProjectRoot 'integrations\MAS'
    if (-not (Test-Path -LiteralPath $masDir -PathType Container)) {
        New-Item -ItemType Directory -Path $masDir -Force | Out-Null
    }

    $url = 'https://github.com/massgravel/Microsoft-Activation-Scripts/archive/refs/heads/master.zip'
    $tempZip = Join-Path $script:TempDir 'MAS_master.zip'
    $extractDir = Join-Path $script:TempDir 'MAS_extract'

    try {
        if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $tempZip) { Remove-Item -LiteralPath $tempZip -Force -ErrorAction SilentlyContinue }

        Save-VInstallDownload -Url $url -Destination $tempZip

        New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
        try {
            Expand-Archive -LiteralPath $tempZip -DestinationPath $extractDir -Force -ErrorAction Stop
        } catch {
            $sevenZip = Join-Path $masDir '7z.exe'
            if (Test-Path -LiteralPath $sevenZip -PathType Leaf) {
                $extractResult = Invoke-VInstallProcess -FilePath $sevenZip -Arguments ("x `"{0}`" -o`"{1}`" -y" -f $tempZip, $extractDir) -WorkingDirectory $masDir -DisplayName 'Распаковка MAS (обновление)'
                if (-not $extractResult.Ok -or $extractResult.ExitCode -ne 0) { throw 'Не удалось распаковать архив MAS' }
            } else {
                throw "Не удалось распаковать архив: $($_.Exception.Message)"
            }
        }

        $srcMas = Get-ChildItem -LiteralPath $extractDir -Directory -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'MAS' } | Select-Object -First 1
        $targetMas = Join-Path $masDir 'MAS'

        if ($null -ne $srcMas) {
            if (Test-Path -LiteralPath $targetMas) { Remove-Item -LiteralPath $targetMas -Recurse -Force -ErrorAction SilentlyContinue }
            Copy-Item -LiteralPath $srcMas.FullName -Destination $targetMas -Recurse -Force -ErrorAction Stop
        } else {
            # Fallback: copy extracted content as MAS content
            $root = Get-ChildItem -LiteralPath $extractDir -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
            $src = if ($null -ne $root) { $root.FullName } else { $extractDir }
            if (Test-Path -LiteralPath $targetMas) { Remove-Item -LiteralPath $targetMas -Recurse -Force -ErrorAction SilentlyContinue }
            New-Item -ItemType Directory -Path $targetMas -Force | Out-Null
            Copy-Item -Path (Join-Path $src '*') -Destination $targetMas -Recurse -Force -ErrorAction Stop
        }

        # Keep a local backup zip for offline restore
        $backupZip = Join-Path $masDir 'Microsoft-Activation-Scripts.zip'
        Copy-Item -LiteralPath $tempZip -Destination $backupZip -Force -ErrorAction SilentlyContinue

        $masScript = Find-MasAioScript -MasDir $masDir
        if ($null -eq $masScript) {
            return New-VInstallResult -Name 'Обновление MAS' -Ok $false -Error 'Загрузка завершена, но MAS_AIO.cmd не найден'
        }

        Write-VInstallLog -Message "MAS обновлён из интернета: $masScript"
        return New-VInstallResult -Name 'Обновление MAS' -Ok $true
    } catch {
        Write-VInstallLog -Message ("Ошибка обновления MAS: {0}" -f $_.Exception.Message) -Level 'ERROR'
        return New-VInstallResult -Name 'Обновление MAS' -Ok $false -Error $_.Exception.Message
    } finally {
        Remove-Item -LiteralPath $tempZip -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Restore-MasFromLocalArchive {
    $masDir = Join-Path $script:ProjectRoot 'integrations\MAS'
    $zipPath = Join-Path $masDir 'Microsoft-Activation-Scripts.zip'
    $sevenZip = Join-Path $masDir '7z.exe'

    if (-not (Test-Path -LiteralPath $zipPath -PathType Leaf)) {
        return New-VInstallResult -Name 'Восстановление MAS' -Ok $false -Error "Архив не найден: $zipPath"
    }
    if (-not (Test-Path -LiteralPath $sevenZip -PathType Leaf)) {
        return New-VInstallResult -Name 'Восстановление MAS' -Ok $false -Error "7z.exe не найден: $sevenZip"
    }

    $targetMas = Join-Path $masDir 'MAS'
    if (Test-Path -LiteralPath $targetMas) {
        Remove-Item -LiteralPath $targetMas -Recurse -Force -ErrorAction SilentlyContinue
    }

    Write-Host 'Распаковка локального архива MAS...'
    $extractResult = Invoke-VInstallProcess `
        -FilePath $sevenZip `
        -Arguments ("x `"{0}`" -o`"{1}`" -p1 -y" -f $zipPath, $masDir) `
        -WorkingDirectory $masDir `
        -DisplayName 'Распаковка MAS'

    if (-not $extractResult.Ok -or $extractResult.ExitCode -ne 0) {
        return New-VInstallResult -Name 'Восстановление MAS' -Ok $false -Error 'Не удалось распаковать архив MAS'
    }

    $masScript = Find-MasAioScript -MasDir $masDir
    if ($null -eq $masScript) {
        return New-VInstallResult -Name 'Восстановление MAS' -Ok $false -Error 'После распаковки MAS_AIO.cmd не найден'
    }

    Write-VInstallLog -Message "MAS восстановлен из локального архива: $masScript"
    return New-VInstallResult -Name 'Восстановление MAS' -Ok $true
}

function Invoke-Activation {
    param(
        [ValidateSet('Menu', 'Run')]
        [string]$Mode = 'Menu'
    )

    $masDir = Join-Path $script:ProjectRoot 'integrations\MAS'
    if (-not (Test-Path -LiteralPath $masDir -PathType Container)) {
        New-Item -ItemType Directory -Path $masDir -Force | Out-Null
    }

    $masScript = Find-MasAioScript -MasDir $masDir
    $zipPath = Join-Path $masDir 'Microsoft-Activation-Scripts.zip'

    if ($Mode -eq 'Menu') {
        Write-Host ''
        Write-Host 'Microsoft Activation Scripts (MAS)' -ForegroundColor Cyan
        Write-Host ("  Скрипт: {0}" -f $(if ($masScript) { $masScript } else { 'не найден' }))
        Write-Host ("  Локальный архив: {0}" -f $(if (Test-Path -LiteralPath $zipPath -PathType Leaf) { 'есть' } else { 'нет' }))
        Write-Host ''
        Write-Host '  1. Запустить MAS'
        Write-Host '  2. Восстановить из локального архива'
        Write-Host '  3. Скачать свежую версию из интернета'
        Write-Host '  0. Назад'
        Write-Host ''

        $choice = Read-VInstallChoice -Prompt 'Выбери действие' -MaxIndex 3
        if ($null -eq $choice) { return New-VInstallResult -Name 'Microsoft Activation Scripts' -Ok $true -Skipped $true }
        switch ($choice.Trim()) {
            '2' {
                $r = Restore-MasFromLocalArchive
                Show-VInstallResult -Result $r
                return $r
            }
            '3' {
                $r = Update-MasFromInternet
                Show-VInstallResult -Result $r
                return $r
            }
            '0' { return New-VInstallResult -Name 'Microsoft Activation Scripts' -Ok $true -Skipped $true }
            default { } # 1 or anything else - run
        }
    }

    if ($null -eq $masScript) {
        # Auto-restore from local archive only (no network in auto/run)
        if (Test-Path -LiteralPath $zipPath -PathType Leaf) {
            Write-Host 'MAS_AIO.cmd не найден, пробую распаковать локальный архив...' -ForegroundColor Yellow
            $r = Restore-MasFromLocalArchive
            Show-VInstallResult -Result $r
            if ($r.Ok) { $masScript = Find-MasAioScript -MasDir $masDir }
        }
    }

    if ($null -eq $masScript) {
        return New-VInstallResult -Name 'Microsoft Activation Scripts' -Ok $false -Error "MAS_AIO.cmd не найден. Используй пункт восстановления/загрузки в меню MAS."
    }

    Write-Host ("MAS: {0}" -f $masScript)
    $arguments = '/c "{0}" /Z-WindowsESUOffice' -f $masScript

    return Start-VInstallProcessBackground `
        -FilePath $env:ComSpec `
        -Arguments $arguments `
        -WorkingDirectory (Split-Path -Parent $masScript) `
        -DisplayName 'Microsoft Activation Scripts'
}
