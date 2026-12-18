<#
    Shortcuts.ps1
    Показ системных значков и копирование ярлыков Office на рабочий стол.
#>

function Get-VInstallOfficeShortcutNames {
    return @('Word.lnk', 'Excel.lnk', 'PowerPoint.lnk')
}

function Find-VInstallOfficeShortcut {
    <#
        Ищет ярлык Office (Word.lnk и т.п.) в меню «Пуск»: общие и пользовательские программы.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$ShortcutName
    )

    $directories = @(
        [System.Environment]::GetFolderPath('CommonPrograms'),
        [System.Environment]::GetFolderPath('Programs')
    )

    foreach ($directory in $directories) {
        if ([string]::IsNullOrWhiteSpace($directory) -or -not (Test-Path -LiteralPath $directory -PathType Container)) { continue }

        $candidate = Get-ChildItem -LiteralPath $directory -Filter $ShortcutName -File -Recurse -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($null -ne $candidate) {
            return $candidate.FullName
        }
    }

    return $null
}

function Invoke-Shortcuts {
    $resultName = 'Ярлыки и значки'
    $desktop = [System.Environment]::GetFolderPath('Desktop')

    if ([string]::IsNullOrWhiteSpace($desktop) -or -not (Test-Path -LiteralPath $desktop -PathType Container)) {
        return New-VInstallResult -Name $resultName -Ok $false -Error 'Не удалось определить папку рабочего стола'
    }

    $registryPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel'
    try {
        if (-not (Test-Path -LiteralPath $registryPath)) {
            New-Item -Path $registryPath -Force | Out-Null
        }
        Set-ItemProperty -Path $registryPath -Name '{20D04FE0-3AEA-1069-A2D8-08002B30309D}' -Value 0 -Type DWord -ErrorAction Stop
        Set-ItemProperty -Path $registryPath -Name '{5399E694-6CE5-4D6C-8FCE-1D8870FDCBA0}' -Value 0 -Type DWord -ErrorAction Stop
        Write-VInstallLog -Message 'Показаны значки "Этот компьютер" и "Панель управления"'
    } catch {
        return New-VInstallResult -Name $resultName -Ok $false -Error ("Не удалось изменить значки рабочего стола: {0}" -f $_.Exception.Message)
    }

    $shortcutNames = @(Get-VInstallOfficeShortcutNames)
    $copied = 0
    $notFound = New-Object System.Collections.ArrayList

    foreach ($shortcutName in $shortcutNames) {
        $destination = Join-Path $desktop $shortcutName

        # Не перезаписываем существующий ярлык и не создаём дубликаты.
        if (Test-Path -LiteralPath $destination -PathType Leaf) { continue }

        $source = Find-VInstallOfficeShortcut -ShortcutName $shortcutName

        if ($null -eq $source) {
            [void]$notFound.Add($shortcutName)
            continue
        }

        try {
            Copy-Item -LiteralPath $source -Destination $destination -ErrorAction Stop
            $copied++
            Write-VInstallLog -Message ("Ярлык скопирован на рабочий стол: {0}" -f $shortcutName)
        } catch {
            return New-VInstallResult -Name $resultName -Ok $false -Error ("Не удалось скопировать {0}: {1}" -f $shortcutName, $_.Exception.Message)
        }
    }

    if ($notFound.Count -gt 0) {
        Write-VInstallLog -Message ("Ярлыки Office не найдены: {0}" -f ($notFound -join ', ')) -Level 'WARN'
    }

    return New-VInstallResult -Name ("{0} (скопировано ярлыков: {1})" -f $resultName, $copied) -Ok $true
}
