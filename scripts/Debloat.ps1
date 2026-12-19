<#
    Debloat.ps1
    Запуск локальной копии Win11Debloat из integrations/Win11Debloat/.
    Поддерживает восстановление/обновление из интернета.
#>

if (-not (Get-Command Save-VInstallDownload -ErrorAction SilentlyContinue)) {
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
}

function Get-DebloatScriptPath {
    param([Parameter(Mandatory = $true)][string]$DebloatDir)
    $script = Get-ChildItem -LiteralPath $DebloatDir -Filter 'Win11Debloat.ps1' -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $script) { return $script.FullName }
    return $null
}

function Backup-DebloatLocal {
    param([Parameter(Mandatory = $true)][string]$DebloatDir)
    $backupZip = Join-Path $DebloatDir 'Win11Debloat_backup.zip'
    $items = Get-ChildItem -LiteralPath $DebloatDir -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'Win11Debloat_backup.zip' }
    if ($items.Count -eq 0) { return }
    try {
        Write-VInstallLog -Message ("Win11Debloat: создание локального бэкапа: {0}" -f $backupZip)
        if (Test-Path -LiteralPath $backupZip) { Remove-Item -LiteralPath $backupZip -Force -ErrorAction SilentlyContinue }
        Compress-Archive -Path ($items | ForEach-Object { $_.FullName }) -DestinationPath $backupZip -Force -ErrorAction Stop
        Write-VInstallLog -Message ("Win11Debloat: локальный бэкап создан: {0}" -f $backupZip)
    } catch {
        Write-VInstallErrorLog -Context ("Win11Debloat: не удалось создать локальный бэкап {0}" -f $backupZip) -ErrorRecord $_
    }
}

