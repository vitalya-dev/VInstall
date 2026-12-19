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
    $downloadStartedAt = Get-Date

    try {
        if (Get-Command Invoke-WebRequest -ErrorAction SilentlyContinue) {
            Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing -ErrorAction Stop
        } else {
            $client = New-Object System.Net.WebClient
            try { $client.DownloadFile($Url, $Destination) } finally { $client.Dispose() }
        }
    } catch {
        Write-VInstallErrorLog -Context ("Не удалось загрузить {0}" -f $Url) -ErrorRecord $_ -Additional ("назначение: {0}" -f $Destination)
        throw "Не удалось загрузить ${Url}: $($_.Exception.Message)"
    }

    if (-not (Test-Path -LiteralPath $Destination -PathType Leaf)) {
        Write-VInstallLog -Message ("Загрузка не создала файл: {0}" -f $Destination) -Level 'ERROR'
        throw "Файл не был загружен: $Destination"
    }

    try {
        $downloaded = Get-Item -LiteralPath $Destination -ErrorAction Stop
        $elapsed = (Get-Date) - $downloadStartedAt
        Write-VInstallLog -Message ("Загрузка завершена: {0}; размер: {1} байт; длительность: {2}" -f $Destination, $downloaded.Length, $elapsed.ToString('hh\:mm\:ss'))
    } catch {
        Write-VInstallLog -Message ("Не удалось получить сведения о загруженном файле {0}: {1}" -f $Destination, $_.Exception.Message) -Level 'WARN'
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
        Write-VInstallLog -Message ("MAS: обновление из интернета; URL: {0}; временный архив: {1}; каталог распаковки: {2}" -f $url, $tempZip, $extractDir)
        if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $tempZip) { Remove-Item -LiteralPath $tempZip -Force -ErrorAction SilentlyContinue }

        Save-VInstallDownload -Url $url -Destination $tempZip

        New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
        try {
            Expand-Archive -LiteralPath $tempZip -DestinationPath $extractDir -Force -ErrorAction Stop
            Write-VInstallLog -Message ("MAS: архив распакован через Expand-Archive: {0}" -f $extractDir)
        } catch {
            Write-VInstallLog -Message ("MAS: Expand-Archive не сработал ({0}), пробую 7z.exe" -f $_.Exception.Message) -Level 'WARN'
            $sevenZip = Join-Path $masDir '7z.exe'
            if (Test-Path -LiteralPath $sevenZip -PathType Leaf) {
                $extractResult = Invoke-VInstallProcess -FilePath $sevenZip -Arguments ("x `"{0}`" -o`"{1}`" -y" -f $tempZip, $extractDir) -WorkingDirectory $masDir -DisplayName 'Распаковка MAS (обновление)'
                if (-not $extractResult.Ok -or $extractResult.ExitCode -ne 0) {
                    Write-VInstallLog -Message ("MAS: 7z.exe не смог распаковать архив; Ok={0}; ExitCode={1}; Error={2}; архив: {3}; каталог: {4}" -f $extractResult.Ok, $extractResult.ExitCode, $extractResult.Error, $tempZip, $extractDir) -Level 'ERROR'
                    throw 'Не удалось распаковать архив MAS'
                }
                Write-VInstallLog -Message ("MAS: архив распакован через 7z.exe: {0}" -f $extractDir)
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
        Write-VInstallLog -Message ("MAS: локальный архив сохранён: {0}" -f $backupZip)

        $masScript = Find-MasAioScript -MasDir $masDir
        if ($null -eq $masScript) {
            Write-VInstallLog -Message ("MAS: после обновления MAS_AIO.cmd не найден в {0}" -f $masDir) -Level 'ERROR'
            return New-VInstallResult -Name 'Обновление MAS' -Ok $false -Error 'Загрузка завершена, но MAS_AIO.cmd не найден'
        }

        Write-VInstallLog -Message "MAS обновлён из интернета: $masScript"
        return New-VInstallResult -Name 'Обновление MAS' -Ok $true
    } catch {
        Write-VInstallErrorLog -Context 'Ошибка обновления MAS' -ErrorRecord $_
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

    Write-VInstallLog -Message ("MAS: восстановление из локального архива: {0}; 7z: {1}" -f $zipPath, $sevenZip)

    if (-not (Test-Path -LiteralPath $zipPath -PathType Leaf)) {
        Write-VInstallLog -Message ("MAS: локальный архив не найден: {0}" -f $zipPath) -Level 'ERROR'
        return New-VInstallResult -Name 'Восстановление MAS' -Ok $false -Error "Архив не найден: $zipPath"
    }
    if (-not (Test-Path -LiteralPath $sevenZip -PathType Leaf)) {
        Write-VInstallLog -Message ("MAS: 7z.exe не найден: {0}" -f $sevenZip) -Level 'ERROR'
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
        Write-VInstallLog -Message ("MAS: распаковка локального архива не удалась; Ok={0}; ExitCode={1}; Error={2}" -f $extractResult.Ok, $extractResult.ExitCode, $extractResult.Error) -Level 'ERROR'
        return New-VInstallResult -Name 'Восстановление MAS' -Ok $false -Error 'Не удалось распаковать архив MAS'
    }

    $masScript = Find-MasAioScript -MasDir $masDir
    if ($null -eq $masScript) {
        Write-VInstallLog -Message ("MAS: после распаковки MAS_AIO.cmd не найден в {0}" -f $masDir) -Level 'ERROR'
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

        Write-VInstallLog -Message ("MAS: открыто меню; режим: {0}; скрипт: {1}; локальный архив: {2}" -f $Mode, $(if ($masScript) { $masScript } else { 'не найден' }), $(if (Test-Path -LiteralPath $zipPath -PathType Leaf) { $zipPath } else { 'нет' }))

        $choice = Read-VInstallChoice -Prompt 'Выбери действие' -MaxIndex 3
        if ($null -eq $choice) {
            Write-VInstallLog -Message 'MAS: ввод недоступен, отмена.'
            return New-VInstallResult -Name 'Microsoft Activation Scripts' -Ok $true -Skipped $true
        }
        Write-VInstallLog -Message ("MAS: выбор в меню: «{0}»" -f $choice.Trim())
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
        Write-VInstallLog -Message ("MAS: MAS_AIO.cmd не найден; локальный архив: {0}" -f $(if (Test-Path -LiteralPath $zipPath -PathType Leaf) { $zipPath } else { 'отсутствует' })) -Level 'WARN'
        if (Test-Path -LiteralPath $zipPath -PathType Leaf) {
            Write-Host 'MAS_AIO.cmd не найден, пробую распаковать локальный архив...' -ForegroundColor Yellow
            $r = Restore-MasFromLocalArchive
            Show-VInstallResult -Result $r
            if ($r.Ok) { $masScript = Find-MasAioScript -MasDir $masDir }
        }
    }

    if ($null -eq $masScript) {
        Write-VInstallLog -Message ("MAS: запуск невозможен — MAS_AIO.cmd не найден в {0}" -f $masDir) -Level 'ERROR'
        return New-VInstallResult -Name 'Microsoft Activation Scripts' -Ok $false -Error "MAS_AIO.cmd не найден. Используй пункт восстановления/загрузки в меню MAS."
    }

    Write-Host ("MAS: {0}" -f $masScript)
    Write-VInstallLog -Message ("MAS: запуск скрипта: {0}; режим: {1}" -f $masScript, $Mode)
    $arguments = '/c "{0}" /Z-WindowsESUOffice' -f $masScript

    return Start-VInstallProcessBackground `
        -FilePath $env:ComSpec `
        -Arguments $arguments `
        -WorkingDirectory (Split-Path -Parent $masScript) `
        -DisplayName 'Microsoft Activation Scripts'
}
