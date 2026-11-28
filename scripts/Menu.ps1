<#
    Menu.ps1
    Главное меню, список EXE из software/ и выбор пользователя.
    Разбор INI выполняет Config.ps1, запуск процессов — Installer.ps1.
#>

function Read-MinstInput {
    <#
        Read-Host, который не падает при закрытом вводе.
        Возвращает $null, если ввод недоступен (например, поток уже закончился).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prompt
    )

    $value = Read-Host $Prompt
    if ($null -eq $value) { return $null }
    return [string]$value
}

function Confirm-MinstAction {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prompt
    )

    $answer = Read-MinstInput ("{0} (y/N)" -f $Prompt)
    if ($null -eq $answer) { return $false }
    return ($answer.Trim() -match '^(y|yes|д|да)$')
}

function Wait-MinstContinue {
    [void](Read-MinstInput 'Нажмите Enter для возврата в меню')
}

function Invoke-MenuAction {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Title,

        [Parameter(Mandatory = $true)]
        [scriptblock]$Action
    )

    if (-not (Confirm-MinstAction ("Выполнить: {0}?" -f $Title))) { return }

    $result = & $Action
    if ($null -ne $result) {
        Show-MinstResult -Result $result
    }
}

function Get-ProgramItems {
    $softwareDir = $script:SoftwareDir
    if ([string]::IsNullOrWhiteSpace($softwareDir)) {
        $softwareDir = Join-Path $script:ProjectRoot 'software'
    }
    if (-not (Test-Path -LiteralPath $softwareDir -PathType Container)) {
        return @()
    }

    $exes = @(Get-ChildItem -LiteralPath $softwareDir -Filter '*.exe' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($exes.Count -eq 0) {
        return @()
    }

    $entries = @()
    if (Test-Path -LiteralPath $script:IniPath -PathType Leaf) {
        try {
            $entries = @(Read-MinstIni -Path $script:IniPath)
        } catch {
            Write-Host ("[ОШИБКА] Не удалось прочитать minst.ini: {0}" -f $_.Exception.Message) -ForegroundColor Red
        }
    } else {
        Write-Host ("[ВНИМАНИЕ] Файл не найден: {0}" -f $script:IniPath) -ForegroundColor Yellow
    }

    $items = New-Object System.Collections.ArrayList
    foreach ($exe in $exes) {
        $match = Get-MinstMatches -Entries $entries -ExePath $exe.FullName -ProjectRoot $script:ProjectRoot
        $marker = switch ($match.Status) {
            'Found'     { '[ключ найден]' }
            'Ambiguous' { '[несколько ключей]' }
            'NoKey'     { '[ключ не задан]' }
            default     { '[ключ не найден]' }
        }

        [void]$items.Add([pscustomobject]@{
            Exe         = $exe
            Match       = $match
            DisplayName = Get-MinstDisplayName -Match $match
            Marker      = $marker
        })
    }

    return @($items)
}

function Select-MinstVariant {
    param(
        [Parameter(Mandatory = $true)]
        $Match
    )

    $variants = New-Object System.Collections.ArrayList
    foreach ($entry in $Match.Entries) {
        if ([string]::IsNullOrWhiteSpace($entry.Key)) { continue }

        $alreadyKnown = $false
        foreach ($known in $variants) {
            if ([string]::Equals($known.Key, $entry.Key, [System.StringComparison]::OrdinalIgnoreCase)) {
                $alreadyKnown = $true
                break
            }
        }
        if (-not $alreadyKnown) {
            [void]$variants.Add($entry)
        }
    }

    Write-Host ''
    Write-Host 'Найдено несколько вариантов аргументов:' -ForegroundColor Yellow
    for ($i = 0; $i -lt $variants.Count; $i++) {
        Write-Host (" {0,2}. {1}" -f ($i + 1), $variants[$i].Name)
        Write-Host ("      Ключ: {0}" -f $variants[$i].Key) -ForegroundColor DarkGray
    }
    Write-Host '  0. Отмена'

    while ($true) {
        $answer = Read-MinstInput 'Выбери вариант'
        if ($null -eq $answer) { return $null }
        if ($answer.Trim() -eq '0') { return $null }

        $index = 0
        if ([int]::TryParse($answer, [ref]$index) -and $index -ge 1 -and $index -le $variants.Count) {
            return $variants[$index - 1]
        }
        Write-Host 'Неверный выбор.' -ForegroundColor Red
    }
}

function Invoke-ProgramInstallation {
    param(
        [Parameter(Mandatory = $true)]
        $Item
    )

    $match = $Item.Match
    $arguments = ''
    $displayName = $Item.DisplayName

    switch ($match.Status) {
        'Found' {
            $entry = $match.Entries | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Key) } | Select-Object -First 1
            $arguments = $entry.Key
            $displayName = $entry.Name
        }
        'Ambiguous' {
            $entry = Select-MinstVariant -Match $match
            if ($null -eq $entry) { return }
            $arguments = $entry.Key
            $displayName = $entry.Name
        }
        'NoKey' {
            Write-Host ''
            Write-Host '[ВНИМАНИЕ] В minst.ini для этого файла не задан ключ тихой установки.' -ForegroundColor Yellow
            if (-not (Confirm-MinstAction 'Запустить установщик без аргументов?')) { return }
        }
        default {
            Write-Host ''
            Write-Host '[ВНИМАНИЕ] Запись в minst.ini не найдена. Тихий ключ неизвестен.' -ForegroundColor Yellow
            if (-not (Confirm-MinstAction 'Запустить установщик без аргументов?')) { return }
        }
    }

    $argumentsText = if ([string]::IsNullOrWhiteSpace($arguments)) { '(нет)' } else { $arguments }

    Write-Host ''
    Write-Host ("Программа: {0}" -f $displayName)
    Write-Host ("Файл:      {0}" -f $Item.Exe.FullName)
    Write-Host ("Аргументы: {0}" -f $argumentsText)

    if (-not (Confirm-MinstAction 'Начать установку?')) { return }

    $result = Invoke-MinstProcess `
        -FilePath $Item.Exe.FullName `
        -Arguments $arguments `
        -WorkingDirectory (Split-Path -Parent $Item.Exe.FullName) `
        -DisplayName $displayName

    Show-MinstResult -Result $result
}

