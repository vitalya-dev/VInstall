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
        if (Test-Path -LiteralPath $backupZip) { Remove-Item -LiteralPath $backupZip -Force -ErrorAction SilentlyContinue }
        Compress-Archive -Path ($items | ForEach-Object { $_.FullName }) -DestinationPath $backupZip -Force -ErrorAction Stop
        Write-VInstallLog -Message "Win11Debloat: локальный бэкап создан: $backupZip"
    } catch {
        Write-VInstallLog -Message ("Win11Debloat: не удалось создать локальный бэкап: {0}" -f $_.Exception.Message) -Level 'WARN'
    }
}

function Restore-DebloatFromLocalArchive {
    $debloatDir = Join-Path $script:ProjectRoot 'integrations\Win11Debloat'
    $backupZip = Join-Path $debloatDir 'Win11Debloat_backup.zip'

    if (-not (Test-Path -LiteralPath $backupZip -PathType Leaf)) {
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
        if (-not $scriptPath) { return New-VInstallResult -Name 'Восстановление Win11Debloat' -Ok $false -Error 'После распаковки Win11Debloat.ps1 не найден' }
        Write-VInstallLog -Message "Win11Debloat восстановлен из локального бэкапа: $scriptPath"
        return New-VInstallResult -Name 'Восстановление Win11Debloat' -Ok $true
    } catch {
        Write-VInstallLog -Message ("Ошибка восстановления Win11Debloat: {0}" -f $_.Exception.Message) -Level 'ERROR'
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
        if (-not $scriptPath) { return New-VInstallResult -Name 'Обновление Win11Debloat' -Ok $false -Error 'Загрузка завершена, но Win11Debloat.ps1 не найден' }
        Write-VInstallLog -Message "Win11Debloat обновлён из интернета: $scriptPath"
        return New-VInstallResult -Name 'Обновление Win11Debloat' -Ok $true
    } catch {
        Write-VInstallLog -Message ("Ошибка обновления Win11Debloat: {0}" -f $_.Exception.Message) -Level 'ERROR'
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

        $choice = Read-VInstallChoice -Prompt 'Выбери действие' -MaxIndex 3
        if ($null -eq $choice) { return New-VInstallResult -Name 'Win11Debloat' -Ok $true -Skipped $true }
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
        if (Test-Path -LiteralPath $backupZip -PathType Leaf) {
            Write-Host 'Win11Debloat.ps1 не найден, пробую восстановить из локального бэкапа...' -ForegroundColor Yellow
            $r = Restore-DebloatFromLocalArchive
            Show-VInstallResult -Result $r
            if ($r.Ok) { $scriptPath = Get-DebloatScriptPath -DebloatDir $debloatDir }
        }
    }

    if (-not $scriptPath) {
        return New-VInstallResult -Name 'Win11Debloat' -Ok $false -Error "Win11Debloat.ps1 не найден. Используй пункт восстановления/загрузки в меню."
    }

    Write-Host ("Win11Debloat: {0}" -f $scriptPath)
    $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -CLI -Silent -RunDefaults' -f $scriptPath

    return Start-VInstallProcessBackground `
        -FilePath 'powershell.exe' `
        -Arguments $arguments `
        -WorkingDirectory (Split-Path -Parent $scriptPath) `
        -DisplayName 'Win11Debloat'
}
