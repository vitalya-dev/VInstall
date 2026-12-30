<#
    Menu.ps1
    Главное меню, список EXE из software/ и выбор пользователя.
    Разбор INI выполняет Config.ps1, запуск процессов — Installer.ps1.
#>

function Read-VInstallInput {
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

function Read-VInstallKey {
    <#
        Читает одну клавишу без ожидания Enter.
        Возвращает символ, пустую строку для Enter или $null при недоступном вводе.
        При ошибке чтения клавиши использует Read-Host как запасной вариант.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prompt
    )

    Write-Host -NoNewline ("{0}: " -f $Prompt)
    try {
        $key = [Console]::ReadKey($true)
    } catch {
        Write-Host ''
        return Read-VInstallInput -Prompt $Prompt
    }

    $ch = $key.KeyChar
    if ($ch -eq "`r" -or $ch -eq "`n") {
        Write-Host ''
        return ''
    }

    if ([char]::IsControl($ch)) {
        Write-Host ''
        return ''
    }

    Write-Host $ch
    return [string]$ch
}

function Wait-VInstallSecondsOrKey {
    <#
        Ждёт указанное число секунд, но прерывается при нажатии любой клавиши.
        Возвращает $true, если пользователь нажал клавишу, и $false, если время вышло.
        Нажатая клавиша поглощается, чтобы не попасть в следующее чтение ввода.
        Если консольный ввод недоступен, просто дожидается окончания интервала.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [int]$Seconds
    )

    if ($Seconds -le 0) { return $false }

    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        while ($timer.Elapsed.TotalSeconds -lt $Seconds) {
            if ([Console]::KeyAvailable) {
                [void][Console]::ReadKey($true)
                return $true
            }

            $remainingMs = [int](($Seconds * 1000) - $timer.Elapsed.TotalMilliseconds)
            if ($remainingMs -le 0) { break }
            Start-Sleep -Milliseconds ([Math]::Min(100, $remainingMs))
        }
    } catch {
        # Консольный ввод недоступен (например, перенаправлен) — спим оставшееся время.
        $remainingMs = [int](($Seconds * 1000) - $timer.Elapsed.TotalMilliseconds)
        if ($remainingMs -gt 0) { Start-Sleep -Milliseconds $remainingMs }
    }

    return $false
}

function Read-VInstallChoice {
    <#
        Читает выбор из меню без обязательного Enter.
        Для однозначных меню достаточно одного нажатия.
        Если возможны многозначные номера, дочитывает цифры коротким ожиданием.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prompt,

        [int]$MaxIndex = 9
    )

    $first = Read-VInstallKey -Prompt $Prompt
    if ($null -eq $first) { return $null }
    if ($first -eq '') { return '' }

    if ($MaxIndex -lt 10 -or $first -notmatch '^\d$') {
        return $first
    }

    $buffer = $first
    $deadline = [DateTime]::UtcNow.AddMilliseconds(700)
    while ([DateTime]::UtcNow -lt $deadline) {
        try {
            if ([Console]::KeyAvailable) {
                $next = [Console]::ReadKey($true)
                $nch = $next.KeyChar
                if ($nch -eq "`r" -or $nch -eq "`n") { break }
                if ($nch -match '^\d$') {
                    $buffer += [string]$nch
                    Write-Host -NoNewline $nch
                    $deadline = [DateTime]::UtcNow.AddMilliseconds(700)
                    if ($buffer.Length -ge ([string]$MaxIndex).Length) { break }
                    continue
                }
                break
            }
        } catch {
            break
        }
        Start-Sleep -Milliseconds 30
    }

    Write-Host ''
    return $buffer
}

# Подтверждения действий отключены по решению пользователя.

function Wait-VInstallContinue {
    [void](Read-VInstallKey 'Нажмите любую клавишу для возврата в меню')
}