function Invoke-AllProgramInstallations {
    <#
        Последовательная установка всех EXE из software/.
        Программы с несколькими ключами требуют выбора варианта по ходу.
        Программы без ключа пропускаются: молча запускать их без аргументов нельзя.
    #>
    $items = @(Get-ProgramItems)
    if ($items.Count -eq 0) {
        Write-Host 'В папке software/ нет EXE-файлов.' -ForegroundColor Yellow
        return
    }

    $readyCount = @($items | Where-Object { $_.Match.Status -eq 'Found' }).Count
    $ambiguousCount = @($items | Where-Object { $_.Match.Status -eq 'Ambiguous' }).Count
    $noKeyItems = @($items | Where-Object { $_.Match.Status -ne 'Found' -and $_.Match.Status -ne 'Ambiguous' })

    Write-Host ''
    Write-Host ("Всего программ: {0}" -f $items.Count)
    Write-Host ("  с готовым ключом: {0}" -f $readyCount)
    Write-Host ("  с несколькими ключами (выбор по ходу): {0}" -f $ambiguousCount)
    Write-Host ("  без ключа (будут пропущены): {0}" -f $noKeyItems.Count)

    foreach ($item in $noKeyItems) {
        Write-Host ("   - {0} ({1})" -f $item.DisplayName, $item.Exe.Name) -ForegroundColor DarkGray
    }
    if ($noKeyItems.Count -gt 0) {
        Write-Host 'Такие программы можно установить вручную по отдельности.' -ForegroundColor DarkGray
    }

    Write-Host ''
    if (-not (Confirm-MinstAction 'Начать последовательную установку всех программ?')) { return }

    Write-MinstLog -Message 'Старт установки всех программ из software'

    $installed = 0
    $failed = 0
    $skipped = 0
    $rebootNeeded = $false
    $stopped = $false

    foreach ($item in $items) {
        if ($rebootNeeded) { break }

        $arguments = ''
        $displayName = $item.DisplayName
        $install = $true

        if ($item.Match.Status -eq 'Found') {
            $entry = $item.Match.Entries | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Key) } | Select-Object -First 1
            $arguments = $entry.Key
            $displayName = $entry.Name
        } elseif ($item.Match.Status -eq 'Ambiguous') {
            Write-Host ''
            Write-Host ("[ВЫБОР] {0}: в minst.ini несколько разных ключей." -f $item.DisplayName) -ForegroundColor Yellow
            $entry = Select-MinstVariant -Match $item.Match
            if ($null -eq $entry) {
                $install = $false
                $skipped++
                Write-Host ("[ПРОПУЩЕНО] {0}" -f $item.DisplayName) -ForegroundColor Yellow
                Write-MinstLog -Message ("Установка всех: {0} пропущена (вариант не выбран)" -f $item.Exe.Name) -Level 'WARN'
            } else {
                $arguments = $entry.Key
                $displayName = $entry.Name
            }
        } else {
            $install = $false
            $skipped++
            Write-Host ''
            Write-Host ("[ПРОПУЩЕНО] {0}: тихий ключ не найден." -f $item.DisplayName) -ForegroundColor Yellow
            Write-MinstLog -Message ("Установка всех: {0} пропущена (ключ не найден)" -f $item.Exe.Name) -Level 'WARN'
        }

        if (-not $install) { continue }

        $argumentsText = if ([string]::IsNullOrWhiteSpace($arguments)) { '(нет)' } else { $arguments }

        Write-Host ''
        Write-Host ('--- {0} ---' -f $displayName) -ForegroundColor Cyan
        Write-Host ("Файл:      {0}" -f $item.Exe.FullName)
        Write-Host ("Аргументы: {0}" -f $argumentsText)

        $result = Invoke-MinstProcess `
            -FilePath $item.Exe.FullName `
            -Arguments $arguments `
            -WorkingDirectory (Split-Path -Parent $item.Exe.FullName) `
            -DisplayName $displayName

        Show-MinstResult -Result $result

        if ($result.Ok) {
            $installed++
        } else {
            $failed++
            if (-not (Confirm-MinstAction 'Продолжить установку остальных программ?')) {
                $stopped = $true
                break
            }
        }

        if ($result.RebootHint) {
            $rebootNeeded = $true
        }
    }

    Write-Host ''
    Write-Host '==================================================='
    Write-Host '        ИТОГ УСТАНОВКИ ВСЕХ ПРОГРАММ'
    Write-Host '==================================================='
    Write-Host ("Запущено и завершено: {0}" -f $installed)
    Write-Host ("Ошибок запуска:      {0}" -f $failed)
    Write-Host ("Пропущено:           {0}" -f $skipped)

    if ($rebootNeeded) {
        Write-Host '[ВНИМАНИЕ] Требуется перезагрузка. Остальные программы не устанавливались.' -ForegroundColor Yellow
    }
    if ($stopped) {
        Write-Host '[ВНИМАНИЕ] Установка остановлена пользователем.' -ForegroundColor Yellow
    }

    Write-MinstLog -Message ("Установка всех программ: завершено {0}, ошибок {1}, пропущено {2}" -f $installed, $failed, $skipped)
}