function Restore-DebloatFromLocalArchive {
    $debloatDir = Join-Path $script:ProjectRoot 'integrations\Win11Debloat'
    $backupZip = Join-Path $debloatDir 'Win11Debloat_backup.zip'

    Write-VInstallLog -Message ("Win11Debloat: восстановление из локального бэкапа: {0}" -f $backupZip)

    if (-not (Test-Path -LiteralPath $backupZip -PathType Leaf)) {
        Write-VInstallLog -Message ("Win11Debloat: локальный бэкап не найден: {0}" -f $backupZip) -Level 'ERROR'
        return New-VInstallResult -Name 'Восстановление Win11Debloat' -Ok $false -Error "Локальный бэкап не найден: $backupZip"
    }

    $extractDir = Join-Path $script:TempDir 'Win11Debloat_restore'
    try {
        if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
        Expand-Archive -LiteralPath $backupZip -DestinationPath $extractDir -Force -ErrorAction Stop

        # Clear dir except backup
        Get-ChildItem -LiteralPath $debloatDir -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'Win11Debloat_backup.zip' } | ForEach-Object {
            Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
        }
        Copy-Item -Path (Join-Path $extractDir '*') -Destination $debloatDir -Recurse -Force -ErrorAction Stop

        $scriptPath = Get-DebloatScriptPath -DebloatDir $debloatDir
        if (-not $scriptPath) {
            Write-VInstallLog -Message ("Win11Debloat: после распаковки Win11Debloat.ps1 не найден в {0}" -f $debloatDir) -Level 'ERROR'
            return New-VInstallResult -Name 'Восстановление Win11Debloat' -Ok $false -Error 'После распаковки Win11Debloat.ps1 не найден'
        }
        Write-VInstallLog -Message "Win11Debloat восстановлен из локального бэкапа: $scriptPath"
        return New-VInstallResult -Name 'Восстановление Win11Debloat' -Ok $true
    } catch {
        Write-VInstallErrorLog -Context 'Ошибка восстановления Win11Debloat' -ErrorRecord $_
        return New-VInstallResult -Name 'Восстановление Win11Debloat' -Ok $false -Error $_.Exception.Message
    } finally {
        if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Update-DebloatFromInternet {
    $debloatDir = Join-Path $script:ProjectRoot 'integrations\Win11Debloat'
    if (-not (Test-Path -LiteralPath $debloatDir -PathType Container)) {
        New-Item -ItemType Directory -Path $debloatDir -Force | Out-Null
    }

    $url = 'https://github.com/Raphire/Win11Debloat/archive/refs/heads/master.zip'
    $tempZip = Join-Path $script:TempDir 'Win11Debloat_master.zip'
    $extractDir = Join-Path $script:TempDir 'Win11Debloat_extract'

    try {
        Write-VInstallLog -Message ("Win11Debloat: обновление из интернета; URL: {0}; временный архив: {1}; каталог распаковки: {2}" -f $url, $tempZip, $extractDir)
        if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $tempZip) { Remove-Item -LiteralPath $tempZip -Force -ErrorAction SilentlyContinue }

        Save-VInstallDownload -Url $url -Destination $tempZip
        New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
        Expand-Archive -LiteralPath $tempZip -DestinationPath $extractDir -Force -ErrorAction Stop

        $root = Get-ChildItem -LiteralPath $extractDir -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
        $src = if ($null -ne $root) { $root.FullName } else { $extractDir }

        # Backup current state before overwrite
        $existingScript = Get-DebloatScriptPath -DebloatDir $debloatDir
        if ($existingScript) { Backup-DebloatLocal -DebloatDir $debloatDir }

        Get-ChildItem -LiteralPath $debloatDir -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'Win11Debloat_backup.zip' } | ForEach-Object {
            Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
        }
        Copy-Item -Path (Join-Path $src '*') -Destination $debloatDir -Recurse -Force -ErrorAction Stop

        # Refresh backup with fresh version
        Backup-DebloatLocal -DebloatDir $debloatDir

        $scriptPath = Get-DebloatScriptPath -DebloatDir $debloatDir
        if (-not $scriptPath) {
            Write-VInstallLog -Message ("Win11Debloat: после обновления Win11Debloat.ps1 не найден в {0}" -f $debloatDir) -Level 'ERROR'
            return New-VInstallResult -Name 'Обновление Win11Debloat' -Ok $false -Error 'Загрузка завершена, но Win11Debloat.ps1 не найден'
        }
        Write-VInstallLog -Message "Win11Debloat обновлён из интернета: $scriptPath"
        return New-VInstallResult -Name 'Обновление Win11Debloat' -Ok $true
    } catch {
        Write-VInstallErrorLog -Context 'Ошибка обновления Win11Debloat' -ErrorRecord $_
        return New-VInstallResult -Name 'Обновление Win11Debloat' -Ok $false -Error $_.Exception.Message
    } finally {
        Remove-Item -LiteralPath $tempZip -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Invoke-Debloat {
    param(
        [ValidateSet('Menu', 'Run')]
        [string]$Mode = 'Menu'
    )

    $debloatDir = Join-Path $script:ProjectRoot 'integrations\Win11Debloat'
    if (-not (Test-Path -LiteralPath $debloatDir -PathType Container)) {
        New-Item -ItemType Directory -Path $debloatDir -Force | Out-Null
    }

    $scriptPath = Get-DebloatScriptPath -DebloatDir $debloatDir
    $backupZip = Join-Path $debloatDir 'Win11Debloat_backup.zip'

    if ($Mode -eq 'Menu') {
        Write-Host ''
        Write-Host 'Win11Debloat' -ForegroundColor Cyan
        Write-Host ("  Скрипт: {0}" -f $(if ($scriptPath) { $scriptPath } else { 'не найден' }))
        Write-Host ("  Локальный бэкап: {0}" -f $(if (Test-Path -LiteralPath $backupZip -PathType Leaf) { 'есть' } else { 'нет' }))
        Write-Host ''
        Write-Host '  1. Запустить Win11Debloat'
        Write-Host '  2. Восстановить из локального бэкапа'
        Write-Host '  3. Скачать свежую версию из интернета'
        Write-Host '  0. Назад'
        Write-Host ''

        Write-VInstallLog -Message ("Win11Debloat: открыто меню; режим: {0}; скрипт: {1}; локальный бэкап: {2}" -f $Mode, $(if ($scriptPath) { $scriptPath } else { 'не найден' }), $(if (Test-Path -LiteralPath $backupZip -PathType Leaf) { $backupZip } else { 'нет' }))

        $choice = Read-VInstallChoice -Prompt 'Выбери действие' -MaxIndex 3
        if ($null -eq $choice) {
            Write-VInstallLog -Message 'Win11Debloat: ввод недоступен, отмена.'
            return New-VInstallResult -Name 'Win11Debloat' -Ok $true -Skipped $true
        }
        Write-VInstallLog -Message ("Win11Debloat: выбор в меню: «{0}»" -f $choice.Trim())
        switch ($choice.Trim()) {
            '2' {
                $r = Restore-DebloatFromLocalArchive
                Show-VInstallResult -Result $r
                return $r
            }
            '3' {
                $r = Update-DebloatFromInternet
                Show-VInstallResult -Result $r
                return $r
            }
            '0' { return New-VInstallResult -Name 'Win11Debloat' -Ok $true -Skipped $true }
            default { }
        }
    }

    if (-not $scriptPath) {
        $scriptPath = Get-DebloatScriptPath -DebloatDir $debloatDir
    }
    if (-not $scriptPath) {
        Write-VInstallLog -Message ("Win11Debloat: Win11Debloat.ps1 не найден в {0}; локальный бэкап: {1}" -f $debloatDir, $(if (Test-Path -LiteralPath $backupZip -PathType Leaf) { $backupZip } else { 'отсутствует' })) -Level 'WARN'
        if (Test-Path -LiteralPath $backupZip -PathType Leaf) {
            Write-Host 'Win11Debloat.ps1 не найден, пробую восстановить из локального бэкапа...' -ForegroundColor Yellow
            $r = Restore-DebloatFromLocalArchive
            Show-VInstallResult -Result $r
            if ($r.Ok) { $scriptPath = Get-DebloatScriptPath -DebloatDir $debloatDir }
        }
    }

    if (-not $scriptPath) {
        Write-VInstallLog -Message ("Win11Debloat: запуск невозможен — Win11Debloat.ps1 не найден в {0}" -f $debloatDir) -Level 'ERROR'
        return New-VInstallResult -Name 'Win11Debloat' -Ok $false -Error "Win11Debloat.ps1 не найден. Используй пункт восстановления/загрузки в меню."
    }

    Write-Host ("Win11Debloat: {0}" -f $scriptPath)
    Write-VInstallLog -Message ("Win11Debloat: запуск скрипта: {0}; режим: {1}" -f $scriptPath, $Mode)
    $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -CLI -Silent -RunDefaults' -f $scriptPath

    return Start-VInstallProcessBackground `
        -FilePath 'powershell.exe' `
        -Arguments $arguments `
        -WorkingDirectory (Split-Path -Parent $scriptPath) `
        -DisplayName 'Win11Debloat'
}