function Invoke-MenuAction {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Title,

        [Parameter(Mandatory = $true)]
        [scriptblock]$Action
    )

    Write-VInstallLog -Message ("Запуск действия: {0}" -f $Title)
    $actionStartedAt = Get-Date
    $result = $null
    try {
        $result = & $Action
    } catch {
        Write-VInstallErrorLog -Context ("Исключение при выполнении действия: {0}" -f $Title) -ErrorRecord $_
        throw
    }
    $actionDuration = (Get-Date) - $actionStartedAt
    if ($null -ne $result) {
        Write-VInstallLog -Message ("Действие «{0}» вернуло результат: Name={1}; Ok={2}; Error={3}; ExitCode={4}; Skipped={5}; RebootHint={6}; длительность: {7}" -f `
            $Title, $result.Name, $result.Ok, $result.Error, $result.ExitCode, $result.Skipped, $result.RebootHint, $actionDuration.ToString('hh\:mm\:ss'))
        Show-VInstallResult -Result $result
    } else {
        Write-VInstallLog -Message ("Действие «{0}» завершено без результата (обычно фоновый запуск); длительность: {1}" -f $Title, $actionDuration.ToString('hh\:mm\:ss'))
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
        Write-VInstallLog -Message ("Сканирование software: EXE не найдены в {0}" -f $softwareDir) -Level 'WARN'
        return @()
    }

    $entries = @()
    $iniText = 'файл не найден'
    if (Test-Path -LiteralPath $script:IniPath -PathType Leaf) {
        try {
            $entries = @(Read-VInstallIni -Path $script:IniPath)
            $iniText = "записей: $($entries.Count)"
        } catch {
            $iniText = "ошибка чтения: $($_.Exception.Message)"
            Write-Host ("[ОШИБКА] Не удалось прочитать minst.ini: {0}" -f $_.Exception.Message) -ForegroundColor Red
            Write-VInstallErrorLog -Context ("Не удалось прочитать minst.ini: {0}" -f $script:IniPath) -ErrorRecord $_
        }
    } else {
        Write-Host ("[ВНИМАНИЕ] Файл не найден: {0}" -f $script:IniPath) -ForegroundColor Yellow
        Write-VInstallLog -Message ("Файл INI не найден: {0}" -f $script:IniPath) -Level 'WARN'
    }

    Write-VInstallLog -Message ("Сканирование software: {0}; EXE: {1}; INI: {2} ({3})" -f $softwareDir, $exes.Count, $script:IniPath, $iniText)

    $items = New-Object System.Collections.ArrayList
    foreach ($exe in $exes) {
        $match = Get-VInstallMatches -Entries $entries -ExePath $exe.FullName -ProjectRoot $script:ProjectRoot
        $marker = switch ($match.Status) {
            'Found'     { '[ключ найден]' }
            'Ambiguous' { '[несколько ключей]' }
            'NoKey'     { '[ключ не задан]' }
            default     { '[ключ не найден]' }
        }

        $keySummary = @($match.Keys | ForEach-Object { if ([string]::IsNullOrWhiteSpace($_)) { '(пусто)' } else { $_ } }) -join ' | '
        Write-VInstallLog -Message ("Сопоставление: {0}; статус: {1}; записей INI: {2}; уникальных ключей: {3}; ключи: {4}" -f `
            $exe.Name, $match.Status, @($match.Entries).Count, @($match.Keys).Count, $(if ($keySummary) { $keySummary } else { '(нет)' }))

        [void]$items.Add([pscustomobject]@{
            Exe         = $exe
            Match       = $match
            DisplayName = Get-VInstallDisplayName -Match $match
            Marker      = $marker
        })
    }

    return @($items)
}