function Show-ProgramMenu {
    while ($true) {
        Clear-Host
        Write-Host '==================================================='
        Write-Host '              УСТАНОВКА ПРОГРАММ'
        Write-Host '==================================================='
        Write-Host ''

        $items = @(Get-ProgramItems)
        if ($items.Count -eq 0) {
            Write-Host 'В папке software/ нет EXE-файлов.' -ForegroundColor Yellow
            return
        }

        for ($i = 0; $i -lt $items.Count; $i++) {
            Write-Host (" {0,2}. {1}  {2}" -f ($i + 1), $items[$i].DisplayName, $items[$i].Marker)
            Write-Host ("      файл: {0}" -f $items[$i].Exe.Name) -ForegroundColor DarkGray
        }

        Write-Host ''
        Write-Host '  A. Установить все программы'
        Write-Host '  0. Назад'
        Write-Host ''
        $answer = Read-MinstInput 'Выбери программу'
        if ($null -eq $answer) { return }

        $answerText = $answer.Trim()

        if ($answerText -eq '0') { return }

        if ($answerText -match '^(a|а|all|все)$') {
            Invoke-AllProgramInstallations
            Wait-MinstContinue
            continue
        }

        $index = 0
        if (-not [int]::TryParse($answerText, [ref]$index) -or $index -lt 1 -or $index -gt $items.Count) {
            Write-Host 'Неверный выбор.' -ForegroundColor Red
            Start-Sleep -Milliseconds 700
            continue
        }

        Invoke-ProgramInstallation -Item $items[$index - 1]
        Wait-MinstContinue
    }
}

function Show-MainMenu {
    while ($true) {
        Clear-Host
        Write-Host '==================================================='
        Write-Host '                  MINSTALL-TUI'
        Write-Host '==================================================='
        Write-Host ''
        Write-Host '  1 - Установить программу из software'
        Write-Host '  2 - Установить драйверы (Snappy Driver Installer)'
        Write-Host '  3 - Установить Microsoft Office 2021'
        Write-Host '  4 - Активировать Windows/Office (MAS)'
        Write-Host '  5 - Очистить Windows 11 (Win11Debloat)'
        Write-Host '  6 - Добавить значки на рабочий стол'
        Write-Host '  7 - Подключиться к Wi-Fi'
        Write-Host '  8 - Открыть Защитник Windows'
        Write-Host '  9 - Автоматический режим'
        Write-Host ''
        Write-Host '  0 - Выход'
        Write-Host ''
        Write-Host '==================================================='

        $choice = Read-MinstInput 'Выбери пункт'
        if ($null -eq $choice) { return }

        switch ($choice.Trim()) {
            '1' {
                Show-ProgramMenu
            }
            '2' {
                Invoke-MenuAction -Title 'установку драйверов SDI' -Action { Invoke-DriverInstall }
                Wait-MinstContinue
            }
            '3' {
                Invoke-MenuAction -Title 'установку Microsoft Office 2021' -Action { Invoke-OfficeInstall }
                Wait-MinstContinue
            }
            '4' {
                Invoke-MenuAction -Title 'активацию Windows/Office (MAS)' -Action { Invoke-Activation }
                Wait-MinstContinue
            }
            '5' {
                Invoke-MenuAction -Title 'очистку Windows 11 (Win11Debloat)' -Action { Invoke-Debloat }
                Wait-MinstContinue
            }
            '6' {
                Invoke-MenuAction -Title 'добавление значков и ярлыков' -Action { Invoke-Shortcuts }
                Wait-MinstContinue
            }
            '7' {
                Invoke-MenuAction -Title 'импорт Wi-Fi и подключение' -Action { Invoke-WiFiImport }
                Wait-MinstContinue
            }
            '8' {
                Invoke-MenuAction -Title 'открытие Защитника Windows' -Action { Invoke-DefenderSettings }
                Wait-MinstContinue
            }
            '9' {
                Show-MinstResult -Result (Invoke-AutoSetup)
                Wait-MinstContinue
            }
            '0' {
                return
            }
            default {
                Write-Host 'Неверный выбор.' -ForegroundColor Red
                Start-Sleep -Milliseconds 700
            }
        }
    }
}