function Select-VInstallVariant {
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
        Write-VInstallLog -Message ("Выбор варианта ключа: вариант {0} — {1}; ключ: {2}; Id: {3}" -f ($i + 1), $variants[$i].Name, $variants[$i].Key, $variants[$i].Id)
    }
    Write-Host '  0. Отмена'

    while ($true) {
        $answer = Read-VInstallChoice -Prompt 'Выбери вариант' -MaxIndex $variants.Count
        if ($null -eq $answer) {
            Write-VInstallLog -Message 'Выбор варианта ключа: ввод недоступен, отмена.'
            return $null
        }
        if ($answer.Trim() -eq '0') {
            Write-VInstallLog -Message 'Выбор варианта ключа: отменено пользователем.'
            return $null
        }

        $index = 0
        if ([int]::TryParse($answer, [ref]$index) -and $index -ge 1 -and $index -le $variants.Count) {
            Write-VInstallLog -Message ("Выбор варианта ключа: выбран вариант {0} — {1}; ключ: {2}" -f $index, $variants[$index - 1].Name, $variants[$index - 1].Key)
            return $variants[$index - 1]
        }
        Write-Host 'Неверный выбор.' -ForegroundColor Red
        Write-VInstallLog -Message ("Выбор варианта ключа: неверный ввод «{0}»" -f $answer) -Level 'WARN'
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

    Write-VInstallLog -Message ("Установка программы: {0}; файл: {1}; статус ключа: {2}; записей INI: {3}" -f $Item.Exe.Name, $Item.Exe.FullName, $match.Status, @($match.Entries).Count)

    switch ($match.Status) {
        'Found' {
            $entry = $match.Entries | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Key) } | Select-Object -First 1
            $arguments = $entry.Key
            $displayName = $entry.Name
            Write-VInstallLog -Message ("Выбран ключ из INI: запись «{0}»; Id: {1}; ключ: {2}" -f $entry.Name, $entry.Id, $entry.Key)
        }
        'Ambiguous' {
            $entry = Select-VInstallVariant -Match $match
            if ($null -eq $entry) {
                Write-VInstallLog -Message ("Установка программы {0} отменена (вариант не выбран)." -f $Item.Exe.Name)
                return
            }
            $arguments = $entry.Key
            $displayName = $entry.Name
        }
        'NoKey' {
            Write-Host ''
            Write-Host '[ВНИМАНИЕ] В minst.ini для этого файла не задан ключ тихой установки. Запуск без аргументов.' -ForegroundColor Yellow
            Write-VInstallLog -Message ("Для {0} в INI нет ключа (NoKey) — запуск без аргументов." -f $Item.Exe.Name) -Level 'WARN'
        }
        default {
            Write-Host ''
            Write-Host '[ВНИМАНИЕ] Запись в minst.ini не найдена. Тихий ключ неизвестен. Запуск без аргументов.' -ForegroundColor Yellow
            Write-VInstallLog -Message ("Для {0} запись в INI не найдена (NotFound) — запуск без аргументов." -f $Item.Exe.Name) -Level 'WARN'
        }
    }

    $argumentsText = if ([string]::IsNullOrWhiteSpace($arguments)) { '(нет)' } else { $arguments }

    Write-Host ''
    Write-Host ("Программа: {0}" -f $displayName)
    Write-Host ("Файл:      {0}" -f $Item.Exe.FullName)
    Write-Host ("Аргументы: {0}" -f $argumentsText)

    $result = Invoke-VInstallProcess `
        -FilePath $Item.Exe.FullName `
        -Arguments $arguments `
        -WorkingDirectory (Split-Path -Parent $Item.Exe.FullName) `
        -DisplayName $displayName

    Write-VInstallLog -Message ("Результат ручной установки {0}: Ok={1}; Error={2}; ExitCode={3}; длительность: {4}; RebootHint={5}" -f `
        $Item.Exe.Name, $result.Ok, $result.Error, $result.ExitCode, $result.Duration, $result.RebootHint)
    Show-VInstallResult -Result $result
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

    Write-VInstallLog -Message ("Старт установки всех программ из software. Всего: {0}; с ключом: {1}; с несколькими ключами: {2}; без ключа: {3}" -f `
        $items.Count, $readyCount, $ambiguousCount, $noKeyItems.Count)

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
            Write-VInstallLog -Message ("Установка всех: {0}; запись INI: {1}; ключ: {2}" -f $item.Exe.Name, $entry.Name, $entry.Key)
        } elseif ($item.Match.Status -eq 'Ambiguous') {
            Write-Host ''
            Write-Host ("[ВЫБОР] {0}: в minst.ini несколько разных ключей." -f $item.DisplayName) -ForegroundColor Yellow
            $entry = Select-VInstallVariant -Match $item.Match
            if ($null -eq $entry) {
                $install = $false
                $skipped++
                Write-Host ("[ПРОПУЩЕНО] {0}" -f $item.DisplayName) -ForegroundColor Yellow
                Write-VInstallLog -Message ("Установка всех: {0} пропущена (вариант не выбран)" -f $item.Exe.Name) -Level 'WARN'
            } else {
                $arguments = $entry.Key
                $displayName = $entry.Name
            }
        } else {
            $install = $false
            $skipped++
            Write-Host ''
            Write-Host ("[ПРОПУЩЕНО] {0}: тихий ключ не найден." -f $item.DisplayName) -ForegroundColor Yellow
            Write-VInstallLog -Message ("Установка всех: {0} пропущена (ключ не найден)" -f $item.Exe.Name) -Level 'WARN'
        }

        if (-not $install) { continue }

        $argumentsText = if ([string]::IsNullOrWhiteSpace($arguments)) { '(нет)' } else { $arguments }

        Write-Host ''
        Write-Host ('--- {0} ---' -f $displayName) -ForegroundColor Cyan
        Write-Host ("Файл:      {0}" -f $item.Exe.FullName)
        Write-Host ("Аргументы: {0}" -f $argumentsText)

        $result = Invoke-VInstallProcess `
            -FilePath $item.Exe.FullName `
            -Arguments $arguments `
            -WorkingDirectory (Split-Path -Parent $item.Exe.FullName) `
            -DisplayName $displayName

        Show-VInstallResult -Result $result

        if ($result.Ok) {
            $installed++
            Write-VInstallLog -Message ("Установка всех: {0} завершена; код: {1}; длительность: {2}; RebootHint={3}" -f `
                $item.Exe.Name, $result.ExitCode, $result.Duration, $result.RebootHint)
        } else {
            $failed++
            Write-VInstallLog -Message ("Установка всех: ошибка запуска {0}: {1}" -f $item.Exe.Name, $result.Error) -Level 'ERROR'
            Write-Host '[ВНИМАНИЕ] Ошибка установки, продолжаю со следующей программой.' -ForegroundColor Yellow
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

    Write-VInstallLog -Message ("Установка всех программ: завершено {0}, ошибок {1}, пропущено {2}" -f $installed, $failed, $skipped)
}

function Show-ProgramMenu {
    Write-VInstallLog -Message 'Открыто меню установки программ.'
    while ($true) {
        Clear-Host
        Write-Host '==================================================='
        Write-Host '              УСТАНОВКА ПРОГРАММ'
        Write-Host '==================================================='
        Write-Host ''

        $items = @(Get-ProgramItems)
        if ($items.Count -eq 0) {
            Write-Host 'В папке software/ нет EXE-файлов.' -ForegroundColor Yellow
            Write-VInstallLog -Message 'Меню установки программ: EXE не найдены, возврат в главное меню.' -Level 'WARN'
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
        $answer = Read-VInstallChoice -Prompt 'Выбери программу' -MaxIndex $items.Count
        if ($null -eq $answer) {
            Write-VInstallLog -Message 'Меню установки программ: ввод недоступен, возврат в главное меню.'
            return
        }

        $answerText = $answer.Trim()

        if ($answerText -eq '0') {
            Write-VInstallLog -Message 'Меню установки программ: выбран возврат (0).'
            return
        }

        if ($answerText -match '^(a|а)$') {
            Write-VInstallLog -Message 'Меню установки программ: выбрана установка всех программ (A).'
            Invoke-AllProgramInstallations
            Wait-VInstallContinue
            continue
        }

        $index = 0
        if (-not [int]::TryParse($answerText, [ref]$index) -or $index -lt 1 -or $index -gt $items.Count) {
            Write-Host 'Неверный выбор.' -ForegroundColor Red
            Write-VInstallLog -Message ("Меню установки программ: неверный выбор «{0}»." -f $answerText) -Level 'WARN'
            Start-Sleep -Milliseconds 700
            continue
        }

        Write-VInstallLog -Message ("Меню установки программ: выбрана программа {0} — {1}." -f $index, $items[$index - 1].DisplayName)
        Invoke-ProgramInstallation -Item $items[$index - 1]
        Wait-VInstallContinue
    }
}

function Show-MainMenu {
    Write-VInstallLog -Message 'Открыто главное меню.'
    while ($true) {
        Clear-Host
        Write-Host '==================================================='
        Write-Host '                  VINSTALL'
        Write-Host '==================================================='
        Write-Host ''
        Write-Host '  1 - Установить программу из software'
        Write-Host '  2 - Установить драйверы (Snappy Driver Installer, в фоне)'
        Write-Host '  3 - Установить Microsoft Office 2021 (в фоне)'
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

        $choice = Read-VInstallChoice -Prompt 'Выбери пункт' -MaxIndex 9
        if ($null -eq $choice) {
            Write-VInstallLog -Message 'Главное меню: ввод недоступен, выход.'
            return
        }

        Write-VInstallLog -Message ("Главное меню: выбор «{0}»." -f $choice.Trim())

        switch ($choice.Trim()) {
            '1' {
                Show-ProgramMenu
            }
            '2' {
                Invoke-MenuAction -Title 'установку драйверов SDI' -Action { Invoke-DriverInstall }
                # Возврат в меню сразу после запуска: ожидание и статус не нужны.
            }
            '3' {
                Invoke-MenuAction -Title 'установку Microsoft Office 2021' -Action { Invoke-OfficeInstall }
                # Возврат в меню сразу после запуска: ожидание и статус не нужны.
            }
            '4' {
                Invoke-MenuAction -Title 'активацию Windows/Office (MAS)' -Action { Invoke-Activation }
                Wait-VInstallContinue
            }
            '5' {
                Invoke-MenuAction -Title 'очистку Windows 11 (Win11Debloat)' -Action { Invoke-Debloat }
                Wait-VInstallContinue
            }
            '6' {
                Invoke-MenuAction -Title 'добавление значков и ярлыков' -Action { Invoke-Shortcuts }
                Wait-VInstallContinue
            }
            '7' {
                Invoke-MenuAction -Title 'импорт Wi-Fi и подключение' -Action { Invoke-WiFiImport }
                Wait-VInstallContinue
            }
            '8' {
                Invoke-MenuAction -Title 'открытие Защитника Windows' -Action { Invoke-DefenderSettings }
                Wait-VInstallContinue
            }
            '9' {
                Write-VInstallLog -Message 'Запуск автоматического режима из главного меню.'
                $autoResult = Invoke-AutoSetup
                Write-VInstallLog -Message ("Результат автоматического режима: Name={0}; Ok={1}; Error={2}; RebootHint={3}; длительность: {4}" -f `
                    $autoResult.Name, $autoResult.Ok, $autoResult.Error, $autoResult.RebootHint, $autoResult.Duration)
                Show-VInstallResult -Result $autoResult
                Wait-VInstallContinue
            }
            '0' {
                Write-VInstallLog -Message 'Главное меню: выбран выход (0).'
                return
            }
            default {
                Write-Host 'Неверный выбор.' -ForegroundColor Red
                Write-VInstallLog -Message ("Главное меню: неверный выбор «{0}»." -f $choice.Trim()) -Level 'WARN'
                Start-Sleep -Milliseconds 700
            }
        }
    }
}
