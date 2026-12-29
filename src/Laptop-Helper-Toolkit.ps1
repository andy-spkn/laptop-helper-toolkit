# Laptop-Helper-Toolkit.ps1 - version 2026-12-29.6
# "Laptop Helper Toolkit": tray icon with the laptop's tools (ASUS TUF A17 FA706QM) in one menu (right or
# left click):
#   - "G-Helper Auto Mode": state of its task (it runs at logon), its last line in the log, on/off,
#     start/restart, install (also turned off) or remove the task, its settings;
#   - "Bluetooth Helper": turns Bluetooth off when the screen goes off on battery (Modern Standby) and
#     on again when it comes back: the built-in MT7921 keeps the laptop from sleeping deeply; brings
#     Bluetooth back when the adapter drops out, by itself and with "Поднять Bluetooth" in the menu;
#   - "Copilot Auto Delete": its task runs one check at logon and then every N hours (no process in the
#     background); it removes the Copilot app that Windows 11 Home installs again by itself (a
#     notification when it did); "Проверить сейчас", the time of the last check, on/off, its settings
#     (saving the period re-registers the task);
#   - "Отчёты": ONE log for everything, in time order - the lines of this utility ([Утилита]), of
#     Auto Mode ([G-Helper Auto Mode]), of the cleanup ([Очистка]) and the events of Windows that the module
#     Reports adds (crashes, blue screens, hardware, Bluetooth and Wi-Fi, power, program crashes);
#     opened in a window with "Обновить", "Очистить лог" and Notepad; "Очистить лог..." in the menu
#     too. The events are added when the log is opened and once an hour. No module has a log of its own;
#   - "Очистка мусора": Clean-Junk (what to clean is in its settings), a preview of what it would
#     free, DISM component cleanup, the Windows Disk Cleanup;
#   - a warning (red dot on the icon and a notification) when Auto Mode is enabled but has not been
#     running for 1.5 min;
#   - "Об утилите": the version (one for the whole utility), folders, the modules with a "?" each
#     that tells what the module does;
#   - Настройки утилиты: light or dark theme, "Запускать вместе с Windows" (the logon trigger of the
#     task "Laptop Helper Toolkit").
# Menu icons: glyphs of the Windows icon font, colored by state for Auto Mode. Menu and buttons in
# the style of Windows 11 (rounded corners, rounded highlight). No tooltips on the items: on Windows
# they showed up behind the menu.
#
# Layout, C:\Program Files\Laptop Helper Toolkit (only admins can change files there; the utility and
# Auto Mode run with admin rights):
#   Laptop-Helper-Toolkit.ps1, settings.psd1 (all settings: a section for the utility and one for every
#     module, 2026-12-17), Logs\Laptop-Helper-Toolkit.log (the one log), Logs\Reports.state (up to when
#     the events of Windows are in it)
#   <module>\<module>.ps1 for every module: GHelper-AutoMode, Bluetooth-Helper, Clean-Junk,
#   Reports, Copilot-AutoDelete.
#   Settings are changed in settings.psd1: only the value is replaced (found by the PowerShell parser:
#   comments and the rest stay), the result must parse and hold exactly the new values, the previous
#   file stays as .bak; a running script is restarted to take them. A script reads its section of
#   settings.psd1 at start and keeps its own defaults for what is missing there.
#
#   -Install    (elevated terminal) unblocks the scripts, makes settings.psd1 if missing, points the
#               tasks of the modules to their files (on/off kept, started again if they ran),
#               registers "Laptop Helper Toolkit" (at logon, highest privileges, through conhost so that no
#               window shows) and starts it. Run it again after every update.
#   -Uninstall  stops the utility and removes its task (Auto Mode's task stays: the menu removes it).
#   -Launch     what "Install and Run.cmd" in this folder runs (a double click, 2026-12-19): not
#               installed, moved or updated (no "Установлена версия <this>" in the log) -> asks for
#               admin rights (UAC) and runs -Install -Pause in a window of its own; otherwise starts
#               the utility. -Pause: the window waits for Enter at the end.
# Started by hand without these, it starts its task and exits. Windows PowerShell 5.1.

param([switch]$Install, [switch]$Uninstall, [switch]$Launch, [switch]$Pause)

$ErrorActionPreference = 'Stop'
$Version = '2026-12-29.6'
$Dir = $PSScriptRoot
$TrayPath = $PSCommandPath
$AppName = 'Laptop Helper Toolkit'
$Theme = 'светлая'                 # theme of the menu and windows; the chosen one is in settings.psd1 (section Utility)
$TraySettingsFile = Join-Path $Dir 'settings.psd1'
$TrayTask = 'Laptop Helper Toolkit'

# Modules: Id -> folder (and script name without .ps1). A module folder holds its script; its settings
# are a section of settings.psd1 in this folder
$Modules = [ordered]@{
    AutoMode = 'GHelper-AutoMode'
    BluetoothHelper = 'Bluetooth-Helper'
    Cleanup     = 'Clean-Junk'
    Reports     = 'Reports'
    CopilotAutoDelete = 'Copilot-AutoDelete'
}
$CommonFile = Join-Path (Join-Path $Dir 'Common') 'Common.ps1'   # what the modules share; none of them starts without it
function Get-ModuleDir([string]$Id) { Join-Path $Dir $Modules[$Id] }
function Get-ModuleFile([string]$Id) { Join-Path (Get-ModuleDir $Id) "$($Modules[$Id]).ps1" }
function Get-ModuleSettingsFile([string]$Id) { $TraySettingsFile }   # one file for all (2026-12-17)

# The one log of everything (the utility, the modules, the events of Windows), in Logs of this folder;
# Reports.state: up to when the events of Windows are in it
$LogDir = Join-Path $Dir 'Logs'
$LogFile = Join-Path $LogDir 'Laptop-Helper-Toolkit.log'
$ReportState = Join-Path $LogDir 'Reports.state'
$SettingsState = Join-Path $LogDir 'Settings.state'   # settings.psd1 existed: missing later, it was removed
$LogTag = 'Утилита'

# The scripts with a task at logon: menu name, task, module, its tag in the one log, run level for a new task
$Scripts = @(
    @{ Id = 'AutoMode'; Name = 'G-Helper Auto Mode'; Short = 'G-Helper Auto Mode'; Task = 'GHelper Auto Mode'
       File = 'GHelper-AutoMode.ps1'; LogTag = 'G-Helper Auto Mode'; RunLevel = 'Highest' }
    @{ Id = 'BluetoothHelper'; Name = 'Bluetooth Helper'; Short = 'Bluetooth Helper'; Task = 'Bluetooth Helper'
       File = 'Bluetooth-Helper.ps1'; LogTag = 'Bluetooth Helper'; RunLevel = 'Highest'
       Exclude = ' -Restore\b' }   # "Поднять Bluetooth": the same file run once, not the module at work
    # Periodic: runs one check and exits; its task repeats every Hours (the setting HoursPath) from logon
    @{ Id = 'CopilotAutoDelete'; Name = 'Copilot Auto Delete'; Short = 'Copilot Auto Delete'; Task = 'Copilot Auto Delete'
       File = 'Copilot-AutoDelete.ps1'; LogTag = 'Copilot Auto Delete'; RunLevel = 'Highest'; Periodic = $true; HoursPath = 'IntervalHours'; DefaultHours = 4 }
)

# Settings that can be changed, in settings.psd1 of this folder. Path: keys from the section of the
# utility or the module (added below: $SettingSections); Index: element of an array value ('Turbo', 100).
# Header: a caption line in the settings window. Special: not in a file
$ModeChoices = @('Turbo', 'Balanced', 'Silent')
$SettingDefs = @{
    AutoMode = @(
        @{ Label = 'Зарядка, энергосбережение выкл.: режим'; Path = 'Modes', 'AC', '$false'; Index = 0; Type = 'choice'; Choices = $ModeChoices }
        @{ Label = 'Зарядка, энергосбережение выкл.: яркость, %'; Path = 'Modes', 'AC', '$false'; Index = 1; Type = 'int'; Min = 0; Max = 100 }
        @{ Label = 'Зарядка, энергосбережение вкл.: режим'; Path = 'Modes', 'AC', '$true'; Index = 0; Type = 'choice'; Choices = $ModeChoices }
        @{ Label = 'Зарядка, энергосбережение вкл.: яркость, %'; Path = 'Modes', 'AC', '$true'; Index = 1; Type = 'int'; Min = 0; Max = 100 }
        @{ Label = 'Батарея, энергосбережение выкл.: режим'; Path = 'Modes', 'Battery', '$false'; Index = 0; Type = 'choice'; Choices = $ModeChoices }
        @{ Label = 'Батарея, энергосбережение выкл.: яркость, %'; Path = 'Modes', 'Battery', '$false'; Index = 1; Type = 'int'; Min = 0; Max = 100 }
        @{ Label = 'Батарея, энергосбережение вкл.: режим'; Path = 'Modes', 'Battery', '$true'; Index = 0; Type = 'choice'; Choices = $ModeChoices }
        @{ Label = 'Батарея, энергосбережение вкл.: яркость, %'; Path = 'Modes', 'Battery', '$true'; Index = 1; Type = 'int'; Min = 0; Max = 100 }
    )
    Cleanup = @(
        @{ Label = 'Не трогать файлы моложе, ч'; Path = 'MinAgeHours'; Type = 'int'; Min = 0; Max = 720
           Help = 'Недавние файлы может использовать работающая программа. 0 - удалять все, кроме открытых.' }
        @{ Header = 'Что очищать' }
        @{ Label = 'Временные файлы'; Path = 'UserTemp'; Type = 'bool'; Help = 'Папка %TEMP% вашей учётной записи.' }
        @{ Label = 'Временные файлы Windows'; Path = 'WindowsTemp'; Type = 'bool'; Help = 'Папка C:\Windows\Temp.' }
        @{ Label = 'Установщики драйверов AMD и NVIDIA'; Path = 'DriverInstallers'; Type = 'bool'
           Help = 'Распакованные установщики: C:\AMD, C:\NVIDIA и загрузки NVIDIA. Сами драйверы и пакеты для их отката не трогаются.' }
        @{ Label = 'Кэш доставки обновлений'; Path = 'DeliveryCache'; Type = 'bool'
           Help = 'Части обновлений Windows, которые компьютер хранит, чтобы раздавать другим. Если понадобятся, Windows скачает их заново.' }
        @{ Label = 'Прошивки iPhone/iPad (.ipsw)'; Path = 'IPhoneFirmware'; Type = 'bool'
           Help = 'Прошивки, скачанные iTunes или «Устройствами Apple». Резервная копия iPhone не удаляется никогда.' }
        @{ Label = 'Кэши шейдеров видеокарт'; Path = 'ShaderCache'; Type = 'bool'
           Help = 'После очистки первые запуски игр могут подтормаживать, пока кэш собирается заново.' }
        @{ Label = 'Корзина'; Path = 'RecycleBin'; Type = 'bool' }
    )
    Reports = @(
        @{ Label = 'Первый сбор: события за, дней'; Path = 'FirstDays'; Type = 'int'; Min = 1; Max = 60
           Help = 'Когда событий Windows в логе ещё нет (первый запуск), добавляются события за столько дней. Дальше - только новые.' }
        @{ Label = 'Хранить записи, дней'; Path = 'KeepDays'; Type = 'int'; Min = 7; Max = 365; Help = 'Более старые записи удаляются из лога.' }
        @{ Header = 'События Windows в логе' }
        @{ Label = 'Сбои'; Path = 'Crashes'; Type = 'bool'; Help = 'Перезагрузки без нормального выключения, синие экраны, дампы памяти, нехватка памяти.' }
        @{ Label = 'Железо'; Path = 'Hardware'; Type = 'bool'; Help = 'Аппаратные ошибки WHEA (процессор, память, PCIe), сбросы видеодрайвера, ошибки диска и USB.' }
        @{ Label = 'Bluetooth и Wi-Fi'; Path = 'BtWifi'; Type = 'bool'; Help = 'Ошибки адаптеров MediaTek, подключения и отключения Wi-Fi.' }
        @{ Label = 'Питание'; Path = 'Power'; Type = 'bool'; Help = 'Зарядка и батарея (с процентом заряда), сон и гибернация с их длительностью, включение и выключение Windows и кто его запросил.' }
        @{ Label = 'Падения программ'; Path = 'AppCrashes'; Type = 'bool'; Help = 'Программы, которые упали или зависли и были закрыты Windows.' }
        @{ Label = 'Обновления'; Path = 'Updates'; Type = 'bool'; Help = 'Установленные обновления Windows и драйверов и ошибки их установки. Приложения из Store и базы Microsoft Defender не записываются.' }
    )
    BluetoothHelper = @(
        @{ Header = 'Во время сна' }
        @{ Label = 'Выключать только на батарее'; Path = 'OnlyOnBattery'; Type = 'bool'
           Help = 'На зарядке Bluetooth во сне не выключается. Если снять галочку, Bluetooth будет выключаться при каждом погасании экрана.' }
        @{ Header = 'Если Bluetooth отвалился' }
        @{ Label = 'Поднимать автоматически'; Path = 'AutoRestore'; Type = 'bool'
           Help = 'Адаптер пропал и не вернулся сам за минуту - модуль перезапустит зависший USB-порт. Если снять галочку, будет только уведомление, а поднять Bluetooth можно из меню.' }
        @{ Label = 'Автопопыток подряд'; Path = 'RestoreTries'; Type = 'int'; Min = 1; Max = 5
           Help = 'Каждая длится до 30 с. Если не помогла ни одна, модуль предложит перезагрузить ноутбук.' }
    )
    CopilotAutoDelete = @(
        @{ Label = 'Проверять раз в, ч'; Path = 'IntervalHours'; Type = 'int'; Min = 1; Max = 168
           Help = 'Первая проверка - при входе в Windows, дальше через каждые столько часов, пока компьютер включён. После выключения отсчёт начинается заново.' }
        @{ Label = 'Удалять заготовку Copilot'; Path = 'Provisioned'; Type = 'bool'
           Help = 'Копия пакета в Windows, из которой Copilot ставится заново для каждого пользователя после больших обновлений.' }
        @{ Label = 'Удалять и Microsoft 365 Copilot'; Path = 'OfficeHub'; Type = 'bool'
           Help = 'Отдельное приложение Microsoft.MicrosoftOfficeHub (бывшее «Office»). Не трогает Word, Excel и другие программы Office.' }
    )
    Tray = @(
        @{ Label = 'Тема меню и окон'; Path = 'Theme'; Type = 'choice'; Choices = @('светлая', 'тёмная') }
        @{ Label = 'Запускать вместе с Windows'; Special = 'AutoStart'; Type = 'bool' }   # not in a file: the task's trigger
    )
}

# All settings in one file, settings.psd1 of this folder (2026-12-17; before, every module had its own
# in its folder): a section per module. The keys of a definition's Path are inside its section
$SettingSections = @{ Tray = 'Utility'; AutoMode = 'AutoMode'; BluetoothHelper = 'BluetoothHelper'; Cleanup = 'Cleanup'; Reports = 'Reports'; CopilotAutoDelete = 'CopilotAutoDelete' }
foreach ($id in @($SettingDefs.Keys)) {
    foreach ($d in @($SettingDefs[$id])) { if ($d.ContainsKey('Path')) { $d.Path = @($SettingSections[$id]) + @($d.Path) } }
}

# settings.psd1 written when there is none (the values are the defaults of the scripts)
$SettingsTemplate = @'
# Настройки Laptop Helper Toolkit: утилита и все модули. Меняются в меню значка («Настройки...» в
# каждом разделе меню); при правке вручную - закрыть утилиту, потом запустить снова.
@{
    # Утилита: «Настройки утилиты...»
    Utility = @{
        Theme = 'светлая'   # тема меню и окон: 'светлая' или 'тёмная'
    }

    # G-Helper Auto Mode -> Настройки...
    AutoMode = @{
        # Питание -> энергосбережение ($false - выключено, $true - включено) -> режим G-Helper
        # ('Turbo', 'Balanced' или 'Silent') и яркость встроенного экрана, %
        Modes = @{
            AC      = @{ $false = 'Turbo',    100; $true = 'Balanced', 75 }
            Battery = @{ $false = 'Balanced', 75;  $true = 'Silent',   50 }
        }
    }

    # Bluetooth Helper -> Настройки...
    BluetoothHelper = @{
        OnlyOnBattery = $true   # выключать Bluetooth на время сна только на батарее
        AutoRestore   = $true   # поднимать Bluetooth, если адаптер пропал и не вернулся за минуту
        RestoreTries  = 1       # сколько автопопыток подряд (1-5)
    }

    # Очистка мусора -> Настройки...
    Cleanup = @{
        MinAgeHours      = 1        # файлы моложе стольких часов не трогать (0 - все, что не открыты)
        UserTemp         = $true    # временные файлы пользователя (%TEMP%)
        WindowsTemp      = $true    # C:\Windows\Temp
        DriverInstallers = $true    # C:\AMD, C:\NVIDIA, установщики NVIDIA
        DeliveryCache    = $true    # кэш оптимизации доставки обновлений
        IPhoneFirmware   = $true    # скачанные прошивки iPhone/iPad (.ipsw), не резервная копия
        ShaderCache      = $false   # кэши шейдеров видеокарт
        RecycleBin       = $false   # Корзина
    }

    # Отчёты -> Настройки... (общий лог утилиты и событий Windows)
    Reports = @{
        FirstDays  = 7       # первый сбор (нет Logs\Reports.state): события за столько дней
        KeepDays   = 90      # записи старше стольких дней удаляются из лога
        Crashes    = $true   # перезагрузки без выключения, синие экраны, дампы, нехватка памяти
        Hardware   = $true   # WHEA, сбросы видеодрайвера, ошибки диска и USB
        BtWifi     = $true   # ошибки Bluetooth и Wi-Fi, подключения и отключения Wi-Fi
        Power      = $true   # сеть и батарея, сон и выход из сна, включение и выключение Windows
        AppCrashes = $true   # падения и зависания программ
        Updates    = $true   # обновления Windows и драйверов: установленные и с ошибкой
    }

    # Copilot Auto Delete -> Настройки...
    CopilotAutoDelete = @{
        IntervalHours = 4       # проверка при входе в Windows и дальше раз во столько часов
        Provisioned   = $true   # удалять и заготовку, из которой Windows ставит Copilot заново
        OfficeHub     = $false  # удалять и Microsoft 365 Copilot (Microsoft.MicrosoftOfficeHub)
    }
}
'@
# Help of a settings window (its "?" button at the bottom); a row's own help is Help in its definition
$SettingNotes = @{
    AutoMode = 'Режим G-Helper и яркость экрана для каждого сочетания питания и энергосбережения. После сохранения скрипт перезапускается и сразу ставит нужные; дальше - при каждой смене питания или энергосбережения.'
    BluetoothHelper = 'Когда гаснет экран (ноутбук уходит в сон), Bluetooth выключается, а когда экран включается - включается обратно. Только если он был включён: выключенный вами не трогается. Пока экран погашен, Bluetooth-наушники и мышь не работают. Если адаптер отвалился, модуль может поднять его сам, без перезагрузки; вручную - «Поднять Bluetooth» в меню.'
    Cleanup = 'Загрузки, пакеты драйверов и резервная копия iPhone не удаляются никогда. Файлы, открытые в программах, пропускаются.'
    Reports = 'События Windows добавляются в лог при его открытии и раз в час. Изменения действуют со следующего сбора; то, что уже в логе, остаётся.'
    CopilotAutoDelete = 'Windows 11 Home сама ставит Copilot заново после удаления. Модуль проверяет это при входе в Windows и раз в несколько часов (в фоне ничего не работает) и удаляет его; каждое удаление - запись в логе и уведомление.'
    Tray = ''
}
$StateText = @{ running = 'работает'; stopped = 'не запущен'; disabled = 'выключен'; missing = 'не установлен'; idle = 'включён' }   # idle: a periodic one between its checks
$ShortNames = @{}

# A line of the one log: time, [Утилита], text (in Russian: the user reads this log)
function Write-TrayLog([string]$Text) {
    $line = '{0:yyyy-MM-dd HH:mm:ss}  [{1}] {2}' -f (Get-Date), $LogTag, $Text
    try { if (-not [IO.Directory]::Exists($LogDir)) { [void](New-Item -ItemType Directory -Force -Path $LogDir) } } catch { }
    [void](Add-LogLine $line 10)   # a failed log write must not break the menu
}

# Appends a line to the one log. Auto Mode and the cleanup append to it from their own processes,
# and Reports rewrites it with the file locked: a busy file is tried again ($Tries times, 50 ms apart)
function Add-LogLine([string]$Line, [int]$Tries = 20) {
    $bytes = [Text.Encoding]::UTF8.GetBytes("$Line`r`n")
    for ($i = 0; $i -lt $Tries; $i++) {
        try {
            $fs = [IO.File]::Open($LogFile, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::Read)
            try {
                if ($fs.Length -eq 0) { $fs.Write([byte[]](0xEF, 0xBB, 0xBF), 0, 3) }   # UTF-8 with BOM
                $fs.Write($bytes, 0, $bytes.Length)
            } finally { $fs.Dispose() }
            return $true
        } catch [IO.IOException] { Start-Sleep -Milliseconds 50 }
        catch { return $false }
    }
    $false
}

function Test-Elevated {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-CurrentUser { [Security.Principal.WindowsIdentity]::GetCurrent().Name }

function Find-Script([string]$Id) { $Scripts | Where-Object { $_.Id -eq $Id } | Select-Object -First 1 }

# ---------- settings inside the script files ----------

function Get-ScriptAst([string]$Text) {
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errors)
    @{ Ast = $ast; Errors = @($errors) }
}

# The expression of a value: "60", "'Turbo', 100", "@{...}". The right side of an assignment is a
# command expression, a hashtable value is a pipeline of one
function Get-ValueExpression($Statement) {
    if ($Statement -is [System.Management.Automation.Language.ExpressionAst]) { return $Statement }
    if ($Statement -is [System.Management.Automation.Language.CommandExpressionAst]) { return $Statement.Expression }
    if ($Statement -is [System.Management.Automation.Language.PipelineAst] -and $Statement.PipelineElements.Count -eq 1 -and
        $Statement.PipelineElements[0] -is [System.Management.Automation.Language.CommandExpressionAst]) {
        return $Statement.PipelineElements[0].Expression
    }
    $null
}

# A hashtable key as written: AC -> 'AC', $false -> '$false'
function Get-KeyText($Key) {
    if ($Key -is [System.Management.Automation.Language.StringConstantExpressionAst]) { return $Key.Value }
    $Key.Extent.Text
}

# The parser node holding a setting's value (the first assignment of its variable), $null if not there
function Find-SettingNode($Ast, $Def) {
    if (-not $Def.Var) {
        # a settings.psd1: the top table of the file
        $first = @($Ast.EndBlock.Statements)[0]
        if (-not $first) { return $null }
        $expr = Get-ValueExpression $first
        foreach ($key in @($Def.Path)) {
            if (-not $key) { continue }
            if ($expr -isnot [System.Management.Automation.Language.HashtableAst]) { return $null }
            $pair = $null
            foreach ($p in $expr.KeyValuePairs) { if ((Get-KeyText $p.Item1) -eq $key) { $pair = $p; break } }
            if (-not $pair) { return $null }
            $expr = Get-ValueExpression $pair.Item2
        }
        if ($Def.ContainsKey('Index')) {
            if ($expr -isnot [System.Management.Automation.Language.ArrayLiteralAst] -or $expr.Elements.Count -le $Def.Index) { return $null }
            $expr = $expr.Elements[$Def.Index]
        }
        return $expr
    }
    $assign = $Ast.Find({ param($n)
        $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
        $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
        $n.Left.VariablePath.UserPath -eq $Def.Var }, $true)
    if (-not $assign) { return $null }
    if ($Def.ContainsKey('Arg')) {
        $cmd = $assign.Right.Find({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
        if (-not $cmd -or $cmd.CommandElements.Count -le $Def.Arg) { return $null }
        $node = $cmd.CommandElements[$Def.Arg]
        if ($node -is [System.Management.Automation.Language.StringConstantExpressionAst]) { return $node }
        return $null
    }
    $expr = Get-ValueExpression $assign.Right
    foreach ($key in @($Def.Path)) {
        if (-not $key) { continue }
        if ($expr -isnot [System.Management.Automation.Language.HashtableAst]) { return $null }
        $pair = $null
        foreach ($p in $expr.KeyValuePairs) { if ((Get-KeyText $p.Item1) -eq $key) { $pair = $p; break } }
        if (-not $pair) { return $null }
        $expr = Get-ValueExpression $pair.Item2
    }
    if ($Def.ContainsKey('Index')) {
        if ($expr -isnot [System.Management.Automation.Language.ArrayLiteralAst] -or $expr.Elements.Count -le $Def.Index) { return $null }
        $expr = $expr.Elements[$Def.Index]
    }
    $expr
}

# The value a node holds, if it is a plain value of the setting's kind (a number, $true/$false, a
# string, a list of strings); a list comes back as an array of strings. $null if there is no node or
# it holds something else (then the setting counts as not found and is not touched)
function Get-NodeValue($Node, $Def) {
    if (-not $Node) { return $null }
    try { $v = $Node.SafeGetValue() } catch { return $null }
    switch ($Def.Type) {
        'list' {
            if ($v -is [System.Collections.IDictionary]) { return $null }
            return , @(@($v) | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
        }
        'int'  { if ($v -is [int] -or $v -is [long]) { return [int]$v }; return $null }
        'bool' { if ($v -is [bool]) { return $v }; return $null }
    }
    if ($v -is [string]) { return $v }
    $null
}

function Get-ValueDefs($Defs) { @(@($Defs) | Where-Object { -not $_.ContainsKey('Header') }) }

# One value per definition, $null where the setting is not in the text
function Get-SettingValues([string]$Text, $Defs) {
    $ast = (Get-ScriptAst $Text).Ast
    foreach ($d in @($Defs)) { , (Get-NodeValue (Find-SettingNode $ast $d) $d) }
}

# A list value as trimmed, non-empty strings (a list nested in an array is flattened)
function ConvertTo-List($Value) { @(@($Value) | ForEach-Object { $_ } | ForEach-Object { "$_".Trim() } | Where-Object { $_ }) }

function Join-List($Items) { (ConvertTo-List $Items) -join "`n" }

function Test-SameValue($Def, $A, $B) {
    if ($null -eq $A -or $null -eq $B) { return ($null -eq $A) -and ($null -eq $B) }
    switch ($Def.Type) {
        'int'  { return [int]$A -eq [int]$B }
        'bool' { return [bool]$A -eq [bool]$B }
        'list' { return (Join-List $A) -ceq (Join-List $B) }
    }
    "$A" -ceq "$B"
}

# An error text for a value that does not fit its definition, $null if it fits
function Test-SettingValue($Def, $Value) {
    switch ($Def.Type) {
        'int' {
            $n = 0
            if (-not [int]::TryParse("$Value", [ref]$n)) { return "«$($Def.Label)»: нужно целое число" }
            if (($null -ne $Def.Min -and $n -lt $Def.Min) -or ($null -ne $Def.Max -and $n -gt $Def.Max)) { return "«$($Def.Label)»: от $($Def.Min) до $($Def.Max)" }
        }
        'choice' { if (@($Def.Choices) -cnotcontains "$Value") { return "«$($Def.Label)»: одно из $(@($Def.Choices) -join ', ')" } }
        'date' {
            $d = [DateTime]::MinValue
            if (-not [DateTime]::TryParseExact("$Value", 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$d)) {
                return "«$($Def.Label)»: дата в виде ГГГГ-ММ-ДД"
            }
        }
    }
    $null
}

# A value as PowerShell source. In single quotes every kind of single quote mark is doubled
function Format-SettingValue($Def, $Value) {
    $quote = { param($s) "'" + ([regex]::Replace("$s", "['\u2018\u2019\u201A\u201B]", '$0$0')) + "'" }
    switch ($Def.Type) {
        'int'  { return ([int]$Value).ToString([Globalization.CultureInfo]::InvariantCulture) }
        'bool' { return $(if ($Value) { '$true' } else { '$false' }) }
        'list' { return '@(' + (@(ConvertTo-List $Value | ForEach-Object { & $quote $_ }) -join ', ') + ')' }
    }
    & $quote $Value
}

# A value for the log of changes
function Format-Shown($Def, $Value) {
    if ($null -eq $Value) { return '-' }
    switch ($Def.Type) {
        'bool' { return $(if ($Value) { 'да' } else { 'нет' }) }
        'list' { return '[' + ((ConvertTo-List $Value) -join ', ') + ']' }
    }
    "$Value"
}

# New script text with the values set: @{ Text; Error; Changes }. Only the nodes of changed values are
# replaced; the new text must parse and give back exactly the new values. Unchanged values keep
# their text as it is (a save without changes gives the same text)
function Set-SettingValues([string]$Text, $Defs, $Values) {
    $Defs = @($Defs)
    $Values = @($Values)
    $fail = { param($why) @{ Text = $null; Error = $why; Changes = @() } }
    $parsed = Get-ScriptAst $Text
    if ($parsed.Errors.Count) { return & $fail "в файле ошибка разбора (строка $($parsed.Errors[0].Extent.StartLineNumber)), правка отменена" }
    $edits = @()
    $changes = @()
    for ($i = 0; $i -lt $Defs.Count; $i++) {
        $d = $Defs[$i]
        $v = $Values[$i]
        $problem = Test-SettingValue $d $v
        if ($problem) { return & $fail $problem }
        $node = Find-SettingNode $parsed.Ast $d
        $old = Get-NodeValue $node $d
        if ($null -eq $old) { return & $fail "«$($d.Label)»: не найдено в файле" }   # or holds something else
        if (Test-SameValue $d $old $v) { continue }
        $edits += @{ Start = $node.Extent.StartOffset; End = $node.Extent.EndOffset; Text = (Format-SettingValue $d $v) }
        $changes += "$($d.Label): $(Format-Shown $d $old) -> $(Format-Shown $d $v)"
    }
    if (-not $edits.Count) { return @{ Text = $Text; Error = $null; Changes = @() } }
    $new = $Text
    foreach ($e in @($edits | Sort-Object { $_.Start } -Descending)) {
        $new = $new.Substring(0, $e.Start) + $e.Text + $new.Substring($e.End)
    }
    $check = Get-ScriptAst $new
    if ($check.Errors.Count) { return & $fail "после правки файл не разбирается: $($check.Errors[0].Message)" }
    $back = @(Get-SettingValues $new $Defs)
    for ($i = 0; $i -lt $Defs.Count; $i++) {
        if (-not (Test-SameValue $Defs[$i] $back[$i] $Values[$i])) { return & $fail "«$($Defs[$i].Label)»: после правки читается другое значение" }
    }
    @{ Text = $new; Error = $null; Changes = $changes }
}

# Text and encoding of a script, so that it is written back the same way (UTF-8 with or without BOM,
# UTF-16, ANSI)
function Read-ScriptFile([string]$Path) {
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        return @{ Text = (New-Object Text.UTF8Encoding $false).GetString($bytes, 3, $bytes.Length - 3); Encoding = (New-Object Text.UTF8Encoding $true) }
    }
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        return @{ Text = [Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2); Encoding = [Text.Encoding]::Unicode }
    }
    try {
        $strict = New-Object Text.UTF8Encoding $false, $true
        return @{ Text = $strict.GetString($bytes); Encoding = (New-Object Text.UTF8Encoding $false) }
    } catch {
        return @{ Text = [Text.Encoding]::Default.GetString($bytes); Encoding = [Text.Encoding]::Default }
    }
}

function Save-ScriptFile([string]$Path, [string]$Text, $Encoding) {
    Copy-Item -LiteralPath $Path -Destination "$Path.bak" -Force
    [IO.File]::WriteAllText($Path, $Text, $Encoding)
}

# The file a setting lives in: its own File (in the scripts folder), else the file of the window
function Get-DefPath($Def, [string]$Path) {
    $Path
}

# Values of settings that may live in several files: one per definition ($null: not found)
function Read-SettingsFrom([string]$Path, $Defs) {
    $Defs = @($Defs)
    $values = New-Object object[] $Defs.Count
    $groups = [ordered]@{}
    for ($i = 0; $i -lt $Defs.Count; $i++) {
        if ($Defs[$i].Special -eq 'AutoStart') { $values[$i] = [bool](Get-AutoStart); continue }
        $p = Get-DefPath $Defs[$i] $Path
        if (-not $groups.Contains($p)) { $groups[$p] = New-Object System.Collections.Generic.List[int] }
        $groups[$p].Add($i)
    }
    foreach ($p in @($groups.Keys)) {
        if (-not [IO.File]::Exists($p)) { continue }
        $idx = $groups[$p]
        $got = @(Get-SettingValues (Read-ScriptFile $p).Text @($idx | ForEach-Object { $Defs[$_] }))
        for ($k = 0; $k -lt $idx.Count; $k++) { $values[$idx[$k]] = $got[$k] }
    }
    , $values
}

# Saves settings that may live in several files: @{ Error; Changes; Files }. Nothing is written
# unless every file takes its values
function Save-SettingsTo([string]$Path, $Defs, $Values) {
    $Defs = @($Defs)
    $Values = @($Values)
    $groups = [ordered]@{}
    $auto = $null
    for ($i = 0; $i -lt $Defs.Count; $i++) {
        if ($Defs[$i].Special -eq 'AutoStart') { $auto = [bool]$Values[$i]; continue }
        $p = Get-DefPath $Defs[$i] $Path
        if (-not $groups.Contains($p)) { $groups[$p] = New-Object System.Collections.Generic.List[int] }
        $groups[$p].Add($i)
    }
    $done = @()
    foreach ($p in @($groups.Keys)) {
        $idx = $groups[$p]
        $file = Read-ScriptFile $p
        $res = Set-SettingValues $file.Text @($idx | ForEach-Object { $Defs[$_] }) @($idx | ForEach-Object { , $Values[$_] })
        if ($res.Error) { return @{ Error = "$(Split-Path $p -Leaf): $($res.Error)"; Changes = @(); Files = @() } }
        if (@($res.Changes).Count) { $done += , @{ Path = $p; Text = $res.Text; Encoding = $file.Encoding; Changes = @($res.Changes) } }
    }
    $changes = @(); $files = @()
    foreach ($d in $done) {
        Save-ScriptFile $d.Path $d.Text $d.Encoding
        Write-TrayLog "Настройки ($(Split-Path $d.Path -Leaf)): $(@($d.Changes) -join '; ')"
        $changes += $d.Changes
        $files += $d.Path
    }
    if ($null -ne $auto -and $auto -ne [bool](Get-AutoStart)) {
        Set-AutoStart $auto
        $changes += "Запускать вместе с Windows: $(if ($auto) { 'да' } else { 'нет' })"
    }
    @{ Error = $null; Changes = $changes; Files = $files }
}

# The version of a script: $Version = '...', or "version ..." in its first line; $null if none
function Get-FileVersion([string]$Path) {
    try {
        $text = (Read-ScriptFile $Path).Text
        $v = @(Get-SettingValues $text @(@{ Var = 'Version'; Type = 'text' }))[0]
        if ($v) { return $v }
        $first = ($text -split "`r?`n", 2)[0]
        if ($first -match 'version\s+([0-9][0-9.\-]*[0-9])') { return $Matches[1] }
    } catch { }
    $null
}

# What every module does, for its "?" in "Об утилите"
$ModuleInfo = [ordered]@{
    AutoMode = @{ Name = 'G-Helper Auto Mode'; Help = 'Сам переключает режим G-Helper и яркость экрана, когда меняется питание (зарядка или батарея) или включается энергосбережение Windows. Что ставить в каждом случае, выбирается в настройках. Работает в фоне своей задачей Планировщика, включается и настраивается из меню.' }
    BluetoothHelper = @{ Name = 'Bluetooth Helper'; Help = 'Встроенный Bluetooth не даёт ноутбуку глубоко уснуть и тратит батарею во сне, пока к нему подключены телефон или наушники. Модуль выключает Bluetooth, когда гаснет экран, и включает обратно, когда экран включается. По умолчанию только на батарее. Если Bluetooth пропал (сбой адаптера) и не вернулся за минуту, поднимает его без перезагрузки; то же вручную - «Поднять Bluetooth» в меню.' }
    Cleanup     = @{ Name = 'Очистка мусора'; Help = 'Удаляет временные файлы Windows, распакованные установщики драйверов AMD и NVIDIA, кэш оптимизации доставки и другое — что именно, выбирается в настройках. Запускается из меню; там же можно посчитать, сколько места освободится.' }
    Reports     = @{ Name = 'Отчёты'; Help = 'Собирает в общий лог утилиты важные события Windows: сбои и синие экраны, ошибки железа, диска, USB, Bluetooth и Wi-Fi, сон, гибернацию и питание, обновления Windows и драйверов, падения программ. Добавляет их раз в час и при открытии лога.' }
    CopilotAutoDelete = @{ Name = 'Copilot Auto Delete'; Help = 'Удаляет приложение Copilot, которое Windows ставит заново сама. Проверяет при входе в Windows и затем каждые несколько часов (период — в настройках); если что-то удалило, показывает уведомление.' }
}

# What is wrong with Common\Common.ps1 (missing, of another version than the utility), '' if nothing
function Get-CommonProblem {
    if (-not [IO.File]::Exists($CommonFile)) { return 'Нет файла Common\Common.ps1: модули без него не работают. Скопируйте в папку утилиты все файлы из архива.' }
    $v = Get-FileVersion $CommonFile
    if ($v -ne $Version) { return "Common\Common.ps1 версии $v, а утилита - ${Version}: модули не запустятся. Скопируйте в папку утилиты все файлы из архива." }
    ''
}

# "Об утилите": @{ Heading; Text; Rows }. One version for the whole utility; a row with a "?" for every
# module (a missing file or settings.psd1 is said in its row); script files that do not belong where
# they lie
function Get-AboutInfo {
    $lines = @("Папка: $Dir", "Настройки: $TraySettingsFile$(if (-not [IO.File]::Exists($TraySettingsFile)) { ' (нет файла)' })", "Лог: $LogFile")
    $rows = @()
    foreach ($id in $Modules.Keys) {
        $p = Get-ModuleFile $id
        $info = $ModuleInfo[$id]
        $text = $info.Name
        if (-not [IO.File]::Exists($p)) { $text += " — нет файла $($Modules[$id])\$($Modules[$id]).ps1" }
        $rows += @{ Text = $text; HelpTitle = $info.Name; Help = $info.Help }
    }
    $other = @(Get-StrayFiles)
    $tail = ''
    if ($other.Count) { $tail = (@('Лишние файлы скриптов (утилита их не использует, можно удалить):') + @($other | ForEach-Object { "• $_" })) -join "`r`n" }
    $oldSettings = @(Get-OldSettingsFiles)
    if ($oldSettings.Count) {
        $t = (@('Старые файлы настроек (все настройки теперь в settings.psd1 в папке утилиты; эти можно удалить):') + @($oldSettings | ForEach-Object { "• $_" })) -join "`r`n"
        $tail = if ($tail) { "$tail`r`n`r`n$t" } else { $t }
    }
    $bad = Get-CommonProblem
    if ($bad) { $tail = if ($tail) { "$bad`r`n`r`n$tail" } else { $bad } }
    @{ Heading = "$AppName, версия $Version"; Text = ($lines -join "`r`n"); Rows = $rows; Tail = $tail }
}

# Script files that are not where the utility looks: in the main folder anything but its own file, in a
# module folder anything but its script (.bak copies are fine)
function Get-StrayFiles {
    $known = @{ $Dir = @(Split-Path $TrayPath -Leaf); (Split-Path $CommonFile) = @('Common.ps1') }
    foreach ($id in $Modules.Keys) { $known[(Get-ModuleDir $id)] = @("$($Modules[$id]).ps1") }
    foreach ($folder in @($known.Keys)) {
        if (-not [IO.Directory]::Exists($folder)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $folder -Filter '*.ps1*' -File -ErrorAction SilentlyContinue)) {
            if ($known[$folder] -contains $f.Name -or $f.Name -like '*.bak') { continue }
            if ($folder -eq $Dir) { $f.Name } else { "$(Split-Path $folder -Leaf)\$($f.Name)" }
        }
    }
}

# ---------- junk cleanup ----------

# What Clean-Junk.ps1 will clean with its current settings: the labels of the items turned on, or
# $null if its file or settings can not be read
function Get-CleanChoice([string]$Path) {
    if (-not [IO.File]::Exists($Path)) { return $null }
    $defs = Get-ValueDefs $SettingDefs.Cleanup
    $v = Read-SettingsFrom $Path $defs
    if ($null -eq $v[0]) { return $null }
    $on = @(for ($i = 1; $i -lt $defs.Count; $i++) { if ($v[$i]) { $defs[$i].Label } })
    @{ MinAge = [int]$v[0]; Items = $on }
}

function Format-CleanConfirm($Choice) {
    if (-not $Choice.Items.Count) { return $null }
    "Удалить мусор с диска C:?`n`n" + (@($Choice.Items | ForEach-Object { "  - $_" }) -join "`n") +
        "`n`nФайлы моложе $($Choice.MinAge) ч и открытые в программах останутся."
}

# ---------- tasks and processes ----------

# 8.3 names: a task started through conhost gets the 8.3 path (conhost may lose the quotes of a path
# with spaces, Windows Terminal issue #1090), so its command line shows EXPLOR~1.PS1, not the name
function Get-ShortPath([string]$Path) {
    try { (New-Object -ComObject Scripting.FileSystemObject).GetFile($Path).ShortPath } catch { $null }
}

function Get-ShortName([string]$Path) {
    if ($script:ShortNames.ContainsKey($Path)) { return $script:ShortNames[$Path] }
    $short = Get-ShortPath $Path
    if (-not $short) { return $null }
    $name = Split-Path $short -Leaf
    $script:ShortNames[$Path] = $name
    $name
}

# Command line of a task action: conhost.exe runs a hidden powershell.exe with the script. -Headless:
# conhost --headless, with no console window at all (2026-12-17: a periodic check, started over a
# game, flashed a black window for half a second before -WindowStyle Hidden hid it)
function New-TaskArgument([string]$Path, [string]$ShortPath, [string]$Extra, [switch]$Headless) {
    $file = if ($ShortPath -and $ShortPath -notmatch '\s') { $ShortPath } else { "`"$Path`"" }
    $arg = "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File $file"
    if ($Headless) { $arg = "--headless $arg" }
    if ($Extra) { $arg += " $Extra" }
    $arg
}

# The period of a periodic script, in hours, from its settings.psd1 (its default if unreadable)
function Get-TaskHours($S) {
    try {
        $def = @(Get-ValueDefs $SettingDefs[$S.Id] | Where-Object { $_.Path -eq $S.HoursPath })[0]
        $v = (Read-SettingsFrom (Get-ModuleSettingsFile $S.Id) @($def))[0]
        if ($v -is [int] -and $v -ge $def.Min -and $v -le $def.Max) { return $v }
    } catch { }
    [int]$S.DefaultHours
}

# The task of a script: at logon, or (Periodic) at logon and then every $Hours while the computer is on
function Register-TaskFor($S, [switch]$Disabled) {
    $hours = if ($S.Periodic) { Get-TaskHours $S } else { 0 }
    Register-ScriptTask $S.Task (Get-ScriptPath $S) '' $S.RunLevel -AtLogon -EveryHours $hours
    if ($Disabled) { Disable-ScheduledTask -TaskName $S.Task | Out-Null }
}

function Register-ScriptTask([string]$Name, [string]$Path, [string]$Extra, [string]$RunLevel, [switch]$AtLogon, [int]$DelaySeconds, [int]$EveryHours) {
    $action = New-ScheduledTaskAction -Execute "$env:windir\System32\conhost.exe" -Argument (New-TaskArgument $Path (Get-ShortPath $Path) $Extra -Headless:($EveryHours -gt 0))
    $me = Get-CurrentUser
    $principal = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel $RunLevel
    $common = @{ AllowStartIfOnBatteries = $true; DontStopIfGoingOnBatteries = $true; MultipleInstances = 'IgnoreNew'; Priority = 5 }
    if ($AtLogon -and $EveryHours -gt 0) {
        # one check at logon, then every $EveryHours for as long as the computer is on (no end); a check
        # missed in sleep runs after waking; a check never takes long
        $set = New-ScheduledTaskSettingsSet @common -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 30)
        $trigger = New-ScheduledTaskTrigger -AtLogOn -User $me
        $trigger.Delay = 'PT1M'
        $trigger.Repetition = (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Hours $EveryHours)).Repetition
        Register-ScheduledTask -TaskName $Name -Action $action -Trigger $trigger -Principal $principal -Settings $set -Force | Out-Null
    } elseif ($AtLogon) {
        $set = New-ScheduledTaskSettingsSet @common -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
        $trigger = New-ScheduledTaskTrigger -AtLogOn -User $me
        if ($DelaySeconds) { $trigger.Delay = "PT$($DelaySeconds)S" }
        Register-ScheduledTask -TaskName $Name -Action $action -Trigger $trigger -Principal $principal -Settings $set -Force | Out-Null
    } else {
        $set = New-ScheduledTaskSettingsSet @common -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
        Register-ScheduledTask -TaskName $Name -Action $action -Principal $principal -Settings $set -Force | Out-Null
    }
}

# PowerShell processes with their command lines. With the tray's helper loaded the command lines are
# read directly (well under 1 ms a process); otherwise through WMI (~0.2 s)
function Get-PowerShellProcesses {
    if ('LaptopHelper.Native' -as [type] -and -not $script:NativeFailed) {
        $list = New-Object System.Collections.Generic.List[object]
        foreach ($id in [LaptopHelper.Native]::PowerShellPids()) {
            $list.Add([pscustomobject]@{ ProcessId = $id; CommandLine = [LaptopHelper.Native]::CommandLine($id) })
        }
        # the tray is a powershell.exe itself: its own command line must be readable
        if (@($list | Where-Object { $_.ProcessId -eq $PID -and $_.CommandLine }).Count) { return $list.ToArray() }
        $script:NativeFailed = $true
        Write-TrayLog 'Командные строки процессов не читаются напрямую: дальше через WMI (меню открывается медленнее)'
    }
    @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue)
}
$NativeFailed = $false

# A task's name and state (Ready, Running, Disabled...), $null if there is no such task. Through the
# Task Scheduler's COM interface: a few ms, while Get-ScheduledTask takes ~0.2 s a call. Falls back to
# Get-ScheduledTask if COM fails (then tries COM again after a minute)
$TaskFolder = $null
$TaskComRetryAt = [DateTime]::MinValue
$TaskStates = @{ 0 = 'Unknown'; 1 = 'Disabled'; 2 = 'Queued'; 3 = 'Ready'; 4 = 'Running' }
function Get-TaskInfo([string]$Name) {
    if (-not $script:TaskFolder -and (Get-Date) -ge $script:TaskComRetryAt) {
        try {
            $service = New-Object -ComObject Schedule.Service
            $service.Connect()
            $script:TaskFolder = $service.GetFolder('\')
        } catch { $script:TaskComRetryAt = (Get-Date).AddMinutes(1) }
    }
    if ($script:TaskFolder) {
        try {
            $t = $script:TaskFolder.GetTask($Name)
            $last = $null
            try { if ($t.LastRunTime -and ([DateTime]$t.LastRunTime).Year -gt 2000) { $last = [DateTime]$t.LastRunTime } } catch { }
            return [pscustomobject]@{ TaskName = $Name; State = $TaskStates[[int]$t.State]; LastRun = $last }
        } catch {
            $e = $_.Exception
            while ($e.InnerException) { $e = $e.InnerException }
            if ($e.HResult -eq -2147024894) { return $null }   # 0x80070002: no such task
            $script:TaskFolder = $null                       # the connection broke: connect again next time
        }
    }
    Get-ScheduledTask -TaskName $Name -TaskPath '\' -ErrorAction SilentlyContinue
}

# Regex for the command line of a script's PowerShell: its name or 8.3 name as a whole path element
function Get-CommandLinePattern([string]$File, [string]$ShortName) {
    $names = @([regex]::Escape($File))
    if ($ShortName -and $ShortName -ne $File) { $names += [regex]::Escape($ShortName) }
    '(?i)(^|[\\/"''\s])(' + ($names -join '|') + ')(["''\s]|$)'
}

function Select-ScriptProcesses($S, $Processes, [string]$ShortName) {
    $pattern = Get-CommandLinePattern $S.File $ShortName
    @(@($Processes) | Where-Object { $_ -and "$($_.CommandLine)" -match $pattern -and -not ($S.Exclude -and "$($_.CommandLine)" -match $S.Exclude) })
}

# The file of a script: in its module folder
function Get-ScriptPath($S) { if ($S.Id -and $Modules.Contains($S.Id)) { Get-ModuleFile $S.Id } else { Join-Path $Dir $S.File } }

function Get-ScriptProcesses($S) { Select-ScriptProcesses $S (Get-PowerShellProcesses) (Get-ShortName (Get-ScriptPath $S)) }

# 'missing' (no task), 'running', 'disabled' or 'stopped'. Running: its process is there, or its task
# runs (a task through conhost runs exactly as long as its script)
function Get-ScriptState($Task, [bool]$Running) {
    if (-not $Task) { return 'missing' }
    if ($Running -or "$($Task.State)" -eq 'Running') { return 'running' }
    if ("$($Task.State)" -eq 'Disabled') { return 'disabled' }
    'stopped'
}

# State of every script: @{ Id = state }, with one process listing and one task query, asked now
# (it waits for Windows: the menu and the timer use Start-StateRefresh)
function Get-AllStates {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $procs = Get-PowerShellProcesses
    $procsMs = $clock.ElapsedMilliseconds
    $tasks = @{}
    foreach ($one in $Scripts) { $tasks[$one.Task] = Get-TaskInfo $one.Task }
    Save-States $procs $tasks $procsMs ($clock.ElapsedMilliseconds - $procsMs)
    $global:StateCache.States
}

# The last known states: @{ States; Tasks; ProcsMs; TasksMs }. The menu is built from them at once
# (2026-12-22: asking Windows on every opening took up to 601 ms); Start-StateRefresh asks again in
# the background. $StateTurn: a background answer older than a newer reading is thrown away.
# $global: - timers and clicks use them
$global:StateCache = $null
$global:StateTurn = 0
$global:StateJob = $null
function Save-States($Processes, $Tasks, [int]$ProcsMs, [int]$TasksMs) {
    $global:StateTurn++
    $global:StateCache = @{ States = (ConvertTo-States $Processes $Tasks); Tasks = $Tasks; ProcsMs = $ProcsMs; TasksMs = $TasksMs }
}

# Runs in a runspace of its own (another thread): the processes and the tasks, nothing of the
# utility's functions is there. $Native: the type LaptopHelper.Native, $null - through WMI
$StateCollector = {
    param($Native, [int]$Self, [string[]]$Names)
    $ErrorActionPreference = 'Stop'
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $procs = $null
    if ($Native) {
        $procs = @(foreach ($id in $Native::PowerShellPids()) { [pscustomobject]@{ ProcessId = $id; CommandLine = $Native::CommandLine($id) } })
        if (-not @($procs | Where-Object { $_.ProcessId -eq $Self -and $_.CommandLine }).Count) { $procs = $null }
    }
    if ($null -eq $procs) { $procs = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" | Select-Object ProcessId, CommandLine) }
    $procsMs = $clock.ElapsedMilliseconds
    $words = @{ 0 = 'Unknown'; 1 = 'Disabled'; 2 = 'Queued'; 3 = 'Ready'; 4 = 'Running' }
    $service = New-Object -ComObject Schedule.Service
    $service.Connect()
    $folder = $service.GetFolder('\')
    $tasks = @{}
    foreach ($name in $Names) {
        try {
            $t = $folder.GetTask($name)
            $last = $null
            try { if ($t.LastRunTime -and ([DateTime]$t.LastRunTime).Year -gt 2000) { $last = [DateTime]$t.LastRunTime } } catch { }
            $tasks[$name] = [pscustomobject]@{ TaskName = $name; State = $words[[int]$t.State]; LastRun = $last }
        } catch {
            $e = $_.Exception
            while ($e.InnerException) { $e = $e.InnerException }
            if ($e.HResult -ne -2147024894) { throw }   # 0x80070002: no such task
            $tasks[$name] = $null
        }
    }
    @{ Processes = $procs; Tasks = $tasks; ProcsMs = $procsMs; TasksMs = $clock.ElapsedMilliseconds - $procsMs }
}

# Asks for the states in the background; Watch-StateRefresh (the timer $StateWatch) takes the answer
function Start-StateRefresh {
    $job = $global:StateJob
    if ($job -and $job.Clock.Elapsed.TotalSeconds -lt 60 -and $job.Turn -eq $global:StateTurn) { return }
    if ($job) { try { [void]$job.Shell.BeginStop($null, $null) } catch { } }   # hung or too old: left alone, a new one
    $global:StateJob = $null
    $native = if ($script:NativeFailed) { $null } else { 'LaptopHelper.Native' -as [type] }
    $shell = [powershell]::Create()
    [void]$shell.AddScript($StateCollector.ToString()).AddArgument($native).AddArgument($PID).AddArgument([string[]]@($Scripts | ForEach-Object { $_.Task }))
    $global:StateJob = @{ Shell = $shell; Async = $shell.BeginInvoke(); Turn = $global:StateTurn; Clock = [Diagnostics.Stopwatch]::StartNew() }
    $StateWatch.Start()
}

function Watch-StateRefresh {
    $job = $global:StateJob
    if (-not $job) { $StateWatch.Stop(); return }
    if (-not $job.Async.IsCompleted) { return }
    $global:StateJob = $null
    $StateWatch.Stop()
    $r = $null; $err = $null
    try { $r = @($job.Shell.EndInvoke($job.Async))[0] } catch { $err = $_ }
    $job.Shell.Dispose()
    if ($job.Turn -ne $global:StateTurn) { return }   # read again meanwhile (an action from the menu)
    if ($r) { Save-States $r.Processes $r.Tasks $r.ProcsMs $r.TasksMs } else { [void](Get-AllStates) }   # failed: here, as before
    Update-Status -Known
    Update-OpenMenu
    if ($err) { throw "состояния модулей в фоне не получены: $err" }   # logged once by Invoke-Quietly
}

function ConvertTo-States($procs, $Tasks) {
    $states = @{}
    foreach ($one in $Scripts) {
        $task = $Tasks[$one.Task]
        $running = @(Select-ScriptProcesses $one $procs (Get-ShortName (Get-ScriptPath $one))).Count -gt 0
        $state = Get-ScriptState $task $running
        if ($one.Periodic -and $state -eq 'stopped') { $state = 'idle' }   # not a problem: it runs only for its checks
        $states[$one.Id] = $state
    }
    $states
}

function Stop-Script($S) {
    Stop-ScheduledTask -TaskName $S.Task -ErrorAction SilentlyContinue
    # through conhost, stopping the task ends only conhost: the script's own process is ended here
    $ids = @(Get-ScriptProcesses $S | ForEach-Object { [int]$_.ProcessId })
    foreach ($id in $ids) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
    if ($ids.Count) { Wait-Process -Id $ids -Timeout 5 -ErrorAction SilentlyContinue }
}

function Wait-TaskNotRunning([string]$Name, [int]$Seconds) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ("$((Get-TaskInfo $Name).State)" -eq 'Running' -and (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 250
    }
}

function Start-Script($S) { Start-ScheduledTask -TaskName $S.Task }

# The old copy must be gone first: it holds the script's mutex, and a new copy would exit at once
function Restart-Script($S) {
    Stop-Script $S
    Wait-TaskNotRunning $S.Task 5
    Start-Script $S
}

function Enable-Script($S) {
    Enable-ScheduledTask -TaskName $S.Task | Out-Null
    Start-Script $S
}

function Disable-Script($S) {
    Disable-ScheduledTask -TaskName $S.Task | Out-Null
    Stop-Script $S
}

# -Disabled: the task is created turned off and not started (turned on later: "Включить и запустить")
function Install-Script($S, [switch]$Disabled) {
    Register-TaskFor $S -Disabled:$Disabled
    if ($Disabled) { return }
    Start-Script $S
}

function Remove-Script($S) {
    Stop-Script $S
    Unregister-ScheduledTask -TaskName $S.Task -Confirm:$false
}

# The last line of the one log with this tag ("[G-Helper Auto Mode]"), from its last 256 KB; $null if none
# The end of the log as lines. Build-Menu reads it once per build (2026-12-09: each module read and
# split up to 256 KB of the log on its own, the menu got slower as the log grew, up to 831 ms)
function Get-LogTailLines {
    try {
        $fs = [IO.File]::Open($LogFile, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            $n = [int][Math]::Min($fs.Length, 262144)
            if ($n -le 0) { return ,@() }
            [void]$fs.Seek(-$n, [IO.SeekOrigin]::End)
            $buf = New-Object byte[] $n
            $read = $fs.Read($buf, 0, $n)
            return ,([Text.Encoding]::UTF8.GetString($buf, 0, $read) -split "`r?`n")
        } finally { $fs.Dispose() }
    } catch { }
    ,@()
}

# The last log line with the tag; from $Lines (Get-LogTailLines) when given, else from the log
function Get-LastTagged([string]$Tag, $Lines = $null) {
    $mark = "  [$Tag] "
    if ($null -ne $Lines) {
        for ($i = $Lines.Count - 1; $i -ge 0; $i--) { if ($Lines[$i].Contains($mark)) { return $Lines[$i] } }
        return $null
    }
    try {
        $fs = [IO.File]::Open($LogFile, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            $n = [int][Math]::Min($fs.Length, 262144)
            if ($n -le 0) { return $null }
            [void]$fs.Seek(-$n, [IO.SeekOrigin]::End)
            $buf = New-Object byte[] $n
            $read = $fs.Read($buf, 0, $n)
            $lines = @([Text.Encoding]::UTF8.GetString($buf, 0, $read) -split "`r?`n" | Where-Object { $_.Contains($mark) })
            if ($lines.Count) { return $lines[-1] }
        } finally { $fs.Dispose() }
    } catch { }
    $null
}

# A log line as a short menu text: "Последняя запись: 05.12 16:05 - <text>" (cut to fit the menu)
function Format-LastEntry([string]$Line) {
    if ("$Line" -notmatch '^\d{4}-(\d{2})-(\d{2}) (\d{2}:\d{2}):\d{2}  \[[^\]]+\] (.*)$') { return $null }
    $text = $Matches[4]
    if ($text.Length -gt 70) { $text = $text.Substring(0, 69) + '…' }
    "Последняя запись: $($Matches[2]).$($Matches[1]) $($Matches[3]) - $text"
}

function Read-LogTail([string]$Path, [int]$Count) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    @(Get-Content -LiteralPath $Path -Tail $Count -Encoding UTF8 -ErrorAction SilentlyContinue)
}

# ---------- the one log (Отчёты) ----------

# Reports.ps1 runs as a process of its own (2026-12-19.7), hidden, with the admin rights of the
# utility: reading the event logs takes seconds (the first time 5-15 s), and in this process it froze
# the menu and every window for that time; a click handled meanwhile even ran inside Reports.ps1 and
# broke the menu (19.5). The utility only starts it and looks every 0.5 s whether it has finished
# (Watch-ReportUpdate). $global: - the timers and clicks use them
$global:ReportProc = $null       # the running Reports.ps1, $null when none
$global:ReportError = $null      # what went wrong in the last run, $null if fine
$global:ReportWindows = New-Object System.Collections.Generic.List[object]   # open log windows: @{ Box; Note }

# Starts Reports.ps1 unless it runs already. $true if started or running
function Start-ReportUpdate {
    if ($global:ReportProc -and -not $global:ReportProc.HasExited) { return $true }
    $path = Get-ModuleFile 'Reports'
    if (-not [IO.File]::Exists($path)) { $global:ReportError = "Нет файла ${path}: он добавляет события Windows в лог."; Complete-ReportUpdate; return $false }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
    # -Command, not -File: the error text then comes in UTF-8 (by default in the OEM code page: Cyrillic broken)
    $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -Command `"[Console]::OutputEncoding = [Text.Encoding]::UTF8; & '$($path -replace "'", "''")'`""
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardError = $true   # the text of an error; small, read after the end
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $global:ReportProc = [System.Diagnostics.Process]::Start($psi)
    $true
}

function Test-ReportRunning { [bool]($global:ReportProc -and -not $global:ReportProc.HasExited) }

# Called by the timer: when Reports.ps1 has ended, its error (if any) goes into the log and what waits
# for it runs
function Watch-ReportUpdate {
    $p = $global:ReportProc
    if (-not $p -or -not $p.HasExited) { return }
    $global:ReportProc = $null
    $err = $null
    try { $err = $p.StandardError.ReadToEnd().Trim() } catch { }
    if ($p.ExitCode -ne 0 -or $err) {
        $err = "$err" -replace "\x1b\[[0-9;]*m", ''   # colour codes of the console
        $text = (@("$err" -split "`r?`n" | Where-Object { $_ -and $_ -notmatch '^\s*(\+|At |CategoryInfo|FullyQualifiedErrorId)' }) -join ' ').Trim()
        if (-not $text) { $text = "Reports.ps1 завершился с кодом $($p.ExitCode)" }
        $global:ReportError = $text
        Write-TrayLog "ОШИБКА сбора событий Windows: $text"
    } else { $global:ReportError = $null }
    $p.Dispose()
    Complete-ReportUpdate
}

# The open log windows show the log again with the new lines (closed ones are dropped)
function Complete-ReportUpdate {
    foreach ($w in $global:ReportWindows.ToArray()) {
        if ($w.Box.IsDisposed) { [void]$global:ReportWindows.Remove($w); continue }
        Invoke-Quietly { Set-ReportBox $w.Box; Set-ReportNote $w.Note }
    }
}

# Empties the log. Reports.state gets the time of the clearing: the events before it are not added
# again. The log keeps one line: when it was cleared
function Clear-ReportLog {
    if (-not [IO.Directory]::Exists($LogDir)) { [void](New-Item -ItemType Directory -Force -Path $LogDir) }
    [IO.File]::WriteAllText($ReportState, (Get-Date).ToUniversalTime().ToString('o', [Globalization.CultureInfo]::InvariantCulture))
    $line = '{0:yyyy-MM-dd HH:mm:ss}  [{1}] Лог очищен' -f (Get-Date), $LogTag
    $bytes = [byte[]](0xEF, 0xBB, 0xBF) + [Text.Encoding]::UTF8.GetBytes("$line`r`n")
    for ($i = 0; $i -lt 40; $i++) {   # the others may be writing: up to 2 s
        try {
            $fs = [IO.File]::Open($LogFile, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
            try { $fs.Write($bytes, 0, $bytes.Length) } finally { $fs.Dispose() }
            return
        } catch [IO.IOException] { Start-Sleep -Milliseconds 50 }
    }
    throw "лог занят другой программой, не очищен: $LogFile"
}

# The journals of Windows that Reports reads (Event Viewer): cleared only on request, with a warning
$WindowsLogs = @('System', 'Application', 'Microsoft-Windows-WLAN-AutoConfig/Operational')

# Clears the journals of Windows (wevtutil cl; the utility has admin rights). @{ Done; Failed }, both
# written to the log
function Clear-WindowsLogs {
    $done = @(); $failed = @()
    foreach ($name in $WindowsLogs) {
        $out = @(& wevtutil.exe cl $name 2>&1)
        if ($LASTEXITCODE -eq 0) { $done += $name } else { $failed += "$name ($((@($out) -join ' ').Trim()))" }
    }
    if ($done.Count) { Write-TrayLog "Журналы Windows очищены: $($done -join ', ')" }
    if ($failed.Count) { Write-TrayLog "ОШИБКА: журналы Windows не очищены: $($failed -join '; ')" }
    @{ Done = $done; Failed = $failed }
}

# ---------- start with Windows ----------

# $true if the tray starts at logon: its task ($Name: the task of the old utility at install) has an
# enabled trigger. Through COM when it is there
function Get-AutoStart([string]$Name = $TrayTask) {
    [void](Get-TaskInfo $Name)   # connects to the Task Scheduler's COM interface if it can
    if ($script:TaskFolder) {
        try {
            foreach ($t in $script:TaskFolder.GetTask($Name).Definition.Triggers) { if ($t.Enabled) { return $true } }
            return $false
        } catch { }
    }
    $task = Get-ScheduledTask -TaskName $Name -TaskPath '\' -ErrorAction SilentlyContinue
    if (-not $task) { return $false }
    @($task.Triggers | Where-Object { $_.Enabled }).Count -gt 0
}

# Turns the logon trigger on or off; the task itself stays (the tray can still be started by hand)
function Set-AutoStart([bool]$On) {
    $task = Get-ScheduledTask -TaskName $TrayTask -TaskPath '\'
    foreach ($t in @($task.Triggers)) { $t.Enabled = $On }
    Set-ScheduledTask -InputObject $task | Out-Null
    Write-TrayLog "Запуск вместе с Windows: $(if ($On) { 'включён' } else { 'выключен' })"
}

# ---------- install ----------

# Other copies of the tray: stopping the task ends their conhost, and they exit by themselves within
# 5 s (removing their icon); what is left after that (a copy started by hand) is ended
function Stop-TrayCopies {
    Stop-ScheduledTask -TaskName $TrayTask -ErrorAction SilentlyContinue
    $self = @{ File = Split-Path $TrayPath -Leaf; Exclude = '-Install|-Uninstall' }
    $ids = @(Select-ScriptProcesses $self (Get-PowerShellProcesses) (Get-ShortName $TrayPath) | Where-Object { [int]$_.ProcessId -ne $PID } | ForEach-Object { [int]$_.ProcessId })
    if (-not $ids.Count) { return }
    Wait-Process -Id $ids -Timeout 8 -ErrorAction SilentlyContinue
    foreach ($id in $ids) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
}

# $true once the tray wrote that it started after $Since
function Wait-TrayStarted([DateTime]$Since, [int]$Seconds) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    do {
        foreach ($line in Read-LogTail $LogFile 20) {
            if ("$line" -match '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\s+\[Утилита\] Запущена \(версия ' -and
                [DateTime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture) -ge $Since.AddSeconds(-1)) { return $true }
        }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    $false
}

function Write-NewTextFile([string]$Path, [string]$Text) {
    [IO.File]::WriteAllText($Path, ($Text -replace "`r?`n", "`r`n") + "`r`n", (New-Object Text.UTF8Encoding $true))
}

# settings.psd1 of this folder: made from the template if missing. Returns a note for the install
# output or ''
function Initialize-SettingsFile([string]$Path) {
    if ([IO.File]::Exists($Path)) { return '' }
    Write-NewTextFile $Path $SettingsTemplate
    'settings.psd1 создан'
}

# Every module: its script unblocked. Returns lines for the output
function Install-Modules {
    $out = @()
    foreach ($id in $Modules.Keys) {
        $target = Get-ModuleFile $id
        if (-not [IO.File]::Exists($target)) { $out += "  $($Modules[$id])\$($Modules[$id]).ps1: НЕТ ФАЙЛА - распакуйте архив в $Dir целиком"; continue }
        Unblock-File -LiteralPath $target
        $v = Get-FileVersion $target
        $out += "  $($Modules[$id])\$($Modules[$id]).ps1$(if ($v) { " $v" })"
    }
    $out
}

# Every task of a script points to its file now (kept as it was: off stays off); the ones running
# before ($Running) are started again
function Update-ScriptTasks($Running) {
    foreach ($s in $Scripts) {
        $task = Get-ScheduledTask -TaskName $s.Task -TaskPath '\' -ErrorAction SilentlyContinue
        if (-not $task) { continue }
        $path = Get-ScriptPath $s
        if (-not [IO.File]::Exists($path)) { Write-Host "  задача «$($s.Task)»: нет файла $path, задача не тронута" -ForegroundColor Yellow; continue }
        $off = "$($task.State)" -eq 'Disabled'
        Register-TaskFor $s -Disabled:$off
        if ($off) { Write-Host "  задача «$($s.Task)» -> $path (выключена, как и была)" }
        else {
            Write-Host "  задача «$($s.Task)» -> $path"
            if (@($Running | Where-Object { $_.Id -eq $s.Id }).Count) { Start-ScheduledTask -TaskName $s.Task; Write-Host "  $($s.Name) перезапущен" }
        }
    }
}

# Modules renamed on 28.12.2026. The old task would go on running the old script beside the new one:
# removed, the new one registered and on or off as the old one was; the section of settings.psd1 renamed
# with its values; the old script removed. Nothing old - nothing done
$RenamedModules = @(
    @{ Name = 'G-Helper Energy Saver'; Task = 'GHelper EnergySaver'; Dir = 'GHelper-EnergySaver'; Id = 'EnergySaver'; NewId = 'AutoMode' }
    @{ Name = 'Bluetooth Sleep'; Task = 'Bluetooth Sleep'; Dir = 'Bluetooth-Sleep'; Id = 'BluetoothSleep'; NewId = 'BluetoothHelper' }
    @{ Name = 'Copilot Blocker'; Task = 'Copilot Blocker'; Dir = 'Copilot-Blocker'; Id = 'CopilotBlocker'; NewId = 'CopilotAutoDelete' }
)

# The sections of all of them first, then what is missing: else a new section with the defaults would come
# before the old one gets its name
function Rename-SettingSections {
    $file = Read-ScriptFile $TraySettingsFile
    $text = $file.Text
    foreach ($m in $RenamedModules) {
        if ($text -notmatch "(?m)^\s*$($m.Id)\s*=" -or $text -match "(?m)^\s*$($m.NewId)\s*=") { continue }
        $text = $text -replace "(?m)^(\s*)$($m.Id)(\s*=)", "`$1$($m.NewId)`$2" -replace "(?m)^(\s*#.*)$([regex]::Escape($m.Name))", "`$1$((Find-Script $m.NewId).Name)"
    }
    if ($text -ceq $file.Text -or (Get-ScriptAst $text).Errors.Count) { return }
    Save-ScriptFile $TraySettingsFile $text $file.Encoding
    [void]@(Add-MissingSettings $TraySettingsFile $SettingsTemplate)
}

function Move-RenamedModules {
    try { Rename-SettingSections } catch { Write-Host "  настройки переименованных модулей не перенесены: $_" -ForegroundColor Yellow }
    foreach ($m in $RenamedModules) {
        $oldDir = Join-Path $Dir $m.Dir
        $oldFile = Join-Path $oldDir "$($m.Dir).ps1"
        $new = Find-Script $m.NewId
        $task = Get-ScheduledTask -TaskName $m.Task -TaskPath '\' -ErrorAction SilentlyContinue
        if ($task) {
            $off = "$($task.State)" -eq 'Disabled'
            Stop-ScheduledTask -TaskName $m.Task -ErrorAction SilentlyContinue
            $ids = @(Select-ScriptProcesses @{ File = "$($m.Dir).ps1" } (Get-PowerShellProcesses) (Get-ShortName $oldFile) | ForEach-Object { [int]$_.ProcessId })
            foreach ($id in $ids) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
            if ($ids.Count) { Wait-Process -Id $ids -Timeout 5 -ErrorAction SilentlyContinue }
            Unregister-ScheduledTask -TaskName $m.Task -TaskPath '\' -Confirm:$false
        }
        try {   # .state: Bluetooth turned off by the old one at this moment, the new one turns it on
            $state = Join-Path $LogDir "$($m.Id).state"
            if ([IO.File]::Exists($state)) { Move-Item -LiteralPath $state -Destination (Join-Path $LogDir "$($m.NewId).state") -Force }
            [IO.File]::Delete((Join-Path $LogDir "$($m.Id).running"))
        } catch { }
        if ([IO.File]::Exists($oldFile)) {
            try {
                Remove-Item -LiteralPath $oldFile -Force
                if (-not @(Get-ChildItem -LiteralPath $oldDir -Force).Count) { Remove-Item -LiteralPath $oldDir -Force }
            } catch { Write-Host "  папку $oldDir можно удалить: модуль теперь в $($Modules[$m.NewId])" -ForegroundColor Yellow }
        }
        if (-not $task) { continue }
        if (-not (Get-ScheduledTask -TaskName $new.Task -TaskPath '\' -ErrorAction SilentlyContinue)) { Install-Script $new -Disabled:$off }
        Write-Host "  $($m.Name) теперь называется $($new.Name): задача и настройки перенесены$(if ($off) { ' (выключен, как и был)' })"
        Write-TrayLog "$($m.Name) теперь называется $($new.Name): задача и настройки перенесены"
    }
}

function Install-Tray {
    if (-not (Test-Elevated)) { throw 'нужны права администратора: откройте «Терминал (Администратор)» и выполните команду там' }
    Write-Host "Установка $AppName $Version в $Dir"
    Get-ChildItem -LiteralPath $Dir -Filter '*.ps1' -Recurse | Unblock-File

    # an update keeps "start with Windows" as it was chosen in the menu
    $autoOff = [bool](Get-ScheduledTask -TaskName $TrayTask -TaskPath '\' -ErrorAction SilentlyContinue) -and -not (Get-AutoStart $TrayTask)
    Stop-TrayCopies

    # the modules that run stop while their tasks are registered again, then start again
    $states = Get-AllStates
    $running = @($Scripts | Where-Object { $states[$_.Id] -eq 'running' })
    foreach ($s in $running) { Stop-Script $s; Wait-TaskNotRunning $s.Task 5 }

    Write-Host '  модули:'
    Install-Modules | ForEach-Object { Write-Host $_ }
    $bad = Get-CommonProblem
    if ($bad) { Write-Host "  ОШИБКА: $bad" -ForegroundColor Red; Write-TrayLog "ОШИБКА: $bad" }
    Write-Host "  settings.psd1: $(if (Initialize-SettingsFile $TraySettingsFile) { 'создан со значениями по умолчанию' } else { 'на месте' })"
    $old = @(Get-OldSettingsFiles)
    if ($old.Count) { Write-Host "  старые файлы настроек (утилита их больше не читает, можно удалить): $($old -join ', ')" -ForegroundColor Yellow }
    [void](New-Item -ItemType Directory -Force -Path $LogDir)
    Update-ScriptTasks $running
    Move-RenamedModules
    $stray = @(Get-StrayFiles)
    if ($stray.Count) { Write-Host "  лишние файлы скриптов (можно удалить): $($stray -join ', ')" -ForegroundColor Yellow }
    Write-TrayLog "Установлена версия $Version"

    Register-ScriptTask $TrayTask $TrayPath '' 'Highest' -AtLogon -DelaySeconds 10
    if ($autoOff) {
        Set-AutoStart $false
        Write-Host "  задача «$TrayTask»: утилита с правами администратора, запуск вместе с Windows выключен (включается в меню)"
    } else {
        Write-Host "  задача «$TrayTask»: утилита запускается при входе в Windows (через 10 с), с правами администратора"
    }
    $since = Get-Date
    Start-ScheduledTask -TaskName $TrayTask
    if (Wait-TrayStarted $since 20) {
        Write-Host 'Готово: утилита запущена. Значок - оранжевый круг с шестерёнкой у часов; если его не видно, нажмите ^ рядом с часами и перетащите его на панель задач.' -ForegroundColor Green
    } else {
        Write-Host "Утилита не написала о запуске за 20 с. Последние строки лога ($LogFile):" -ForegroundColor Red
        Read-LogTail $LogFile 5 | ForEach-Object { Write-Host "  $_" }
    }
}

# settings.psd1 that is missing is made from the template with the default values. The first time (a
# new install) quietly; if it existed before (listed in Logs\Settings.state) and is gone now, it was
# removed: made again, and that goes into the log. A file of the old kind (before 2026-12-17: the
# theme alone, the modules had their own files) is kept as settings.psd1.old and a new one is made.
# A settings.psd1 that lacks a section or a setting a newer version added gets it with its default
# (Add-MissingSettings). -Defer: the log lines are kept in $script:StartNotes (at start they are
# written after "Запущена"). Returns the files made
$StartNotes = New-Object System.Collections.Generic.List[string]
function Repair-SettingsFiles([switch]$Defer) {
    $made = @()
    $notes = @()
    $seen = @()
    try { if ([IO.File]::Exists($SettingsState)) { $seen = @([IO.File]::ReadAllLines($SettingsState) | Where-Object { $_ }) } } catch { }
    $path = $TraySettingsFile
    if ([IO.File]::Exists($path) -and (Test-OldSettingsFile $path)) {
        try {
            Move-Item -LiteralPath $path -Destination "$path.old" -Force
            $notes += 'settings.psd1 старого вида (только тема) сохранён как settings.psd1.old; создан общий файл всех настроек со значениями по умолчанию'
        } catch { $notes += "ОШИБКА: settings.psd1 старого вида не удалось переименовать: $_" }
    }
    if ([IO.File]::Exists($path)) {
        try { $added = @(Add-MissingSettings $path $SettingsTemplate) } catch { $added = @() }
        if ($added.Count) { $notes += "Настройки (settings.psd1): добавлены новые со значениями по умолчанию: $($added -join ', ')" }
    } else {
        try {
            Write-NewTextFile $path $SettingsTemplate
            $made += $path
            if ($seen -contains $path -and -not $notes.Count) { $notes += 'Файл настроек settings.psd1 был удалён, создан заново со значениями по умолчанию' }
        } catch { $notes += "ОШИБКА: не удалось создать ${path}: $_" }
    }
    $want = @(@{ Path = $path })
    foreach ($n in $notes) { if ($Defer) { $script:StartNotes.Add($n) } else { Write-TrayLog $n } }
    $now = @($want | Where-Object { [IO.File]::Exists($_.Path) } | ForEach-Object { $_.Path })
    $all = @(@($seen) + $now | Sort-Object -Unique)
    if (Compare-Object @($seen | Sort-Object -Unique) $all) {
        try {
            if (-not [IO.Directory]::Exists($LogDir)) { [void](New-Item -ItemType Directory -Force -Path $LogDir) }
            [IO.File]::WriteAllLines($SettingsState, [string[]]$all)
        } catch { }
    }
    $made
}

# settings.psd1 of the kind before 2026-12-17: its top table has none of the sections (the theme alone)
function Test-OldSettingsFile([string]$Path) {
    try {
        $table = Get-ValueExpression @((Get-ScriptAst (Read-ScriptFile $Path).Text).Ast.EndBlock.Statements)[0]
        if ($table -isnot [System.Management.Automation.Language.HashtableAst]) { return $false }
        $keys = @($table.KeyValuePairs | ForEach-Object { Get-KeyText $_.Item1 })
        return -not @($keys | Where-Object { $_ -in $SettingSections.Values }).Count
    } catch { $false }
}

# settings.psd1 left in module folders by versions before 2026-12-17 (no longer read)
function Get-OldSettingsFiles {
    @($Modules.Keys | ForEach-Object { Join-Path (Get-ModuleDir $_) 'settings.psd1' } | Where-Object { [IO.File]::Exists($_) } |
        ForEach-Object { $_.Substring($Dir.Length).TrimStart('\') })
}

# What a table of the file lacks of the same table of the template: an insertion before its closing
# brace of the template's lines of the missing entries (each whole: indent, value, comment; a section
# with all its lines). One level down too: the sections present get their missing settings. Returns
# @{ Edits = @(@{ At; Text }); Names }
function Get-MissingEntries([string]$Text, $Table, $Tpl, [string[]]$TplLines, [string]$Prefix, [string]$Nl, [int]$Depth) {
    $edits = @(); $names = @()
    $have = @{}
    foreach ($p in $Table.KeyValuePairs) { $have[(Get-KeyText $p.Item1)] = $p }
    $add = @()
    foreach ($p in $Tpl.KeyValuePairs) {
        $k = Get-KeyText $p.Item1
        if ($have.ContainsKey($k)) {
            if ($Depth -lt 1) {
                $sub = Get-ValueExpression $have[$k].Item2
                $tsub = Get-ValueExpression $p.Item2
                if ($sub -is [System.Management.Automation.Language.HashtableAst] -and $tsub -is [System.Management.Automation.Language.HashtableAst]) {
                    $r = Get-MissingEntries $Text $sub $tsub $TplLines "$Prefix$k." $Nl ($Depth + 1)
                    $edits += $r.Edits; $names += $r.Names
                }
            }
            continue
        }
        $names += "$Prefix$k"
        $add += $TplLines[($p.Item1.Extent.StartLineNumber - 1)..($p.Item2.Extent.EndLineNumber - 1)]
    }
    if ($add.Count) {
        $end = $Table.Extent.EndOffset - 1                            # the closing brace
        $lineStart = $Text.LastIndexOf("`n", [Math]::Max(0, $end - 1)) + 1
        if ($Text.Substring($lineStart, $end - $lineStart).Trim()) { $lineStart = $end; $add = @('') + $add }   # "}" not on its own line
        $edits += @{ At = $lineStart; Text = (($add -join $Nl) + $Nl) }
    }
    @{ Edits = $edits; Names = $names }
}

# The sections and settings of $Template that the file at $Path lacks are added to it with their lines
# of the template. Returns the names added ("Reports.Updates", or a section's name). Nothing is written
# if the file does not parse or would not parse after it (the previous file stays as .bak)
function Add-MissingSettings([string]$Path, [string]$Template) {
    $file = Read-ScriptFile $Path
    $parsed = Get-ScriptAst $file.Text
    if ($parsed.Errors.Count) { return }
    $table = Get-ValueExpression @($parsed.Ast.EndBlock.Statements)[0]
    $tpl = Get-ValueExpression @((Get-ScriptAst $Template).Ast.EndBlock.Statements)[0]
    if ($table -isnot [System.Management.Automation.Language.HashtableAst] -or $tpl -isnot [System.Management.Automation.Language.HashtableAst]) { return }
    $nl = if ($file.Text -match "`r`n") { "`r`n" } else { "`n" }
    $r = Get-MissingEntries $file.Text $table $tpl ($Template -split "`r?`n") '' $nl 0
    if (-not @($r.Names).Count) { return }
    $new = $file.Text
    foreach ($e in @($r.Edits | Sort-Object { $_.At } -Descending)) { $new = $new.Substring(0, $e.At) + $e.Text + $new.Substring($e.At) }
    if ((Get-ScriptAst $new).Errors.Count) { return }
    Save-ScriptFile $Path $new $file.Encoding
    $r.Names
}

# The theme chosen in settings.psd1 of the main folder ('светлая' if there is none or it is unreadable)
function Get-TrayTheme {
    try {
        $v = @(Get-SettingValues (Read-ScriptFile $TraySettingsFile).Text @($SettingDefs.Tray[0]))[0]
        if ($v -in 'светлая', 'тёмная') { return $v }
    } catch { }
    'светлая'
}

function Uninstall-Tray {
    if (-not (Test-Elevated)) { throw 'нужны права администратора: откройте «Терминал (Администратор)» и выполните команду там' }
    Stop-TrayCopies
    if (Get-ScheduledTask -TaskName $TrayTask -TaskPath '\' -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $TrayTask -TaskPath '\' -Confirm:$false
        Write-Host "  задача «$TrayTask» удалена"
    }
    Write-TrayLog 'Утилита удалена (-Uninstall)'
    Write-Host "Утилита удалена, файлы остались в $Dir. Задача «$((Find-Script 'AutoMode').Task)» не тронута: её удаляют из меню, пока утилита установлена."
}

# ---------- small helpers for the menu ----------

function Limit-Text([string]$Text, [int]$Max) {
    if ($Text.Length -le $Max) { return $Text }
    $Text.Substring(0, $Max - 1) + '…'
}

# Tray tooltip: at most 63 characters (a longer one throws)
function Format-TrayTip([string]$Problems) {
    if ($Problems) { return Limit-Text "$AppName - не запущено: $Problems" 63 }
    $AppName
}

function Get-ParentInfo {
    try {
        $me = Get-CimInstance Win32_Process -Filter "ProcessId=$PID"
        $proc = Get-Process -Id $me.ParentProcessId -ErrorAction Stop
        $started = $null
        try { $started = $proc.StartTime } catch { }
        @{ Id = $proc.Id; Name = $proc.ProcessName; Started = $started }
    } catch { $null }
}

# The parent is still there (and is the same process, not a new one with its id)
function Test-ParentAlive($Info) {
    $proc = Get-Process -Id $Info.Id -ErrorAction SilentlyContinue
    if (-not $proc) { return $false }
    if ($Info.Started) {
        try { return $proc.StartTime -eq $Info.Started } catch { }
    }
    $true
}

# ---------- start (the tests load the file up to this line) ----------

# What -Launch does: $null - just start the utility; otherwise why it has to be installed first
function Get-InstallReason {
    $task = Get-ScheduledTask -TaskName $TrayTask -TaskPath '\' -ErrorAction SilentlyContinue
    if (-not $task) { return 'утилита ещё не установлена' }
    $arg = "$(@($task.Actions)[0].Arguments)"
    $short = Get-ShortPath $TrayPath
    if ($arg.IndexOf($TrayPath, [StringComparison]::OrdinalIgnoreCase) -lt 0 -and -not ($short -and $arg.IndexOf($short, [StringComparison]::OrdinalIgnoreCase) -ge 0)) {
        return 'задача утилиты указывает на другую папку'
    }
    $installed = $null
    foreach ($l in @(Read-LogTail $LogFile 5000)) { if ("$l" -match '\[Утилита\] Установлена версия (\S+)') { $installed = $Matches[1] } }
    if ($installed -ne $Version) { return "файлы обновлены до версии $Version" }
    $null
}

if ($Launch) {
    try {
        $why = Get-InstallReason
        if (-not $why) { Start-ScheduledTask -TaskName $TrayTask; exit 0 }
        Write-Host "${AppName}: $why. Нужна установка с правами администратора - подтвердите запрос Windows."
        try {
            Start-Process powershell.exe -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$TrayPath`"", '-Install', '-Pause')
            exit 0
        } catch {
            Write-Host 'Установка отменена: права администратора не получены.' -ForegroundColor Yellow
            exit 1
        }
    } catch {
        Write-Host "Ошибка: $_" -ForegroundColor Red
        exit 1
    }
}

if ($Install -or $Uninstall) {
    $code = 0
    try {
        if ($Install) { Install-Tray } else { Uninstall-Tray }
    } catch {
        Write-Host "Ошибка: $_" -ForegroundColor Red
        $code = 1
    }
    if ($Pause) { [void](Read-Host 'Нажмите Enter, чтобы закрыть окно') }
    exit $code
}

# The tray runs from its task (hidden, with admin rights, ends with its conhost): started by hand, it
# starts the task instead
$Parent = Get-ParentInfo
if (-not $Parent -or $Parent.Name -ne 'conhost') {
    if (Get-ScheduledTask -TaskName $TrayTask -TaskPath '\' -ErrorAction SilentlyContinue) {
        try { Start-ScheduledTask -TaskName $TrayTask; exit 0 }
        catch { Write-Host "Не удалось запустить задачу «$TrayTask»: $_"; exit 1 }
    }
    if (-not (Test-Elevated)) {
        Write-Host "Утилита не установлена. Запустите «Install and Run.cmd» в папке $Dir или в Терминале от имени администратора:"
        Write-Host "powershell -NoProfile -ExecutionPolicy Bypass -File `"$TrayPath`" -Install"
        exit 1
    }
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -ReferencedAssemblies ([System.Windows.Forms.Form].Assembly.Location), ([System.Drawing.Point].Assembly.Location) -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace LaptopHelper
{
    // The menu in the style of Windows 11 (light or dark): plain background, a rounded highlight inset
    // from the edges, thin separators; the window itself is rounded by DWM (Native.RoundCorners)
    public class ModernRenderer : ToolStripProfessionalRenderer
    {
        public static bool CornersRounded;   // Windows 11: DWM rounds and outlines the menu windows
        public readonly Color Back, Hover, Line, Fore, Disabled;

        public ModernRenderer(bool dark)
        {
            RoundedEdges = false;
            if (dark)
            {
                Back = Color.FromArgb(44, 44, 44); Hover = Color.FromArgb(61, 61, 61); Line = Color.FromArgb(70, 70, 70);
                Fore = Color.FromArgb(255, 255, 255); Disabled = Color.FromArgb(140, 140, 140);
            }
            else
            {
                Back = Color.FromArgb(249, 249, 249); Hover = Color.FromArgb(232, 232, 232); Line = Color.FromArgb(215, 215, 215);
                Fore = Color.FromArgb(0, 0, 0); Disabled = Color.FromArgb(150, 150, 150);
            }
        }

        public static GraphicsPath RoundRect(Rectangle r, int radius)
        {
            int d = radius * 2;
            GraphicsPath path = new GraphicsPath();
            if (d <= 0 || r.Width < d || r.Height < d) { path.AddRectangle(r); return path; }
            path.AddArc(r.X, r.Y, d, d, 180, 90);
            path.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            path.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }

        protected override void OnRenderToolStripBackground(ToolStripRenderEventArgs e)
        {
            using (SolidBrush b = new SolidBrush(Back)) e.Graphics.FillRectangle(b, e.AffectedBounds);
        }

        protected override void OnRenderToolStripBorder(ToolStripRenderEventArgs e)
        {
            if (CornersRounded) return;   // DWM draws the rounded outline
            using (Pen p = new Pen(Line)) e.Graphics.DrawRectangle(p, 0, 0, e.ToolStrip.Width - 1, e.ToolStrip.Height - 1);
        }

        protected override void OnRenderImageMargin(ToolStripRenderEventArgs e) { }

        protected override void OnRenderMenuItemBackground(ToolStripItemRenderEventArgs e)
        {
            if (!e.Item.Selected || !e.Item.Enabled) return;
            Rectangle r = new Rectangle(4, 1, e.Item.Width - 9, e.Item.Height - 3);
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            using (GraphicsPath path = RoundRect(r, 4))
            using (SolidBrush b = new SolidBrush(Hover)) e.Graphics.FillPath(b, path);
        }

        protected override void OnRenderSeparator(ToolStripSeparatorRenderEventArgs e)
        {
            int y = e.Item.Height / 2;
            using (Pen p = new Pen(Line)) e.Graphics.DrawLine(p, 10, y, e.Item.Width - 10, y);
        }

        // Icon, text and submenu arrow centered on the height of the item: with the padding of the items
        // WinForms put the icon higher than the text (05.12.2026)
        static Rectangle Middle(Rectangle r, int itemHeight) { return new Rectangle(r.X, (itemHeight - r.Height) / 2, r.Width, r.Height); }

        protected override void OnRenderItemImage(ToolStripItemImageRenderEventArgs e)
        {
            if (e.Item != null && e.Image != null)
            {
                Rectangle r = Middle(e.ImageRectangle, e.Item.Height);
                if (e.Item.Enabled) e.Graphics.DrawImage(e.Image, r);
                else ControlPaint.DrawImageDisabled(e.Graphics, e.Image, r.X, r.Y, Back);
                return;
            }
            base.OnRenderItemImage(e);
        }

        protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e)
        {
            e.TextColor = e.Item.Enabled ? Fore : Disabled;
            Rectangle r = e.TextRectangle;
            e.TextRectangle = new Rectangle(r.X, 0, r.Width, e.Item.Height);
            e.TextFormat = (e.TextFormat & ~(TextFormatFlags.Top | TextFormatFlags.Bottom)) | TextFormatFlags.VerticalCenter;
            base.OnRenderItemText(e);
        }

        protected override void OnRenderArrow(ToolStripArrowRenderEventArgs e)
        {
            e.ArrowColor = (e.Item == null || e.Item.Enabled) ? Fore : Disabled;
            if (e.Item != null) e.ArrowRectangle = Middle(e.ArrowRectangle, e.Item.Height);
            base.OnRenderArrow(e);
        }
    }

    // A button in the style of Windows 11: rounded, light or dark; the form's default button (Accept)
    // in the accent blue
    public class ModernButton : Button
    {
        public static bool Dark;
        bool hover, down;

        public ModernButton()
        {
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
            FlatStyle = FlatStyle.Flat;
            FlatAppearance.BorderSize = 0;
        }

        // With an icon: room for it, the gap and the text, and space at both ends
        public override System.Drawing.Size GetPreferredSize(System.Drawing.Size proposedSize)
        {
            System.Drawing.Size s = base.GetPreferredSize(proposedSize);
            if (Image != null)
            {
                int w = TextRenderer.MeasureText(Text, Font).Width + Image.Width + Image.Width / 2 + 24;
                if (w > s.Width) s.Width = w;
                if (Image.Height + 10 > s.Height) s.Height = Image.Height + 10;
            }
            return s;
        }

        protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
        protected override void OnMouseLeave(EventArgs e) { hover = false; down = false; Invalidate(); base.OnMouseLeave(e); }
        protected override void OnMouseDown(MouseEventArgs e) { down = true; Invalidate(); base.OnMouseDown(e); }
        protected override void OnMouseUp(MouseEventArgs e) { down = false; Invalidate(); base.OnMouseUp(e); }
        protected override void OnGotFocus(EventArgs e) { Invalidate(); base.OnGotFocus(e); }
        protected override void OnLostFocus(EventArgs e) { Invalidate(); base.OnLostFocus(e); }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.Clear(Parent != null ? Parent.BackColor : SystemColors.Control);
            Form form = FindForm();
            bool accent = form != null && form.AcceptButton == this && Enabled;
            Color fill, border, text;
            if (accent)
            {
                fill = Dark ? Color.FromArgb(down ? 66 : hover ? 71 : 76, down ? 168 : hover ? 180 : 194, down ? 221 : hover ? 237 : 255) : Color.FromArgb(0, down ? 84 : hover ? 89 : 95, down ? 163 : hover ? 173 : 184);
                border = fill;
                text = Dark ? Color.Black : Color.White;
            }
            else if (Dark)
            {
                fill = down ? Color.FromArgb(39, 39, 39) : hover ? Color.FromArgb(60, 60, 60) : Color.FromArgb(52, 52, 52);
                border = Color.FromArgb(72, 72, 72);
                text = Enabled ? Color.White : Color.FromArgb(120, 120, 120);
            }
            else
            {
                fill = down ? Color.FromArgb(245, 245, 245) : hover ? Color.FromArgb(249, 249, 249) : Color.FromArgb(254, 254, 254);
                border = Color.FromArgb(208, 208, 208);
                text = Enabled ? Color.FromArgb(26, 26, 26) : Color.FromArgb(160, 160, 160);
            }
            g.SmoothingMode = SmoothingMode.AntiAlias;
            Rectangle r = new Rectangle(0, 0, Width - 1, Height - 1);
            using (GraphicsPath path = ModernRenderer.RoundRect(r, 4))
            {
                using (SolidBrush b = new SolidBrush(fill)) g.FillPath(b, path);
                using (Pen p = new Pen(border)) g.DrawPath(p, path);
            }
            if (Focused && ShowFocusCues)
            {
                Rectangle f = new Rectangle(2, 2, Width - 5, Height - 5);
                using (GraphicsPath path = ModernRenderer.RoundRect(f, 3))
                using (Pen p = new Pen(Dark ? Color.FromArgb(200, 255, 255, 255) : Color.FromArgb(200, 0, 0, 0))) g.DrawPath(p, path);
            }
            if (Image == null)
            {
                TextRenderer.DrawText(g, Text, Font, ClientRectangle, text,
                    TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis);
                return;
            }
            // an icon left of the text, the two centered together
            int tw = TextRenderer.MeasureText(g, Text, Font, new System.Drawing.Size(int.MaxValue, int.MaxValue), TextFormatFlags.SingleLine | TextFormatFlags.NoPadding).Width;
            int gap = Image.Width / 2;
            int x = Math.Max(4, (Width - Image.Width - gap - tw) / 2);
            int y = (Height - Image.Height) / 2;
            if (Enabled) g.DrawImage(Image, x, y, Image.Width, Image.Height);
            else ControlPaint.DrawImageDisabled(g, Image, x, y, fill);
            Rectangle tr = new Rectangle(x + Image.Width + gap, 0, Math.Max(0, Width - (x + Image.Width + gap) - 2), Height);
            TextRenderer.DrawText(g, Text, Font, tr, text, TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.NoPadding | TextFormatFlags.EndEllipsis);
        }
    }

    // Lines of a text at a width: whole words only (a word longer than a whole line - a path - is the one
    // thing broken), lines that start with spaces keep their indent; no WinForms here (the tests use it)
    public class TextLine { public List<string> Words = new List<string>(); public List<int> Widths = new List<int>(); public int Indent; public bool Last; }

    public static class TextLayout
    {
        public static List<TextLine> Lines(string text, int width, Func<string, int> measure)
        {
            List<TextLine> lines = new List<TextLine>();
            int space = Math.Max(1, measure("a a") - measure("aa"));
            foreach (string para in (text ?? "").Replace("\r\n", "\n").Split('\n'))
            {
                int lead = 0;
                while (lead < para.Length && para[lead] == ' ') lead++;
                int indent = lead > 0 ? measure(new string('n', lead)) : 0;
                TextLine line = new TextLine { Indent = indent };
                int used = indent;
                foreach (string raw in para.Substring(lead).Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries))
                {
                    string rest = raw;
                    while (rest.Length > 0)
                    {
                        int w = measure(rest);
                        if (line.Words.Count == 0 && indent + w > width && rest.Length > 1)
                        {
                            int n = rest.Length - 1;
                            while (n > 1 && indent + measure(rest.Substring(0, n)) > width) n--;
                            line.Words.Add(rest.Substring(0, n)); line.Widths.Add(measure(rest.Substring(0, n)));
                            lines.Add(line);
                            line = new TextLine { Indent = indent };
                            used = indent;
                            rest = rest.Substring(n);
                            continue;
                        }
                        if (line.Words.Count > 0 && used + space + w > width)
                        {
                            lines.Add(line);   // the word goes whole to the next line
                            line = new TextLine { Indent = indent };
                            used = indent;
                            continue;
                        }
                        used = line.Words.Count == 0 ? indent + w : used + space + w;
                        line.Words.Add(rest); line.Widths.Add(w);
                        rest = "";
                    }
                }
                line.Last = true;
                lines.Add(line);
            }
            return lines;
        }

        // X of every word of a line: justified to the width (not the last line of a paragraph, not one word)
        public static List<int> Positions(TextLine line, int width, int space, bool justify)
        {
            List<int> xs = new List<int>();
            int words = 0;
            foreach (int w in line.Widths) words += w;
            double gap = space;
            if (justify && !line.Last && line.Words.Count > 1) gap = (double)(width - line.Indent - words) / (line.Words.Count - 1);
            double x = line.Indent;
            for (int i = 0; i < line.Words.Count; i++) { xs.Add((int)Math.Round(x)); x += line.Widths[i] + gap; }
            return xs;
        }
    }

    // Text of the windows (TextLayout, justified), measured and drawn with the same GDI text engine; its
    // height follows its width (also when the window is scaled to the display). The Label of WinForms
    // measured with one engine and drew with another: words broke in the middle (05.12.2026)
    public class TextBlock : Control
    {
        public bool Justify = true;
        int lastWidth = -1;
        const TextFormatFlags Flags = TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine;

        public TextBlock()
        {
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.SupportsTransparentBackColor, true);
            TabStop = false;
        }

        int Measure(Graphics g, string s) { return s.Length == 0 ? 0 : TextRenderer.MeasureText(g, s, Font, new Size(int.MaxValue, int.MaxValue), Flags).Width; }
        int LineHeight(Graphics g) { return TextRenderer.MeasureText(g, "Ag", Font, new Size(int.MaxValue, int.MaxValue), Flags).Height; }

        public int HeightFor(int width)
        {
            using (Graphics g = Graphics.FromHwnd(IntPtr.Zero))   // the screen: its DPI, as when drawn
                return TextLayout.Lines(Text, Math.Max(10, width), s => Measure(g, s)).Count * LineHeight(g) + 2;
        }

        void FitHeight()
        {
            if (Width <= 0 || Width == lastWidth) return;
            lastWidth = Width;
            int h = HeightFor(Width);
            if (h != Height) Height = h;
        }

        protected override void OnSizeChanged(EventArgs e) { base.OnSizeChanged(e); FitHeight(); }
        protected override void OnTextChanged(EventArgs e) { base.OnTextChanged(e); lastWidth = -1; FitHeight(); Invalidate(); }
        protected override void OnFontChanged(EventArgs e) { base.OnFontChanged(e); lastWidth = -1; FitHeight(); Invalidate(); }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            int lh = LineHeight(g);
            int space = Math.Max(1, Measure(g, "a a") - Measure(g, "aa"));
            Color color = Enabled ? ForeColor : SystemColors.GrayText;
            int y = 0;
            foreach (TextLine line in TextLayout.Lines(Text, Width, s => Measure(g, s)))
            {
                List<int> xs = TextLayout.Positions(line, Width, space, Justify);
                for (int i = 0; i < line.Words.Count; i++) TextRenderer.DrawText(g, line.Words[i], Font, new Point(xs[i], y), color, Flags);
                y += lh;
            }
        }
    }

    public static class Native
    {
        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

        // Dark or light title bar of a window (DWMWA_USE_IMMERSIVE_DARK_MODE, Windows 11)
        public static void SetDarkTitle(IntPtr hwnd, bool dark)
        {
            int on = dark ? 1 : 0;
            DwmSetWindowAttribute(hwnd, 20, ref on, 4);
        }

        // Rounded corners of a window (DWMWA_WINDOW_CORNER_PREFERENCE: 2 round, 3 small round; Windows 11,
        // elsewhere nothing happens), now and every time its handle is made anew
        public static void RoundCorners(Control c, int preference)
        {
            if (c.IsHandleCreated) SetCorners(c.Handle, preference);
            c.HandleCreated += delegate(object s, EventArgs e) { SetCorners(((Control)s).Handle, preference); };
        }

        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags);

        // Over all other windows, the taskbar too, without taking the focus, the place or the size
        // (HWND_TOPMOST; SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE)
        public static void ToTop(Control c) { if (c.IsHandleCreated) SetWindowPos(c.Handle, new IntPtr(-1), 0, 0, 0, 0, 0x13); }

        static void SetCorners(IntPtr hwnd, int preference)
        {
            int v = preference;
            try { DwmSetWindowAttribute(hwnd, 33, ref v, 4); } catch { }
        }

        [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
        [DllImport("ntdll.dll")] static extern int NtQueryInformationProcess(IntPtr process, int infoClass, IntPtr info, int size, out int returned);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct PROCESSENTRY32W
        {
            public uint dwSize;
            public uint cntUsage;
            public uint th32ProcessID;
            public IntPtr th32DefaultHeapID;
            public uint th32ModuleID;
            public uint cntThreads;
            public uint th32ParentProcessID;
            public int pcPriClassBase;
            public uint dwFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
            public string szExeFile;
        }

        [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint pid);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32FirstW(IntPtr snapshot, ref PROCESSENTRY32W entry);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32NextW(IntPtr snapshot, ref PROCESSENTRY32W entry);

        // Pids of powershell.exe and pwsh.exe (a process snapshot without threads: a few ms)
        public static int[] PowerShellPids()
        {
            List<int> pids = new List<int>();
            IntPtr snapshot = CreateToolhelp32Snapshot(2 /* TH32CS_SNAPPROCESS */, 0);
            if (snapshot == new IntPtr(-1)) return pids.ToArray();
            try
            {
                PROCESSENTRY32W entry = new PROCESSENTRY32W();
                entry.dwSize = (uint)Marshal.SizeOf(typeof(PROCESSENTRY32W));
                bool more = Process32FirstW(snapshot, ref entry);
                while (more)
                {
                    if (string.Equals(entry.szExeFile, "powershell.exe", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(entry.szExeFile, "pwsh.exe", StringComparison.OrdinalIgnoreCase))
                        pids.Add((int)entry.th32ProcessID);
                    more = Process32NextW(snapshot, ref entry);
                }
            }
            finally { CloseHandle(snapshot); }
            return pids.ToArray();
        }

        // Command line of a process (ProcessCommandLineInformation, Windows 8.1+); null if unreadable
        public static string CommandLine(int pid)
        {
            IntPtr process = OpenProcess(0x1000 /* PROCESS_QUERY_LIMITED_INFORMATION */, false, pid);
            if (process == IntPtr.Zero) return null;
            try
            {
                int size;
                NtQueryInformationProcess(process, 60, IntPtr.Zero, 0, out size);   // asks the size
                if (size <= 0) return null;
                IntPtr buffer = Marshal.AllocHGlobal(size);
                try
                {
                    if (NtQueryInformationProcess(process, 60, buffer, size, out size) != 0) return null;
                    // UNICODE_STRING: Length (bytes), MaximumLength, then the text pointer (aligned)
                    int length = Marshal.ReadInt16(buffer) & 0xFFFF;
                    IntPtr text = Marshal.ReadIntPtr(buffer, IntPtr.Size);
                    if (text == IntPtr.Zero) return null;
                    return Marshal.PtrToStringUni(text, length / 2);
                }
                finally { Marshal.FreeHGlobal(buffer); }
            }
            finally { CloseHandle(process); }
        }

        [DllImport("user32.dll")] static extern bool SetProcessDPIAware();

        // Sharp text at the display scale (125%...): without it Windows draws the windows at 100% and
        // stretches them (blurry). Must come before the first window
        public static bool MakeDpiAware()
        {
            return SetProcessDPIAware();
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint RegisterWindowMessage(string name);
        [DllImport("user32.dll")] static extern bool ChangeWindowMessageFilter(uint message, uint action);

        // An elevated program does not get "TaskbarCreated" from the non-elevated Explorer (UIPI):
        // without this its tray icon would be gone after every Explorer restart
        public static bool AllowTaskbarCreated()
        {
            return ChangeWindowMessageFilter(RegisterWindowMessage("TaskbarCreated"), 1 /* MSGFLT_ADD */);
        }
    }

    // A line in the log when Windows shuts down, restarts or the user signs out (2026-12-13): the
    // process is ended then without a chance to write anything. A hidden top-level window on a thread
    // of its own gets WM_QUERYENDSESSION / WM_ENDSESSION from Windows; the line is written in the
    // handler, before Windows ends the process. Logged: the line was written (nothing more to say)
    public static class SessionEndLog
    {
        delegate IntPtr WndProcDelegate(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct WNDCLASS
        {
            public uint style; public IntPtr lpfnWndProc; public int cbClsExtra; public int cbWndExtra;
            public IntPtr hInstance; public IntPtr hIcon; public IntPtr hCursor; public IntPtr hbrBackground;
            public string lpszMenuName; public string lpszClassName;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct MSG { public IntPtr hwnd; public uint message; public IntPtr wParam; public IntPtr lParam; public uint time; public int x; public int y; }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern ushort RegisterClassW(ref WNDCLASS wc);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateWindowExW(uint exStyle, string cls, string name, uint style,
            int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr param);
        [DllImport("user32.dll")] static extern IntPtr DefWindowProcW(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);
        [DllImport("user32.dll")] static extern int GetMessageW(out MSG msg, IntPtr hwnd, uint min, uint max);
        [DllImport("user32.dll")] static extern bool TranslateMessage(ref MSG msg);
        [DllImport("user32.dll")] static extern IntPtr DispatchMessageW(ref MSG msg);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetModuleHandleW(string name);

        static WndProcDelegate proc;   // kept in a field so the GC never frees it
        static string logPath, prefix, shutdownText, logoffText;
        public static volatile bool Logged;

        // path: the log; prefix: "[Утилита] Закрыта: "; the two endings of the line
        public static void Start(string path, string linePrefix, string shutdown, string logoff)
        {
            logPath = path; prefix = linePrefix; shutdownText = shutdown; logoffText = logoff;
            proc = WndProc;
            System.Threading.Thread t = new System.Threading.Thread(Run);
            t.IsBackground = true;
            t.Start();
        }

        static void Run()
        {
            try
            {
                WNDCLASS wc = new WNDCLASS();
                wc.lpfnWndProc = Marshal.GetFunctionPointerForDelegate(proc);
                wc.hInstance = GetModuleHandleW(null);
                wc.lpszClassName = "SessionEndLog" + System.Diagnostics.Process.GetCurrentProcess().Id;
                RegisterClassW(ref wc);
                // top-level (not message-only: those get no WM_ENDSESSION), never shown
                IntPtr hwnd = CreateWindowExW(0, wc.lpszClassName, "", 0, 0, 0, 0, 0, IntPtr.Zero, IntPtr.Zero, wc.hInstance, IntPtr.Zero);
                if (hwnd == IntPtr.Zero) return;
                MSG m;
                while (GetMessageW(out m, IntPtr.Zero, 0, 0) > 0) { TranslateMessage(ref m); DispatchMessageW(ref m); }
            }
            catch { }
        }

        static IntPtr WndProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam)
        {
            if (msg == 0x0011) return new IntPtr(1);   // WM_QUERYENDSESSION: never in the way
            if (msg == 0x0016 && wParam != IntPtr.Zero && !Logged)   // WM_ENDSESSION, the session really ends
            {
                bool logoff = (lParam.ToInt64() & 0x80000000L) != 0;   // ENDSESSION_LOGOFF
                Write(DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss", System.Globalization.CultureInfo.InvariantCulture) + "  " + prefix + (logoff ? logoffText : shutdownText));
                return IntPtr.Zero;
            }
            return DefWindowProcW(hwnd, msg, wParam, lParam);
        }

        // Appended as the scripts append (UTF-8, BOM in an empty file); a busy log is tried for 2 s
        static void Write(string line)
        {
            byte[] bytes = new System.Text.UTF8Encoding(false).GetBytes(line + "\r\n");
            for (int i = 0; i < 40; i++)
            {
                try
                {
                    using (System.IO.FileStream fs = new System.IO.FileStream(logPath, System.IO.FileMode.Append, System.IO.FileAccess.Write, System.IO.FileShare.Read))
                    {
                        if (fs.Length == 0) fs.Write(new byte[] { 0xEF, 0xBB, 0xBF }, 0, 3);
                        fs.Write(bytes, 0, bytes.Length);
                    }
                    Logged = true;
                    return;
                }
                catch (System.IO.IOException) { System.Threading.Thread.Sleep(50); }
                catch { return; }
            }
        }
    }
}
'@

trap { Write-TrayLog "ОШИБКА при запуске, строка $($_.InvocationInfo.ScriptLineNumber): $_"; exit 1 }

$mutex = New-Object Threading.Mutex $false, 'Local\Laptop-Helper-Toolkit'
try { $single = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $single = $true }
if (-not $single) { Write-TrayLog 'Уже запущена другая копия, эта закрывается'; exit 0 }

[void][LaptopHelper.Native]::MakeDpiAware()
try { [System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException) } catch { }
try { [System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false) } catch { }   # ClearType text
[System.Windows.Forms.Application]::EnableVisualStyles()
[void][LaptopHelper.Native]::AllowTaskbarCreated()

# ---------- UI helpers ----------

function Show-Note([string]$Title, [string]$Text, [string]$Kind = 'Info') {
    if (-not $Text) { $Text = ' ' }
    $Tray.ShowBalloonTip(5000, (Limit-Text $Title 63), (Limit-Text $Text 255), [System.Windows.Forms.ToolTipIcon]::$Kind)
}

# A message window in the chosen theme (MessageBox always stays light): an icon, the text, OK or
# Да/Нет. Returns the DialogResult
# Text of a window: wrapped at whole words, justified (LaptopHelper.TextBlock), $Width wide at 100% (the
# window scales it); its height follows the text
function New-TextBlock([string]$Text, [int]$Width, $Font, [bool]$Justify = $true) {
    $b = [LaptopHelper.TextBlock]::new()
    $b.Justify = $Justify
    if ($Font) { $b.Font = $Font }
    $b.Width = $Width
    $b.Text = $Text
    $b
}

# Buttons of "Об утилите": open the folder of the utility, of the log
function Get-AboutButtons {
    @(
        @{ Text = 'Папка утилиты'; Glyph = 0xE838; Action = { Invoke-Safely { Start-Process explorer.exe -ArgumentList "`"$Dir`"" } } }
        @{ Text = 'Папка лога'; Glyph = 0xE838; Action = { Invoke-Safely { Start-Process explorer.exe -ArgumentList "`"$LogDir`"" } }; Enabled = [IO.Directory]::Exists($LogDir) }
    )
}

# $Extra: more buttons left of OK, @{ Text; Action; Enabled; Glyph (an icon) }; they do not close the window
# $Check: a check box under the text, unticked; ticked or not after the window: $script:DialogChecked
# $Rows: lines under the text, @{ Text; HelpTitle; Help }, each with a button «О модуле» (its Help in a window),
# under the title $RowsTitle; $Tail: text under the rows
$DialogChecked = $false
function Show-Dialog([string]$Title, [string]$Text, [string]$Kind = 'Information', [switch]$YesNo, [string]$Heading, [object[]]$Extra, [string]$Check, [object[]]$Rows, [string]$RowsTitle, [string]$Tail) {
    $f = New-Form $Title
    $f.AutoSize = $true
    $f.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $f.MaximizeBox = $false; $f.MinimizeBox = $false; $f.ShowInTaskbar = $true
    $grid = New-Object System.Windows.Forms.TableLayoutPanel
    $grid.ColumnCount = 2; $grid.RowCount = 2
    $grid.AutoSize = $true
    $grid.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
    $grid.Padding = New-Object System.Windows.Forms.Padding 14
    $pic = New-Object System.Windows.Forms.PictureBox
    $pic.Image = ([System.Drawing.SystemIcons]::$Kind).ToBitmap()
    $pic.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::AutoSize
    $pic.Anchor = [System.Windows.Forms.AnchorStyles]::Top
    $pic.Margin = New-Object System.Windows.Forms.Padding 3, 3, 14, 3
    $label = New-TextBlock $Text 560 $f.Font
    $label.Margin = New-Object System.Windows.Forms.Padding 3, 6, 3, 3
    $box = $null
    if ($Heading -or $Check -or $Rows -or $Tail) {   # a bold first line above the text; rows, more text, a check box below it
        $label.Margin = New-Object System.Windows.Forms.Padding 0
        $stack = New-Object System.Windows.Forms.FlowLayoutPanel
        $stack.FlowDirection = [System.Windows.Forms.FlowDirection]::TopDown
        $stack.WrapContents = $false
        $stack.AutoSize = $true
        $stack.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
        $stack.Margin = New-Object System.Windows.Forms.Padding 3, 6, 3, 3
        if ($Heading) {
            $head = New-TextBlock $Heading 560 (New-Object System.Drawing.Font($f.Font, [System.Drawing.FontStyle]::Bold))
            $head.Margin = New-Object System.Windows.Forms.Padding 0, 0, 0, 10
            $stack.Controls.Add($head)
        }
        $stack.Controls.Add($label)
        if ($Rows) {
            if ($RowsTitle) {
                $rt = New-TextBlock $RowsTitle 560 $f.Font
                $rt.Margin = New-Object System.Windows.Forms.Padding 0, 12, 0, 2
                $stack.Controls.Add($rt)
            }
            $table = New-Object System.Windows.Forms.TableLayoutPanel
            $table.ColumnCount = 2
            $table.AutoSize = $true
            $table.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
            $table.Margin = New-Object System.Windows.Forms.Padding 0
            $n = 0
            foreach ($r in @($Rows)) {
                $t = New-TextBlock "• $($r.Text)" 420 $f.Font
                $t.Anchor = [System.Windows.Forms.AnchorStyles]::Left
                $t.Margin = New-Object System.Windows.Forms.Padding 0, 4, 0, 4
                $table.Controls.Add($t, 0, $n)
                if ($r.Help) {
                    $mb = New-ModuleInfoButton $r.HelpTitle $r.Help
                    $mb.Margin = New-Object System.Windows.Forms.Padding 12, 2, 0, 2
                    $table.Controls.Add($mb, 1, $n)
                }
                $n++
            }
            $stack.Controls.Add($table)
        }
        if ($Tail) {
            $tl = New-TextBlock $Tail 560 $f.Font
            $tl.Margin = New-Object System.Windows.Forms.Padding 0, 12, 0, 0
            $stack.Controls.Add($tl)
        }
        if ($Check) {
            $box = New-Object System.Windows.Forms.CheckBox
            $box.Text = $Check; $box.AutoSize = $true
            $box.Margin = New-Object System.Windows.Forms.Padding 0, 14, 0, 0
            $stack.Controls.Add($box)
        }
        $label = $stack
    }
    $buttons = New-Object System.Windows.Forms.FlowLayoutPanel
    $buttons.AutoSize = $true
    $buttons.FlowDirection = [System.Windows.Forms.FlowDirection]::RightToLeft
    $buttons.Anchor = [System.Windows.Forms.AnchorStyles]::Right
    $buttons.Margin = New-Object System.Windows.Forms.Padding 3, 16, 3, 3
    $specs = , @('OK', 'OK')   # text, DialogResult; added right to left
    if ($YesNo) { $specs = @('Нет', 'No'), @('Да', 'Yes') }
    foreach ($spec in $specs) {
        $b = New-Button
        $b.Text = $spec[0]; $b.MinimumSize = New-Object System.Drawing.Size 88, 30; $b.AutoSize = $true
        $b.DialogResult = [System.Windows.Forms.DialogResult]::($spec[1])
        $buttons.Controls.Add($b)
        if ($spec[1] -in 'OK', 'Yes') { $f.AcceptButton = $b }
        if ($spec[1] -in 'OK', 'No') { $f.CancelButton = $b }
    }
    if ($Extra) {   # right to left: the last one ends up leftmost
        $rev = @($Extra); [array]::Reverse($rev)
        foreach ($x in $rev) {
            $b = New-Button
            $b.Text = $x.Text; $b.MinimumSize = New-Object System.Drawing.Size 88, 30; $b.AutoSize = $true
            if ($x.Glyph) {   # the same folder icon as in the menu, at the menu's icon size
                try { $b.Image = New-GlyphBitmap $x.Glyph (Get-IconColor $null) (Get-ButtonIconSize) } catch { }
            }
            $b.Tag = $x.Action
            if ($x.ContainsKey('Enabled')) { $b.Enabled = [bool]$x.Enabled }
            # the dialog stays open; it is on top of everything, so it lets the opened window come up over it
            $b.add_Click({ $this.FindForm().TopMost = $false; & $this.Tag })
            $buttons.Controls.Add($b)
        }
    }
    $grid.Controls.Add($pic, 0, 0); $grid.Controls.Add($label, 1, 0)
    $grid.Controls.Add($buttons, 0, 1); $grid.SetColumnSpan($buttons, 2)
    $f.Controls.Add($grid)
    Set-ControlTheme $f
    $f.TopMost = $true   # from the tray: no window of its own to come up over
    $r = $f.ShowDialog()
    $script:DialogChecked = [bool]($box -and $box.Checked)
    $pic.Image.Dispose()
    $f.Dispose()
    $r
}

function Show-Error([string]$Text) { [void](Show-Dialog $AppName $Text 'Error') }

function Confirm-Action([string]$Text) { (Show-Dialog $AppName $Text 'Question' -YesNo) -eq [System.Windows.Forms.DialogResult]::Yes }

# Where an error happened, for the log (2026-12-19: "You cannot call a method on a null-valued
# expression" alone did not say where): the line and its code, then the chain of functions
function Get-ErrorPlace($Err) {
    try {
        $inv = $Err.InvocationInfo
        $code = if ($inv -and $inv.Line) { ($inv.Line.Trim() -replace '\s+', ' ') } else { '' }
        if ($code.Length -gt 120) { $code = $code.Substring(0, 117) + '...' }
        $calls = @("$($Err.ScriptStackTrace)" -split "`r?`n" | Where-Object { $_ -match '^at (\S+), .*: line (\d+)' } |
            ForEach-Object { "$($Matches[1]):$($Matches[2])" } | Where-Object { $_ -notmatch '^<ScriptBlock>' } | Select-Object -First 4)
        $where = if ($inv -and $inv.ScriptLineNumber) { "строка $($inv.ScriptLineNumber)" } else { '' }
        $parts = @($where, $(if ($code) { "«$code»" }), $(if ($calls.Count) { 'в ' + ($calls -join ' <- ') })) | Where-Object { $_ }
        if ($parts.Count) { return " [$($parts -join ', ')]" }
    } catch { }
    ''
}

# For menu clicks: an error is logged (with where it happened) and shown, not lost
function Invoke-Safely([scriptblock]$Action) {
    try { & $Action } catch { Write-TrayLog "ОШИБКА: $_$(Get-ErrorPlace $_)"; Show-Error "$_" }
}

# For timers: an error is only logged, once until it changes (no message box every minute)
$LastQuietError = $null
function Invoke-Quietly([scriptblock]$Action) {
    try { & $Action; $script:LastQuietError = $null }
    catch {
        if ("$_" -ne $script:LastQuietError) { Write-TrayLog "ОШИБКА (в фоне): $_$(Get-ErrorPlace $_)" }
        $script:LastQuietError = "$_"
    }
}

# A gear outline: $Teeth teeth between radii $Inner and $Outer, a round hole of radius $Hole
function New-GearPath([float]$Cx, [float]$Cy, [float]$Outer, [float]$Inner, [int]$Teeth, [float]$Hole) {
    $points = New-Object System.Collections.Generic.List[System.Drawing.PointF]
    $step = 2 * [Math]::PI / $Teeth
    for ($k = 0; $k -lt $Teeth; $k++) {
        # root, up the flank, the flat top, down the flank (fractions of one tooth's angle)
        foreach ($pt in @(@($Inner, -0.5), @($Inner, -0.3), @($Outer, -0.19), @($Outer, 0.19), @($Inner, 0.3))) {
            $angle = ($k + $pt[1]) * $step - [Math]::PI / 2
            $points.Add([System.Drawing.PointF]::new([float]($Cx + $pt[0] * [Math]::Cos($angle)), [float]($Cy + $pt[0] * [Math]::Sin($angle))))
        }
    }
    $path = [System.Drawing.Drawing2D.GraphicsPath]::new([System.Drawing.Drawing2D.FillMode]::Alternate)
    $path.AddPolygon($points.ToArray())
    $path.AddEllipse($Cx - $Hole, $Cy - $Hole, 2 * $Hole, 2 * $Hole)
    $path
}

# Orange circle with a solid white gear (6 teeth); $Dot: a colored dot in the corner (a warning).
# Drawn at 128 px and scaled down to the tray icon size of this display: sharp at any scale
function New-TrayIcon([System.Drawing.Color]$Dot) {
    $big = [System.Drawing.Bitmap]::new(128, 128)
    $g = [System.Drawing.Graphics]::FromImage($big)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.FillEllipse([System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 242, 140, 40)), 2, 2, 124, 124)
    $g.FillPath([System.Drawing.Brushes]::White, (New-GearPath 64 64 40 29 6 9.5))
    if (-not $Dot.IsEmpty) {
        $g.FillEllipse([System.Drawing.Brushes]::White, 64, 64, 64, 64)
        $g.FillEllipse([System.Drawing.SolidBrush]::new($Dot), 72, 72, 48, 48)
    }
    $g.Dispose()
    $size = [Math]::Max(16, [System.Windows.Forms.SystemInformation]::SmallIconSize.Width)
    $bmp = [System.Drawing.Bitmap]::new($size, $size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.DrawImage($big, 0, 0, $size, $size)
    $g.Dispose()
    $big.Dispose()
    [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}

function Test-Dark { $script:Theme -eq 'тёмная' }

# Colors the controls of a window for the dark theme (the light one is the Windows default)
function Set-ControlTheme($Control) {
    if (-not (Test-Dark)) { return }
    $back = [System.Drawing.Color]::FromArgb(32, 32, 32)
    $field = [System.Drawing.Color]::FromArgb(45, 45, 45)
    $text = [System.Drawing.Color]::FromArgb(230, 230, 230)
    if ($Control -is [System.Windows.Forms.TextBox] -or $Control -is [System.Windows.Forms.NumericUpDown] -or $Control -is [System.Windows.Forms.ComboBox]) {
        $Control.BackColor = $field
        if ($Control -is [System.Windows.Forms.ComboBox]) { $Control.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat }
    } elseif ($Control -is [System.Windows.Forms.Button]) {
        # a ModernButton paints itself in the theme
    } else {
        $Control.BackColor = $back
    }
    $Control.ForeColor = $text
    foreach ($child in $Control.Controls) { Set-ControlTheme $child }
}

# Windows 11 (build 22000 and later): DWM rounds the windows of the menu; older ones get a plain outline
function Test-Win11 {
    try { return [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop).CurrentBuildNumber -ge 22000 } catch { }
    $false
}

# The menu in the current theme and the style of Windows 11 (submenus too): rounded windows without
# the square shadow of WinForms, room above and below the items, taller items
function Set-MenuTheme {
    $renderer = [LaptopHelper.ModernRenderer]::new((Test-Dark))
    [LaptopHelper.ModernButton]::Dark = (Test-Dark)
    $scale = [Math]::Max(1.0, [System.Windows.Forms.SystemInformation]::SmallIconSize.Width / 16.0)
    $edge = [int][Math]::Round(4 * $scale)
    $itemPad = [int][Math]::Round(4 * $scale)   # space above and below each item (3 looked cramped 05.12.2026, 5 too loose 28.12.2026)
    $iconPad = [int][Math]::Round(2 * $scale)   # an icon is taller than the text: less space, the same height of the item
    $drops = @($Menu)
    $stack = New-Object System.Collections.Stack
    foreach ($i in $Menu.Items) { $stack.Push($i) }
    while ($stack.Count) {
        $item = $stack.Pop()
        if ($item -isnot [System.Windows.Forms.ToolStripMenuItem]) { continue }
        $pad = if ($item.Image) { $iconPad } else { $itemPad }
        $item.Padding = [System.Windows.Forms.Padding]::new(0, $pad, 0, $pad)
        if ($item.DropDownItems.Count) { $drops += $item.DropDown; foreach ($i in $item.DropDownItems) { $stack.Push($i) } }
    }
    foreach ($d in $drops) {
        $d.Renderer = $renderer
        $d.Padding = [System.Windows.Forms.Padding]::new(0, $edge, 0, $edge)
        if ($script:Win11) {
            $d.DropShadowEnabled = $false   # DWM draws the shadow of a rounded window; this one would be square
            if ($d -ne $Menu) { [LaptopHelper.Native]::RoundCorners($d, 2) }
        }
    }
}

function New-Form([string]$Title) {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $Title
    $f.AutoScaleDimensions = [System.Drawing.SizeF]::new(96, 96)   # sizes below are for 100%: scaled to the display
    $f.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $f.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $f.Icon = $IconOk
    $f.add_Shown({ $this.Activate() })
    $f.add_HandleCreated({ [LaptopHelper.Native]::SetDarkTitle($this.Handle, (Test-Dark)) })
    [LaptopHelper.Native]::RoundCorners($f, 2)
    $f
}

# A button in the style of Windows 11 (rounded; the default button of a form in the accent color)
function New-Button { [LaptopHelper.ModernButton]::new() }

function New-SettingControl($Def, $Value) {
    switch ($Def.Type) {
        'int' {
            $c = New-Object System.Windows.Forms.NumericUpDown
            $c.Maximum = [decimal]$Def.Max
            $c.Minimum = [decimal]$Def.Min
            $c.Width = 90
            if ($null -ne $Value) { $c.Value = [decimal][Math]::Min([Math]::Max([int]$Value, [int]$Def.Min), [int]$Def.Max) }
        }
        'bool' { $c = New-Object System.Windows.Forms.CheckBox; $c.AutoSize = $true; $c.Checked = [bool]$Value }
        'choice' {
            $c = New-Object System.Windows.Forms.ComboBox
            $c.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
            $c.Width = 140
            foreach ($x in $Def.Choices) { [void]$c.Items.Add($x) }
            $match = @($Def.Choices | Where-Object { $_ -eq "$Value" })
            if ($match.Count) { $c.SelectedItem = $match[0] }
        }
        'date' {
            $c = New-Object System.Windows.Forms.DateTimePicker
            $c.Format = [System.Windows.Forms.DateTimePickerFormat]::Short
            $c.Width = 140
            $d = [DateTime]::MinValue
            if ([DateTime]::TryParseExact("$Value", 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$d)) { $c.Value = $d }
        }
        default { $c = New-Object System.Windows.Forms.TextBox; $c.Width = 340; $c.Text = (@($Value) -join ', ') }
    }
    $c.Anchor = [System.Windows.Forms.AnchorStyles]::Left
    $c
}

function Read-SettingControl($Def, $Control) {
    switch ($Def.Type) {
        'int'    { return [int]$Control.Value }
        'bool'   { return [bool]$Control.Checked }
        'choice' { return "$($Control.SelectedItem)" }
        'date'   { return $Control.Value.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) }
    }
    , @("$($Control.Text)" -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# Settings window for a script file. Returns @{ Changes } after a save with changes, otherwise $null
# A small round "?" button: its text opens in a window
function New-HelpButton([string]$Title, [string]$Text) {
    $b = New-Button
    $b.Text = '?'
    $b.Size = New-Object System.Drawing.Size 24, 24
    $b.Margin = New-Object System.Windows.Forms.Padding 6, 4, 3, 4
    $b.Anchor = [System.Windows.Forms.AnchorStyles]::Left
    $b.TabStop = $false
    $b.Tag = @{ Title = $Title; Text = $Text }
    $b.add_Click({ $h = $this.Tag; [void](Show-Dialog $h.Title $h.Text 'Information') })
    $b
}

# "О модуле": what a module does, behind a button with the Info icon (as «Об утилите» in the menu)
# and a caption (2026-12-19: a bare "?" did not say what it opens). In the settings of a module and
# in the rows of «Об утилите»
function New-ModuleInfoButton([string]$Name, [string]$Text) {
    $b = New-Button
    $b.Text = 'О модуле'
    $b.AutoSize = $true
    $b.TabStop = $false
    try { $b.Image = Get-CachedIcon 0xE946 (Get-IconColor $null) (Get-ButtonIconSize) } catch { }
    $b.Tag = @{ Title = "О модуле: $Name"; Text = $Text }
    $b.add_Click({ $h = $this.Tag; [void](Show-Dialog $h.Title $h.Text 'Information') })
    $b.Anchor = [System.Windows.Forms.AnchorStyles]::Left
    $b
}

function Show-Settings([string]$Title, [string]$Path, $Defs, [string]$Note) {
    if (-not (Test-Path -LiteralPath $Path)) { [void](Repair-SettingsFiles) }
    if (-not (Test-Path -LiteralPath $Path)) { Show-Error "Нет файла $Path и его не удалось создать"; return $null }
    $values = Read-SettingsFrom $Path (Get-ValueDefs $Defs)

    $f = New-Form $Title
    $f.AutoSize = $true
    $f.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $grid = New-Object System.Windows.Forms.TableLayoutPanel
    $grid.ColumnCount = 3   # label, value, "?"
    $grid.AutoSize = $true
    $grid.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
    $grid.Padding = New-Object System.Windows.Forms.Padding 12
    $grid.RowCount = @($Defs).Count + 2
    $rows = New-Object System.Collections.Generic.List[object]
    $row = 0
    $vi = 0
    foreach ($d in @($Defs)) {
        if ($d.ContainsKey('Header')) {
            # a TextBlock as the labels below: a Label draws its text a few pixels to the right (28.12.2026)
            $h = New-TextBlock $d.Header 330 (New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)) $false
            $h.Margin = New-Object System.Windows.Forms.Padding 3, 10, 3, 4
            $grid.Controls.Add($h, 0, $row); $grid.SetColumnSpan($h, 3); $row++
            continue
        }
        $v = $values[$vi]
        $vi++
        $found = $null -ne $v
        $text = if ($found) { $d.Label } else { "$($d.Label) (не найдено в файле)" }
        $label = New-TextBlock $text 330 $f.Font
        $label.Anchor = [System.Windows.Forms.AnchorStyles]::Left
        $label.Margin = New-Object System.Windows.Forms.Padding 3, 6, 12, 6
        $c = New-SettingControl $d $v
        if (-not $found) { $c.Enabled = $false }
        $grid.Controls.Add($label, 0, $row); $grid.Controls.Add($c, 1, $row)
        if ($d.Help) { $grid.Controls.Add((New-HelpButton $d.Label $d.Help), 2, $row) }
        $row++
        $rows.Add(@{ Def = $d; Control = $c; Found = $found })
    }
    $buttons = New-Object System.Windows.Forms.FlowLayoutPanel
    $buttons.AutoSize = $true
    $buttons.FlowDirection = [System.Windows.Forms.FlowDirection]::RightToLeft
    $buttons.Anchor = [System.Windows.Forms.AnchorStyles]::Right
    $buttons.Margin = New-Object System.Windows.Forms.Padding 3, 12, 3, 3
    $cancel = New-Button
    $cancel.Text = 'Отмена'; $cancel.AutoSize = $true; $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $ok = New-Button
    $ok.Text = 'Сохранить'; $ok.AutoSize = $true; $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $buttons.Controls.Add($cancel); $buttons.Controls.Add($ok)
    if ($Note) {
        # what the module does: a button with the Info icon (as «Об утилите» in the menu) and a caption,
        # at the left of the bottom row (2026-12-19: a bare "?" there did not say what it opens)
        $help = New-ModuleInfoButton ($Title -replace '^Настройки:\s*', '') $Note
        $help.Margin = New-Object System.Windows.Forms.Padding 3, 12, 3, 3
        $grid.Controls.Add($help, 0, $row)
    }
    $grid.Controls.Add($buttons, 1, $row); $grid.SetColumnSpan($buttons, 2)
    $f.Controls.Add($grid)
    $f.AcceptButton = $ok; $f.CancelButton = $cancel
    Set-ControlTheme $f

    $result = $null
    while ($f.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $saveDefs = @()
        $saveValues = New-Object System.Collections.Generic.List[object]
        foreach ($r in $rows) {
            if (-not $r.Found) { continue }
            $saveDefs += $r.Def
            $saveValues.Add((Read-SettingControl $r.Def $r.Control))
        }
        $res = Save-SettingsTo $Path $saveDefs $saveValues.ToArray()   # files read again: they may have changed meanwhile
        if ($res.Error) { Show-Error "Не сохранено: $($res.Error)"; continue }
        if (@($res.Changes).Count) { $result = @{ Changes = @($res.Changes) } }
        break
    }
    $f.Dispose()
    $result
}

# ---------- actions ----------

function Invoke-ScriptAction($S, [string]$Action) {
    switch ($Action) {
        'install' {
            $rights = if ($S.RunLevel -eq 'Highest') { ', с правами администратора' } else { '' }
            $when = if ($S.Periodic) { "проверка при входе в Windows и раз в $(Get-TaskHours $S) ч" } else { 'запуск при входе в Windows' }
            $now = if ($S.Periodic) { 'проверить сейчас' } else { "запустить $($S.File)" }
            if (-not (Confirm-Action "Создать задачу «$($S.Task)» ($when$rights) и $($now)?")) { return }
            Install-Script $S; $note = if ($S.Periodic) { 'Установлен, проверка запущена' } else { 'Установлен и запущен' }
        }
        'install-off' {
            if (-not (Confirm-Action "Создать задачу «$($S.Task)» выключенной?`n`n$($S.File) не запустится ни сейчас, ни при входе в Windows, пока вы не выберете в меню «Включить и запустить».")) { return }
            Install-Script $S -Disabled; $note = 'Установлен выключенным: не работает, пока не включите'
        }
        'enable'  { Enable-Script $S; $note = if ($S.Periodic) { 'Включён, проверка запущена' } else { 'Включён и запущен' } }
        'disable' { Disable-Script $S; $note = if ($S.Periodic) { 'Выключен: проверок больше не будет' } else { 'Выключен: остановлен и не запустится при входе' } }
        'restart' { Restart-Script $S; $note = 'Запущен' }
        'check'   { Start-Script $S; $note = 'Проверка запущена' }
        'remove' {
            if (-not (Confirm-Action "Остановить $($S.File) и удалить задачу «$($S.Task)»?`n`nФайл скрипта останется в папке, задачу можно создать заново из этого меню.")) { return }
            Remove-Script $S; $note = 'Задача удалена'
        }
    }
    Write-TrayLog "$($S.Name): $note"
    Show-Note $S.Name $note
    Update-Status
}

# The version a running module wrote at its start, $null if it is not from one of these processes
function Get-RunningVersion($S, $Processes) {
    try {
        $w = ([IO.File]::ReadAllText((Join-Path $LogDir "$($S.Id).running"))).Trim() -split ' ', 2
        if ($w.Count -eq 2 -and @($Processes | Where-Object { [int]$_.ProcessId -eq [int]$w[0] }).Count) { return $w[1] }
    } catch { }
    $null
}

# A script running from a file older than the one now in its folder (2026-12-13: after the update of
# 10.12 Auto Mode kept the old code until the next restart of Windows) is restarted, and that goes
# into the log. The version it runs is in Logs\<Id>.running ("<pid> <version>", written by the module at
# its start, since 2026-12-22.1). Not there or of another process: a copy older than that - its version,
# if known, is the last "Запущен (версия X)" in the log. (Before, with the log cleared, the time of the
# file decided, and the time in a zip could be hours off: Bluetooth Helper might stay old.) Periodic scripts start anew for every check: not them
function Update-OutdatedScripts {
    $tail = $null
    foreach ($s in $Scripts) {
        if ($s.Periodic) {
            # a task registered before 2026-12-17 runs with a console window that flashes: registered
            # again with conhost --headless (on/off kept)
            try {
                $task = Get-ScheduledTask -TaskName $s.Task -ErrorAction Stop
                $arg = "$(@($task.Actions)[0].Arguments)"
                if ($arg -and $arg -notmatch '^--headless ') {
                    Register-TaskFor $s -Disabled:("$($task.State)" -eq 'Disabled')
                    Write-TrayLog "$($s.Name): задача перерегистрирована без окна консоли"
                }
            } catch { }
            continue
        }
        $procs = @(Get-ScriptProcesses $s)
        if (-not $procs.Count) { continue }
        $path = Get-ScriptPath $s
        $fileVer = Get-FileVersion $path
        $why = $null
        $runVer = Get-RunningVersion $s $procs
        if ($runVer) {
            if ($fileVer -and $runVer -ne $fileVer) { $why = "работал в версии $runVer, перезапущен с версией $fileVer" }
        } else {
            # started within the last minute: may not have written it yet
            $started = $null
            try { $started = @($procs | ForEach-Object { (Get-Process -Id ([int]$_.ProcessId) -ErrorAction Stop).StartTime } | Sort-Object)[0] } catch { }
            if ($started -and ((Get-Date) - $started).TotalSeconds -lt 60) { continue }
            if ($null -eq $tail) { $tail = @(Read-LogTail $LogFile 3000) }
            foreach ($l in $tail) { if ("$l" -match "\[$([regex]::Escape($s.LogTag))\] Запущен \(версия ([^)]+)\)") { $runVer = $Matches[1] } }
            $why = "работал в $(if ($runVer -and $runVer -ne $fileVer) { "версии $runVer" } else { 'старой версии' }), перезапущен$(if ($fileVer) { " с версией $fileVer" })"
        }
        if (-not $why) { continue }
        Restart-Script $s
        Write-TrayLog "$($s.Name) $why"
    }
}

function Edit-ScriptSettings($S) {
    $r = Show-Settings "Настройки: $($S.Name)" (Get-ModuleSettingsFile $S.Id) $SettingDefs[$S.Id] $SettingNotes[$S.Id]
    if (-not $r) { return }
    if ($S.Periodic) {
        $task = Get-TaskInfo $S.Task
        if ($task) {   # the period lives in the task: registered again (on/off kept)
            $off = "$($task.State)" -eq 'Disabled'
            Register-TaskFor $S -Disabled:$off
            # a check right away with the new settings (2026-12-13: after turning Microsoft 365 Copilot
            # on, the first check came 12 hours later)
            if (-not $off) { Start-Script $S }
            Write-TrayLog "$($S.Name): проверка раз в $(Get-TaskHours $S) ч$(if (-not $off) { ', проверка с новыми настройками запущена' })"
            Show-Note $S.Name $(if ($off) { 'Настройки сохранены' } else { 'Настройки сохранены, проверка запущена' })
            return
        }
        Show-Note $S.Name 'Настройки сохранены'
        return
    }
    if ((Get-AllStates)[$S.Id] -eq 'running') { Restart-Script $S; Show-Note $S.Name 'Настройки сохранены, скрипт перезапущен'; Update-Status }
    else { Show-Note $S.Name 'Настройки сохранены' }
}

function Edit-TraySettings {
    $r = Show-Settings 'Настройки утилиты' $TraySettingsFile $SettingDefs.Tray $SettingNotes.Tray
    if (-not $r) { return }
    $now = Read-SettingsFrom $TraySettingsFile (Get-ValueDefs $SettingDefs.Tray)
    if ($now[0]) { $script:Theme = "$($now[0])" }   # the menu and new windows take it at once
    Show-Note 'Настройки сохранены' (@($r.Changes) -join '; ')
}

function Start-Report([string]$Path, [string]$Arguments) {
    if (-not (Test-Path -LiteralPath $Path)) { throw "Нет файла $Path" }
    $a = "-NoProfile -ExecutionPolicy Bypass -File `"$Path`""
    if ($Arguments) { $a += " $Arguments" }
    Start-Process powershell.exe -ArgumentList $a
    Write-TrayLog ("Запущен $(Split-Path $Path -Leaf) $Arguments").TrimEnd()
}

function Invoke-Cleanup {
    $Path = Get-ModuleFile 'Cleanup'
    $choice = Get-CleanChoice (Get-ModuleSettingsFile 'Cleanup')
    if (-not $choice) { throw "Не удалось прочитать настройки в $(Get-ModuleSettingsFile 'Cleanup')" }
    $text = Format-CleanConfirm $choice
    if (-not $text) { Show-Error 'В настройках очистки ничего не выбрано: «Очистка мусора» -> «Настройки...».'; return }
    if (Confirm-Action $text) { Start-Report $Path '' }
}

# ---------- the one log in a window ----------

$ReportShownLines = 3000   # the window shows the end of the log; the whole file opens in Notepad
$ClearConfirm = "Очистить лог утилиты?`n`nУдалятся все его записи: и утилиты, и скопированных в него событий Windows. События, которые были до очистки, обратно не добавятся, новые будут появляться как обычно."
$ClearWindowsCheck = 'Также очистить журналы Windows'
$WindowsClearConfirm = "Вы уверены, что хотите очистить журналы Windows?`n`nВ Просмотре событий будут удалены все записи журналов «Система», «Приложение» и журнала Wi-Fi (WLAN-AutoConfig). Это необратимо: история сбоев, синих экранов, отключений Wi-Fi и падений программ пропадёт, и по ней уже нельзя будет искать причину проблем."

# The note under the log in its window: adding events, their error, or how much is shown
function Set-ReportNote($Note) {
    if (-not $Note -or $Note.IsDisposed) { return }
    $Note.Text = if (Test-ReportRunning) { 'Добавляются новые события Windows...' }
        elseif ($global:ReportError) { "События Windows не добавлены: $(Limit-Text $global:ReportError 120)" }
        else { "Показаны последние $ReportShownLines строк; весь файл - в Блокноте" }
}

# Adds the new events of Windows in the background; the window shows the log again when they are in
function Update-ReportWindow($Box, $Note) {
    [void](Start-ReportUpdate)
    Set-ReportNote $Note
}

function Get-ReportText { (@(Read-LogTail $LogFile $ReportShownLines) -join "`r`n") }

# The caret goes to the start of the last line, not to its end: the window scrolls to the caret sideways
# too, and with a long last line opened at its right end (26.12.2026)
function Get-LastLineStart([string]$Text) { $Text.LastIndexOf("`n") + 1 }

function Set-ReportBox($Box) {
    $Box.Text = Get-ReportText
    # not SelectionStart: that keeps the length of the selection, and a box selects everything when it first
    # gets the focus - the last line stayed selected and its end was shown (29.12.2026)
    $Box.Select((Get-LastLineStart $Box.Text), 0)
    $Box.ScrollToCaret()
}

# The log in a window (not modal): the newest lines at the bottom; Обновить (adds the new events first),
# Очистить лог, the whole file in Notepad
function Show-ReportLog {
    $f = New-Form "Отчёты: лог утилиты и событий Windows ($LogFile)"
    $f.Width = 1150; $f.Height = 650
    $box = New-Object System.Windows.Forms.TextBox
    $box.Multiline = $true; $box.ReadOnly = $true; $box.WordWrap = $false
    $box.ScrollBars = [System.Windows.Forms.ScrollBars]::Both
    $box.BackColor = [System.Drawing.SystemColors]::Window
    $box.Font = New-Object System.Drawing.Font('Consolas', 9.5)
    $box.Dock = [System.Windows.Forms.DockStyle]::Fill
    $box.Text = Get-ReportText
    $bar = New-Object System.Windows.Forms.FlowLayoutPanel
    $bar.Dock = [System.Windows.Forms.DockStyle]::Bottom
    $bar.AutoSize = $true
    $bar.Padding = New-Object System.Windows.Forms.Padding 6
    $specs = @(
        @{ Text = 'Обновить'; Glyph = 0xE72C; Click = { $b = $this.Tag; Invoke-Safely { Set-ReportBox $b.Box; Update-ReportWindow $b.Box $b.Note } } }
        @{ Text = 'Очистить лог'; Glyph = 0xE74D; Click = { $b = $this.Tag; Invoke-Safely { if (Invoke-ClearLog) { Set-ReportBox $b.Box } } } }
        @{ Text = 'Открыть в Блокноте'; Glyph = 0xE70F; Click = { Invoke-Safely { Start-Process notepad.exe -ArgumentList "`"$LogFile`"" } } }
        @{ Text = 'Папка лога'; Glyph = 0xE838; Click = { Invoke-Safely { Start-Process explorer.exe -ArgumentList "`"$LogDir`"" } } }
    )
    $note = New-Object System.Windows.Forms.Label
    $ui = @{ Box = $box; Note = $note }
    foreach ($s in $specs) {
        $b = New-Button
        $b.Text = $s.Text; $b.AutoSize = $true; $b.MinimumSize = New-Object System.Drawing.Size 120, 30; $b.Tag = $ui
        # icons like on the buttons of «Об утилите» and in the menu (Refresh, Delete, Edit, FolderOpen; 2026-12-09.4)
        try { $b.Image = Get-CachedIcon $s.Glyph (Get-IconColor $null) (Get-ButtonIconSize) } catch { }
        $b.add_Click($s.Click)
        $bar.Controls.Add($b)
    }
    $note.AutoSize = $true
    $note.Margin = New-Object System.Windows.Forms.Padding 12, 9, 3, 3
    $bar.Controls.Add($note)
    $f.Controls.Add($box)
    $f.Controls.Add($bar)
    $box.BringToFront()   # docked last: fills what the buttons leave
    Set-ControlTheme $f
    $f.Tag = $box
    $f.add_Shown({ Set-ReportBox $this.Tag })
    $global:ReportWindows.Add($ui)
    Update-ReportWindow $box $note   # the log is shown at once; the new events come in a few seconds
    $f.add_FormClosed({ $this.Dispose() })
    $f.Show()
}

# Clears the log of the utility; with the box ticked also the journals of Windows, after one more
# question (it can not be undone; "Нет" there cancels everything). $true if cleared
function Invoke-ClearLog {
    if (Test-ReportRunning) { Show-Note 'Отчёты' 'Сейчас добавляются события Windows: попробуйте очистить лог через несколько секунд'; return $false }
    $r = Show-Dialog $AppName $ClearConfirm 'Question' -YesNo -Check $ClearWindowsCheck
    if ($r -ne [System.Windows.Forms.DialogResult]::Yes) { return $false }
    $windows = $script:DialogChecked
    if ($windows -and -not (Confirm-Action $WindowsClearConfirm)) { return $false }
    Clear-ReportLog
    if ($windows) {
        $res = Clear-WindowsLogs
        if ($res.Failed.Count) { Show-Error "Не все журналы Windows очищены:`n$($res.Failed -join "`n")" }
        else { Show-Note 'Отчёты' 'Лог утилиты и журналы Windows очищены' }
    }
    $true
}

# Every minute: an enabled script that has not been running for 1.5 min turns the icon red
$StoppedSince = @{}
$LastProblems = ''
# A notification when Copilot Auto Delete removed Copilot since the last look (its last line in the log)
function Update-CopilotNote {
    $last = Get-LastTagged 'Copilot Auto Delete'
    if ($null -eq $script:CopilotSeen) { $script:CopilotSeen = "$last"; return }   # what was there at start: no notification
    if ("$last" -eq $script:CopilotSeen) { return }
    $script:CopilotSeen = "$last"
    if ("$last" -match '\] Удал[её]н[аы]? ') { Show-Note 'Copilot Auto Delete' 'Windows снова установила Copilot - он удалён.' }
    elseif ("$last" -match '\] ОШИБКА') { Show-Note 'Copilot Auto Delete' 'Не удалось удалить Copilot: подробности в логе.' 'Warning' }
}

# "Поднять Bluetooth": Bluetooth-Helper.ps1 -Restore in a hidden process of its own (up to 40 s); it writes
# what came of it into the log, Watch-BluetoothRestore shows that line as a notification
$global:BluetoothProc = $null
function Start-BluetoothRestore {
    if ($global:BluetoothProc) { Show-Note 'Bluetooth' 'Bluetooth уже поднимается, подождите.'; return }
    if ($null -eq $script:BluetoothSeen) { [void](Update-BluetoothNote) }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
    $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$(Get-ModuleFile 'BluetoothHelper')`" -Restore"
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $global:BluetoothProc = [System.Diagnostics.Process]::Start($psi)
    Show-Note 'Bluetooth' 'Поднимаю Bluetooth, это займёт до минуты.'
}

function Watch-BluetoothRestore {
    $p = $global:BluetoothProc
    if (-not $p -or -not $p.HasExited) { return }
    $global:BluetoothProc = $null
    $failed = $p.ExitCode -ne 0
    $p.Dispose()
    if (-not (Update-BluetoothNote) -and $failed) { Show-Note 'Bluetooth' 'Не удалось поднять Bluetooth: подробности в логе.' 'Warning' }
}

# A notification when Bluetooth Helper saw the Bluetooth adapter gone for a minute (2026-12-21: after a
# firmware crash, BTHUSB 17, it usually comes back by itself in seconds; when not - a restart helps)
function Get-BluetoothNote([string]$Line) {   # @{ Text; Kind }, $null: not worth a notification
    $reboot = 'Перезагрузите ноутбук; не поможет - выключите его, отключите зарядку и подержите кнопку питания 30 с.'
    if ($Line -match '\] Bluetooth не поднялся сам') { return @{ Text = "Bluetooth отвалился, поднять его не удалось. $reboot"; Kind = 'Warning' } }
    if ($Line -match 'не вернулся за минуту - поднимите') { return @{ Text = 'Bluetooth отвалился и не вернулся за минуту. Меню значка -> Bluetooth Helper -> «Поднять Bluetooth».'; Kind = 'Warning' } }
    if ($Line -match '\] Поднятие вручную -> не удалось: (.+)$') { return @{ Text = "Bluetooth не поднялся: $($Matches[1]).$(if ($Matches[1] -match 'не появился|перезагрузке') { " $reboot" })"; Kind = 'Warning' } }
    if ($Line -match '\] Поднятие вручную -> (.+)$') { return @{ Text = "$($Matches[1])."; Kind = 'Info' } }
    if ($Line -match '\] Автопопытка .* -> Bluetooth снова работает') { return @{ Text = 'Bluetooth отваливался, модуль поднял его сам.'; Kind = 'Info' } }
    if ($Line -match '\] .*не удалось включить Bluetooth') { return @{ Text = 'Bluetooth не включился: подробности в логе. Попробуйте включить его в быстрых настройках.'; Kind = 'Warning' } }
    $null
}

function Update-BluetoothNote {   # $true if a notification was shown
    $last = Get-LastTagged 'Bluetooth Helper'
    if ($null -eq $script:BluetoothSeen) { $script:BluetoothSeen = "$last"; return $false }   # what was there at start: no notification
    if ("$last" -eq $script:BluetoothSeen) { return $false }
    $script:BluetoothSeen = "$last"
    $n = Get-BluetoothNote "$last"
    if (-not $n) { return $false }
    Show-Note 'Bluetooth' $n.Text $n.Kind
    $true
}

# -Known: by the states just read in the background, else they are read now
function Update-Status([switch]$Known) {
    Invoke-Quietly { Update-CopilotNote }
    Invoke-Quietly { [void](Update-BluetoothNote) }
    $states = if ($Known) { $global:StateCache.States } else { Get-AllStates }
    $problems = @()
    foreach ($one in $Scripts) {
        if ($states[$one.Id] -ne 'stopped') { $script:StoppedSince.Remove($one.Id); continue }
        if (-not $script:StoppedSince.ContainsKey($one.Id)) { $script:StoppedSince[$one.Id] = Get-Date }
        if (((Get-Date) - $script:StoppedSince[$one.Id]).TotalSeconds -ge 90) { $problems += $one.Short }
    }
    $now = $problems -join ', '
    if ($now -ne $script:LastProblems) {
        if ($now) {
            Write-TrayLog "Не запущен: $now"
            Show-Note 'Скрипт не работает' "Не запущено: $now. Меню значка -> скрипт -> Запустить; причина обычно в его логе." 'Warning'
        } else {
            Write-TrayLog 'Включённые скрипты снова работают'
        }
        $script:LastProblems = $now
    }
    $Tray.Icon = if ($now) { $IconWarn } else { $IconOk }
    $Tray.Text = Format-TrayTip $now
}

# Closes the utility; $Why is its last line in the log (2026-12-13: one line, not "Закрыта из меню"
# and then "Закрыта")
$ExitWhy = $null
function Exit-Tray([string]$Why) {
    $script:ExitWhy = $Why
    $Tray.Visible = $false
    [System.Windows.Forms.Application]::Exit()
}

# ---------- the menu (built anew each time it opens, from the last known states; then they are read again) ----------

function Add-Item($Items, [string]$Text, [scriptblock]$OnClick, $Tag, [bool]$Enabled = $true) {
    $item = [System.Windows.Forms.ToolStripMenuItem]::new($Text)
    $item.Tag = $Tag
    $item.Enabled = $Enabled
    if ($OnClick) { $item.add_Click($OnClick) }
    [void]$Items.Add($item)
    $item
}

function Add-Separator($Items) { [void]$Items.Add([System.Windows.Forms.ToolStripSeparator]::new()) }

# ---------- menu icons ----------

# Glyph by the start of the item's text (first match wins): P pattern, G code point in Segoe Fluent
# Icons / MDL2 (hashtables: arrays of arrays would be flattened by @())
$IconRules = @(
    @{ P = '^G-Helper Auto Mode'; G = -1 }            # drawn: a lightning bolt in a circular arrow (New-EnergyBitmap)
    @{ P = '^Bluetooth Helper'; G = -3 }              # drawn: the Bluetooth sign on a shield (New-BluetoothShieldBitmap)
    @{ P = '^Поднять Bluetooth'; G = -2 }             # drawn: the Bluetooth sign in the Refresh arrow (New-BluetoothBitmap)
    @{ P = '^Copilot Auto Delete'; G = -4 }           # drawn: a bin with an open slanted frame (New-CopilotBinBitmap)
    @{ P = '^Отчёты'; G = 0xE9F9 }                    # ReportDocument
    @{ P = '^Очистка мусора'; G = 0xEA99 }            # Broom
    @{ P = '^Открыть папку'; G = 0xE838 }             # FolderOpen
    @{ P = '^Настройки'; G = 0xE713 }                 # Settings
    @{ P = '^Об утилите'; G = 0xE946 }                # Info
    @{ P = '^Закрыть утилиту'; G = 0xE7E8 }           # PowerButton
    @{ P = '^Нет файла|: нет файла'; G = 0xE783 }     # Error
    @{ P = '^Перезапустить$'; G = 0xE72C }            # Refresh
    @{ P = '^(Запустить|Включить)'; G = -5 }          # drawn: Play in a circle (New-CircleBitmap)
    @{ P = '^Выключить'; G = -6 }                     # drawn: Stop in a circle (New-CircleBitmap)
    @{ P = '^Установить'; G = 0xE896 }                # Download
    @{ P = '^(Удалить|Очистить)'; G = 0xE74D }        # Delete
    @{ P = '^Лог'; G = 0xE81C }                       # History
    @{ P = '^(Последняя запись|Последняя проверка|Проверка при входе)'; G = 0xE823 }   # Recent (clock)
    @{ P = '^Проверить сейчас'; G = -5 }              # Play in a circle
    @{ P = '^Посчитать'; G = 0xE8EF }                 # Calculator
    @{ P = '^Старые компоненты'; G = 0xE7B8 }         # Package
    @{ P = '^Открыть «Очистку'; G = 0xEDA2 }          # HardDrive
)

# The glyph for an item's text, 0 if none
function Get-IconGlyph([string]$Text) {
    foreach ($rule in $IconRules) { if ($Text -match $rule.P) { return [int]$rule.G } }
    0
}

# 'ok', 'warn', 'off' for a script item by the state in its text; $null for other items
function Get-IconState([string]$Text) {
    if ($Text -notmatch ': (работает|не запущен|выключен|не установлен|включён)$') { return $null }
    switch ($Matches[1]) {
        'не запущен' { return 'warn' }
        { $_ -in 'выключен', 'не установлен' } { return 'off' }
    }
    'ok'
}

# The family of the Windows icon font (Windows 11: Segoe Fluent Icons), $null if there is none
$IconFamily = $null
$IconFamilyTried = $false
function Get-IconFamily {
    if (-not $script:IconFamilyTried) {
        $script:IconFamilyTried = $true
        foreach ($name in 'Segoe Fluent Icons', 'Segoe MDL2 Assets') {
            try { $script:IconFamily = [System.Drawing.FontFamily]::new($name); break } catch { }   # throws if not installed
        }
    }
    $script:IconFamily
}

function Get-IconColor([string]$State) {
    $dark = Test-Dark
    switch ($State) {
        'ok'     { if ($dark) { return [System.Drawing.Color]::FromArgb(108, 203, 95) } else { return [System.Drawing.Color]::FromArgb(16, 124, 16) } }
        'warn'   { if ($dark) { return [System.Drawing.Color]::FromArgb(252, 160, 70) } else { return [System.Drawing.Color]::FromArgb(202, 80, 16) } }
        'off'    { return [System.Drawing.Color]::FromArgb(140, 140, 140) }
        'accent' { return [System.Drawing.Color]::FromArgb(242, 140, 40) }
    }
    if ($dark) { [System.Drawing.Color]::FromArgb(220, 220, 220) } else { [System.Drawing.Color]::FromArgb(64, 64, 64) }
}

# All menu icons look the same size: the glyphs of the font fill their box differently (the Energy
# Saver icon looked smaller, 05.12.2026), so every outline is scaled by its own bounds to the same
# size - the longer side $IconFill of the icon - centred and moved to whole pixels
$IconFill = 0.875

# Free pixels before an icon $Length long in a square of $Size
function Get-IconEdge([int]$Size, [double]$Length) { [Math]::Floor(($Size - $Length) / 2 + 0.5) }

# An outline as a crisp icon: scaled and centred as above, filled with anti-aliasing with pixel edges
# on whole coordinates. Disposes the path
function ConvertTo-IconBitmap($Path, [System.Drawing.Color]$Color, [int]$Size) {
    $b = $Path.GetBounds()
    if ($b.Width -le 0 -or $b.Height -le 0) { $Path.Dispose(); return $null }
    $scale = [Math]::Round($Size * $IconFill) / [Math]::Max($b.Width, $b.Height)
    # the edge of the icon on a whole pixel, not the shift: with the shift rounded the icons of one size stood
    # up to a pixel apart (29.12.2026)
    $dx = (Get-IconEdge $Size ($b.Width * $scale)) - $b.X * $scale
    $dy = (Get-IconEdge $Size ($b.Height * $scale)) - $b.Y * $scale
    $Path.Transform([System.Drawing.Drawing2D.Matrix]::new([float]$scale, 0, 0, [float]$scale, [float]$dx, [float]$dy))
    $bmp = [System.Drawing.Bitmap]::new($Size, $Size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $brush = [System.Drawing.SolidBrush]::new($Color)
    $g.FillPath($brush, $Path)
    $brush.Dispose(); $g.Dispose(); $Path.Dispose()
    $bmp
}

# A glyph of the icon font as an icon: its outline (not DrawString: thin strokes came out blurry and
# ragged, 2026-12-01.5)
function New-GlyphBitmap([int]$Glyph, [System.Drawing.Color]$Color, [int]$Size) {
    $family = Get-IconFamily
    if (-not $family) { return $null }
    $path = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $path.AddString([string][char]$Glyph, $family, 0, [float]$Size, [System.Drawing.PointF]::new(0, 0), [System.Drawing.StringFormat]::GenericTypographic)
    ConvertTo-IconBitmap $path $Color $Size
}

# A circular arrow, the frame of the Auto Mode icon: it runs counterclockwise with its head at the right,
# pointing up. On a 24-unit grid with strokes as thick as those of the font's icons at that size
function New-ArrowRing {
    $path = [System.Drawing.Drawing2D.GraphicsPath]::new([System.Drawing.Drawing2D.FillMode]::Winding)
    $r = 9.0; $c = 12.0; $endDeg = -14.0
    # the ring: from the top (-74 deg) counterclockwise around to the right
    $ring = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $ring.AddArc([float]($c - $r), [float]($c - $r), [float](2 * $r), [float](2 * $r), -74, -300)
    $pen = [System.Drawing.Pen]::new([System.Drawing.Color]::Black, 1.9)
    $ring.Widen($pen)
    $pen.Dispose()
    $path.AddPath($ring, $false)
    $ring.Dispose()
    # the arrowhead at the end of the ring: its base across the ring, its tip along the way round
    $t = $endDeg * [Math]::PI / 180
    $ex = $c + $r * [Math]::Cos($t); $ey = $c + $r * [Math]::Sin($t)
    $ux = [Math]::Cos($t); $uy = [Math]::Sin($t)     # outward
    $dx = [Math]::Sin($t); $dy = -[Math]::Cos($t)    # the way round (counterclockwise on screen)
    $path.AddPolygon([System.Drawing.PointF[]]@(
        [System.Drawing.PointF]::new([float]($ex + 2.7 * $ux), [float]($ey + 2.7 * $uy)),
        [System.Drawing.PointF]::new([float]($ex - 2.7 * $ux), [float]($ey - 2.7 * $uy)),
        [System.Drawing.PointF]::new([float]($ex + 3.8 * $dx), [float]($ey + 3.8 * $dy))))
    ,$path
}

# The Auto Mode icon (no such glyph in the font): a lightning bolt inside the circular arrow
function New-EnergyBitmap([System.Drawing.Color]$Color, [int]$Size) {
    $path = New-ArrowRing
    $bolt = @(@(13.6, 5.8), @(7.9, 13.1), @(11.3, 13.1), @(10.4, 18.2), @(16.1, 10.9), @(12.7, 10.9))
    $path.AddPolygon([System.Drawing.PointF[]]@($bolt | ForEach-Object { [System.Drawing.PointF]::new([float]$_[0], [float]$_[1]) }))
    ConvertTo-IconBitmap $path $Color $Size
}

# Adds the outline of a line drawn along $Line (a path, disposed) to $Path. The lines are left open, also
# where they come back to their start: then what they enclose surely stays empty
function Add-Stroke($Path, $Line, [float]$Width, [switch]$Round) {
    $pen = [System.Drawing.Pen]::new([System.Drawing.Color]::Black, $Width)
    if ($Round) {
        $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round; $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
        $pen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    }
    $Line.Widen($pen)
    $pen.Dispose()
    $Path.AddPath($Line, $false)
    $Line.Dispose()
}

# A path of straight lines through $Points (pairs of numbers)
function New-LinePath($Points) {
    $p = [System.Drawing.Drawing2D.GraphicsPath]::new([System.Drawing.Drawing2D.FillMode]::Winding)
    $p.AddLines([System.Drawing.PointF[]]@($Points | ForEach-Object { [System.Drawing.PointF]::new([float]$_[0], [float]$_[1]) }))
    ,$p
}

# The Bluetooth sign in the middle of the 24-unit grid, 10.8 high
function New-BluetoothSign { ,(New-LinePath @(@(8.7, 9.3), @(15.3, 14.7), @(12.0, 17.4), @(12.0, 6.6), @(15.3, 9.3), @(8.7, 14.7))) }

# The icon of "Поднять Bluetooth": the Bluetooth sign inside a clockwise arrow, drawn as the Refresh icon of
# the font beside it: the same size and thickness (the ring of Auto Mode was too thick there, 29.12.2026)
function New-BluetoothBitmap([System.Drawing.Color]$Color, [int]$Size) {
    $path = [System.Drawing.Drawing2D.GraphicsPath]::new([System.Drawing.Drawing2D.FillMode]::Winding)
    $ring = [System.Drawing.Drawing2D.GraphicsPath]::new([System.Drawing.Drawing2D.FillMode]::Winding)
    $ring.AddArc([float]2.6, [float]2.6, [float]18.8, [float]18.8, [float]0, [float]333)
    Add-Stroke $path $ring 1.2 -Round
    Add-Stroke $path (New-LinePath @(@(20.4, 3.2), @(20.4, 7.7), @(15.9, 7.7))) 1.2 -Round
    $sign = New-BluetoothSign
    $sign.Transform([System.Drawing.Drawing2D.Matrix]::new([float]0.9, [float]0, [float]0, [float]0.9, [float]1.2, [float]1.2))
    Add-Stroke $path $sign 1.2 -Round
    ConvertTo-IconBitmap $path $Color $Size
}

# The icon of Bluetooth Helper (28.12.2026): the Bluetooth sign on a shield
function New-BluetoothShieldBitmap([System.Drawing.Color]$Color, [int]$Size) {
    $path = [System.Drawing.Drawing2D.GraphicsPath]::new([System.Drawing.Drawing2D.FillMode]::Winding)
    $shield = [System.Drawing.Drawing2D.GraphicsPath]::new([System.Drawing.Drawing2D.FillMode]::Winding)
    $shield.AddLine([float]12, [float]1.8, [float]21, [float]5)
    $shield.AddLine([float]21, [float]5, [float]21, [float]11.5)
    $shield.AddBezier([float]21, [float]11.5, [float]21, [float]17, [float]17.3, [float]20.6, [float]12, [float]22.6)
    $shield.AddBezier([float]12, [float]22.6, [float]6.7, [float]20.6, [float]3, [float]17, [float]3, [float]11.5)
    $shield.AddLine([float]3, [float]11.5, [float]3, [float]5)
    $shield.AddLine([float]3, [float]5, [float]12, [float]1.8)
    Add-Stroke $path $shield 2.04 -Round   # as thick as the ring of Auto Mode once sized
    Add-Stroke $path (New-BluetoothSign) 1.4
    ConvertTo-IconBitmap $path $Color $Size
}

# The icon of Copilot Auto Delete (28.12.2026): a bin with an open slanted frame, from the author's own
# sketch. Not the logo of Copilot: that is a trade mark
function New-CopilotBinBitmap([System.Drawing.Color]$Color, [int]$Size) {
    $path = [System.Drawing.Drawing2D.GraphicsPath]::new([System.Drawing.Drawing2D.FillMode]::Winding)
    Add-Stroke $path (New-LinePath @(@(2, 5), @(22, 5))) 1.96 -Round   # as thick as the ring of Auto Mode once sized
    Add-Stroke $path (New-LinePath @(@(8.4, 5), @(8.4, 2.6), @(15.6, 2.6), @(15.6, 5))) 1.96 -Round
    Add-Stroke $path (New-LinePath @(@(4.4, 5), @(5.4, 22), @(18.6, 22), @(19.6, 5))) 1.96 -Round
    # thick slanted sides, a thin top and bottom, one half is the other turned round; all go round the same way, so that where they meet stays filled
    foreach ($part in @(
        @(@(7.5, 15.5), @(9.5, 15.5), @(13.2, 10.1), @(11.2, 10.1)),
        @(@(16.5, 11.7), @(14.5, 11.7), @(10.8, 17.1), @(12.8, 17.1)),
        @(@(11.2, 10.9), @(16.5, 10.9), @(16.5, 10.1), @(11.2, 10.1)),
        @(@(12.8, 16.3), @(7.5, 16.3), @(7.5, 17.1), @(12.8, 17.1)))) {
        $path.AddPolygon([System.Drawing.PointF[]]@($part | ForEach-Object { [System.Drawing.PointF]::new([float]$_[0], [float]$_[1]) }))
    }
    ConvertTo-IconBitmap $path $Color $Size
}

# Play or Stop inside a circle (29.12.2026), outlines as thick as those of the font's icons beside them
function New-CircleBitmap([string]$Sign, [System.Drawing.Color]$Color, [int]$Size) {
    $path = [System.Drawing.Drawing2D.GraphicsPath]::new([System.Drawing.Drawing2D.FillMode]::Winding)
    $ring = [System.Drawing.Drawing2D.GraphicsPath]::new([System.Drawing.Drawing2D.FillMode]::Winding)
    $ring.AddArc([float]2.6, [float]2.6, [float]18.8, [float]18.8, [float]0, [float]360)
    Add-Stroke $path $ring 1.2 -Round
    $points = if ($Sign -eq 'Play') { @(@(9.8, 7.8), @(16.8, 12), @(9.8, 16.2), @(9.8, 7.8)) } else { @(@(8.8, 8.8), @(15.2, 8.8), @(15.2, 15.2), @(8.8, 15.2), @(8.8, 8.8)) }
    Add-Stroke $path (New-LinePath $points) 1.2 -Round
    ConvertTo-IconBitmap $path $Color $Size
}

# Size of the icons at 100% scaling: 22 in the menus (16 and 20 looked small, 24 too big, 28.12.2026), 20 on the
# buttons. The tray icon keeps the size Windows asks for
function Get-ScaledSize([int]$Size) { [int][Math]::Round($Size * [Math]::Max(1.0, [System.Windows.Forms.SystemInformation]::SmallIconSize.Width / 16.0)) }
function Get-MenuIconSize { Get-ScaledSize 22 }
function Get-ButtonIconSize { Get-ScaledSize 20 }

# Icons drawn once and kept: glyph|colour|size -> bitmap (2026-12-09: every build drew them anew and
# the old ones were never freed)
$IconCache = @{}
function Get-CachedIcon([int]$Glyph, [System.Drawing.Color]$Color, [int]$Size) {
    $key = "$Glyph|$($Color.ToArgb())|$Size"
    if (-not $IconCache.ContainsKey($key)) {
        $IconCache[$key] = switch ($Glyph) {
            -1 { New-EnergyBitmap $Color $Size }
            -2 { New-BluetoothBitmap $Color $Size }
            -3 { New-BluetoothShieldBitmap $Color $Size }
            -4 { New-CopilotBinBitmap $Color $Size }
            -5 { New-CircleBitmap 'Play' $Color $Size }
            -6 { New-CircleBitmap 'Stop' $Color $Size }
            default { New-GlyphBitmap $Glyph $Color $Size }
        }
    }
    $IconCache[$key]
}

# Takes the cached icons off the items before they are disposed (an item may dispose its image)
function Clear-MenuImages($Items) {
    foreach ($item in @($Items)) {
        if ($item -isnot [System.Windows.Forms.ToolStripMenuItem]) { continue }
        $item.Image = $null
        if ($item.DropDownItems.Count) { Clear-MenuImages $item.DropDownItems }
    }
}

# Icons for the items (and submenus) of a menu
function Set-MenuIcons($Items, [int]$Size) {
    foreach ($item in @($Items)) {
        if ($item -isnot [System.Windows.Forms.ToolStripMenuItem]) { continue }
        $glyph = Get-IconGlyph $item.Text
        if ($glyph) {
            $state = Get-IconState $item.Text
            if (-not $state -and $item.Font.Bold) { $state = 'accent' }
            $bmp = Get-CachedIcon $glyph (Get-IconColor $state) $Size
            if ($bmp) { $item.Image = $bmp }
        }
        if ($item.DropDownItems.Count) {
            $item.DropDown.ImageScalingSize = [System.Drawing.Size]::new($Size, $Size)
            Set-MenuIcons $item.DropDownItems $Size
        }
    }
}

# The submenu of one script, by its state
function Add-ScriptItems($items, $one, [string]$state, $tail) {
    $hasFile = [IO.File]::Exists((Get-ScriptPath $one))
    $last = Format-LastEntry (Get-LastTagged $one.LogTag $tail)
    $info = @()
    if ($one.Periodic -and $state -ne 'missing') {
        $task = $global:StateCache.Tasks[$one.Task]
        $info += if ($task -and $task.LastRun) { "Последняя проверка: $($task.LastRun.ToString('dd.MM HH:mm')), дальше раз в $(Get-TaskHours $one) ч" } else { "Проверка при входе и раз в $(Get-TaskHours $one) ч" }
    }
    if ($last) { $info += $last }
    foreach ($line in $info) { [void](Add-Item $items $line $null $null $false) }
    if ($info.Count) { Add-Separator $items }
    if (-not $hasFile) { [void](Add-Item $items "Нет файла $($Modules[$one.Id])\$($one.File)" $null $null $false) }
    switch ($state) {
        'missing' {
            [void](Add-Item $items 'Установить и запустить (задача при входе в Windows)...' { $t = $this.Tag; Invoke-Safely { Invoke-ScriptAction $t 'install' } } $one $hasFile)
            [void](Add-Item $items 'Установить выключенным (не запускать)...' { $t = $this.Tag; Invoke-Safely { Invoke-ScriptAction $t 'install-off' } } $one $hasFile)
        }
        'disabled' {
            [void](Add-Item $items 'Включить и запустить' { $t = $this.Tag; Invoke-Safely { Invoke-ScriptAction $t 'enable' } } $one $hasFile)
        }
        default {
            if ($one.Periodic) {
                [void](Add-Item $items 'Проверить сейчас' { $t = $this.Tag; Invoke-Safely { Invoke-ScriptAction $t 'check' } } $one ($hasFile -and $state -ne 'running'))
                [void](Add-Item $items 'Выключить (не проверять)' { $t = $this.Tag; Invoke-Safely { Invoke-ScriptAction $t 'disable' } } $one)
            } else {
                $text = if ($state -eq 'running') { 'Перезапустить' } else { 'Запустить' }
                [void](Add-Item $items $text { $t = $this.Tag; Invoke-Safely { Invoke-ScriptAction $t 'restart' } } $one $hasFile)
                [void](Add-Item $items 'Выключить (и не запускать при входе)' { $t = $this.Tag; Invoke-Safely { Invoke-ScriptAction $t 'disable' } } $one)
            }
        }
    }
    Add-Separator $items
    if ($one.Id -eq 'BluetoothHelper') {   # also when the module is off or not installed
        [void](Add-Item $items 'Поднять Bluetooth' { Invoke-Safely { Start-BluetoothRestore } } $null $hasFile)
        Add-Separator $items
    }
    if ($SettingDefs.ContainsKey($one.Id)) {
        [void](Add-Item $items 'Настройки...' { $t = $this.Tag; Invoke-Safely { Edit-ScriptSettings $t } } $one $hasFile)
    }
    if ($state -ne 'missing') {
        Add-Separator $items
        [void](Add-Item $items 'Удалить задачу...' { $t = $this.Tag; Invoke-Safely { Invoke-ScriptAction $t 'remove' } } $one)
    }
}

# The menu is open and the states are read again: a line whose state changed gets the new one. Its
# submenu is made anew too, unless it is open right now (a line must not change under the mouse)
function Update-OpenMenu {
    if (-not $Menu.Visible) { return }
    $changed = $false
    $tail = $null
    foreach ($sub in @($Menu.Items)) {
        if ($sub -isnot [System.Windows.Forms.ToolStripMenuItem] -or $sub.Tag -isnot [hashtable] -or -not $sub.Tag.Task) { continue }
        $one = $sub.Tag
        $state = $global:StateCache.States[$one.Id]
        $text = "$($one.Name): $($StateText[$state])"
        if ($sub.Text -eq $text) { continue }
        $sub.Text = $text
        $changed = $true
        if (-not $sub.DropDown.Visible) {
            if ($null -eq $tail) { $tail = Get-LogTailLines }
            $old = @($sub.DropDownItems)
            Clear-MenuImages $old
            $sub.DropDownItems.Clear()
            foreach ($x in $old) { $x.Dispose() }
            Add-ScriptItems $sub.DropDownItems $one $state $tail
        }
        Set-MenuIcons @($sub) ($Menu.ImageScalingSize.Width)
    }
    if ($changed) { Set-MenuTheme }
}

function Build-Menu([switch]$Warm) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $old = @($Menu.Items)
    Clear-MenuImages $old
    $Menu.Items.Clear()
    foreach ($x in $old) { $x.Dispose() }
    $states = if ($global:StateCache) { $global:StateCache.States } else { Get-AllStates }
    $statesMs = $clock.ElapsedMilliseconds
    $tail = Get-LogTailLines
    $logMs = $clock.ElapsedMilliseconds - $statesMs

    foreach ($one in $Scripts) {
        $state = $states[$one.Id]
        $sub = Add-Item $Menu.Items "$($one.Name): $($StateText[$state])" $null $one
        Add-ScriptItems $sub.DropDownItems $one $state $tail
    }
    Add-Separator $Menu.Items

    # Отчёты: the one log (the utility and the events of Windows)
    $reports = Add-Item $Menu.Items 'Отчёты' $null $null
    $ri = $reports.DropDownItems
    $hasReports = [IO.File]::Exists((Get-ModuleFile 'Reports'))
    if (-not $hasReports) { [void](Add-Item $ri 'Нет файла Reports\Reports.ps1: события Windows не добавляются' $null $null $false) }
    [void](Add-Item $ri 'Лог: утилита и события Windows' { Invoke-Safely { Show-ReportLog } })
    [void](Add-Item $ri 'Очистить лог...' { Invoke-Safely { Invoke-ClearLog } } $null ([IO.File]::Exists($LogFile)))
    Add-Separator $ri
    [void](Add-Item $ri 'Настройки...' {
        Invoke-Safely {
            $r = Show-Settings 'Настройки: Отчёты' (Get-ModuleSettingsFile 'Reports') $SettingDefs.Reports $SettingNotes.Reports
            if ($r) { Show-Note 'Отчёты' (@($r.Changes) -join '; ') }
        } } $null $hasReports)
    [void](Add-Item $ri 'Открыть папку лога' { Invoke-Safely { Start-Process explorer.exe -ArgumentList "`"$LogDir`"" } } $null ([IO.Directory]::Exists($LogDir)))

    $clean = Get-ModuleFile 'Cleanup'
    $junk = Add-Item $Menu.Items 'Очистка мусора' $null $null
    $lastClean = Format-LastEntry (Get-LastTagged 'Очистка' $tail)
    if ($lastClean) { [void](Add-Item $junk.DropDownItems $lastClean $null $null $false); Add-Separator $junk.DropDownItems }
    if ([IO.File]::Exists($clean)) {
        [void](Add-Item $junk.DropDownItems 'Очистить...' { Invoke-Safely { Invoke-Cleanup } })
        [void](Add-Item $junk.DropDownItems 'Посчитать, сколько можно освободить' { $p = $this.Tag; Invoke-Safely { Start-Report $p '-Preview' } } $clean)
        [void](Add-Item $junk.DropDownItems 'Настройки...' {
            $p = $this.Tag
            Invoke-Safely {
                $r = Show-Settings 'Настройки: Очистка мусора' $p $SettingDefs.Cleanup $SettingNotes.Cleanup
                if ($r) { Show-Note 'Очистка мусора' (@($r.Changes) -join '; ') }
            } } (Get-ModuleSettingsFile 'Cleanup'))
        Add-Separator $junk.DropDownItems
        [void](Add-Item $junk.DropDownItems 'Старые компоненты Windows после обновлений (DISM, 10-20 мин)...' {
            $p = $this.Tag
            Invoke-Safely {
                if (Confirm-Action "Запустить DISM /StartComponentCleanup?`n`nУдаляет старые версии компонентов Windows, оставшиеся после обновлений. Идёт 10-20 минут в отдельном окне, его нельзя закрывать. Установленные обновления по-прежнему можно будет удалить.") { Start-Report $p '-Components' }
            } } $clean)
    } else {
        [void](Add-Item $junk.DropDownItems 'Нет файла Clean-Junk\Clean-Junk.ps1' $null $null $false)
        Add-Separator $junk.DropDownItems
    }
    [void](Add-Item $junk.DropDownItems 'Открыть «Очистку диска» Windows' { Invoke-Safely { Start-Process cleanmgr.exe -ArgumentList "/d $($env:SystemDrive.TrimEnd(':'))" } })

    Add-Separator $Menu.Items
    [void](Add-Item $Menu.Items 'Настройки утилиты...' { Invoke-Safely { Edit-TraySettings } })
    [void](Add-Item $Menu.Items 'Об утилите' { Invoke-Safely { $a = Get-AboutInfo; [void](Show-Dialog "Об утилите $AppName" $a.Text 'Information' -Heading $a.Heading -Rows $a.Rows -RowsTitle 'Модули:' -Tail $a.Tail -Extra (Get-AboutButtons)) } })
    Add-Separator $Menu.Items
    [void](Add-Item $Menu.Items 'Закрыть утилиту' { Exit-Tray 'Закрыта из меню' })   # the one line of closing
    $itemsMs = $clock.ElapsedMilliseconds - $statesMs - $logMs
    $iconSize = Get-MenuIconSize
    $Menu.ImageScalingSize = [System.Drawing.Size]::new($iconSize, $iconSize)
    try { Set-MenuIcons $Menu.Items $iconSize } catch { Write-TrayLog "Иконки меню не нарисовались: $_" }   # the menu works without them
    $iconsMs = $clock.ElapsedMilliseconds - $statesMs - $logMs - $itemsMs
    Set-MenuTheme
    $themeMs = $clock.ElapsedMilliseconds - $statesMs - $logMs - $itemsMs - $iconsMs
    # by stages (2026-12-09.2), to see what makes it slow
    if (-not $Warm -and $clock.ElapsedMilliseconds -ge 250) { Write-TrayLog "Меню строилось $($clock.ElapsedMilliseconds) мс: состояния $statesMs, лог $logMs, пункты $itemsMs, иконки $iconsMs, тема $themeMs (кэш иконок: $($IconCache.Count); последняя проверка состояний: процессы $($global:StateCache.ProcsMs), Планировщик $($global:StateCache.TasksMs)): медленно" }
}

# The windows of the utility open now (the menu is not one of them)
function Get-OpenWindows { [System.Windows.Forms.Application]::OpenForms | Where-Object { $_.Visible } }

# One coordinate of the menu so that it stays between From and To (the screen without the taskbar)
function Get-FitPosition([int]$At, [int]$Size, [int]$From, [int]$To, [int]$Gap) {
    [Math]::Max($From, [Math]::Min($At, $To - $Size - $Gap))
}

# WinForms puts the menu of a tray icon at the pointer, over the taskbar; when the taskbar came up over
# it, the last item was hidden (29.12.2026). So: beside the taskbar, not over it
function Move-MenuIntoView($Size) {
    $area = [System.Windows.Forms.Screen]::FromPoint([System.Windows.Forms.Cursor]::Position).WorkingArea
    $at = $Menu.Location
    $x = Get-FitPosition $at.X $Size.Width $area.Left $area.Right 0
    $y = Get-FitPosition $at.Y $Size.Height $area.Top $area.Bottom 4
    if ($x -ne $at.X -or $y -ne $at.Y) { $Menu.Location = [System.Drawing.Point]::new($x, $y) }
}

# Brings an open window to the front with the focus, also when it is minimized
function Show-OpenWindow($Window) {
    try {
        if ("$($Window.WindowState)" -eq 'Minimized') { $Window.WindowState = 'Normal' }
        $Window.BringToFront()
        $Window.Activate()
    } catch { }
}

# Was the laptop asleep since the last look: called every 5 s, a gap of 30 s and more by the clock
$global:LastTick = Get-Date   # $global: - the timer uses it
function Test-WokeUp([DateTime]$Now) {
    $gap = ($Now - $global:LastTick).TotalSeconds
    $global:LastTick = $Now
    $gap -ge 30
}

# The menu is built once right after a wake: the first build then is slow (26.12.2026: 437 ms), now it is
# not the one the user waits for. It is built anew at every opening all the same
function Update-MenuAfterSleep {
    if ($Menu.Visible -or @(Get-OpenWindows).Count) { return }
    Build-Menu -Warm
}

# ---------- run ----------

[void](Repair-SettingsFiles -Defer)
$Theme = Get-TrayTheme
$IconOk = New-TrayIcon ([System.Drawing.Color]::Empty)
$IconWarn = New-TrayIcon ([System.Drawing.Color]::FromArgb(255, 232, 17, 35))
$Tray = New-Object System.Windows.Forms.NotifyIcon
$Tray.Icon = $IconOk
$Tray.Text = Format-TrayTip ''
$Menu = New-Object System.Windows.Forms.ContextMenuStrip
$Win11 = Test-Win11
[LaptopHelper.ModernRenderer]::CornersRounded = $Win11
[LaptopHelper.ModernButton]::Dark = (Test-Dark)
if ($Win11) { [LaptopHelper.Native]::RoundCorners($Menu, 2) }
$Menu.ShowItemToolTips = $false   # tooltips of the items showed up behind the menu (05.12.2026)
$Tray.ContextMenuStrip = $Menu
$Menu.add_Opening({
    $e = $_
    # one window of the utility at a time: while one is open the menu does not open, the window comes up
    # instead (windows opened from inside a window, like "?", are fine: they belong to it)
    $open = @(Get-OpenWindows)
    if ($open.Count) {
        $e.Cancel = $true
        Show-OpenWindow $open[$open.Count - 1]
        return
    }
    Invoke-Safely { Build-Menu }
    Invoke-Quietly { Start-StateRefresh }   # what changed since then is corrected in the open menu
    $e.Cancel = $Menu.Items.Count -eq 0
    if (-not $e.Cancel) { Invoke-Quietly { Move-MenuIntoView $Menu.GetPreferredSize([System.Drawing.Size]::Empty) } }
})
# Once more by its real size and place, when it is on the screen
$Menu.add_Opened({ Invoke-Quietly { Move-MenuIntoView $Menu.Size; [LaptopHelper.Native]::ToTop($Menu) } })
# Left click opens the menu too (NotifyIcon does that only on the right click)
$Tray.add_MouseUp({
    if ($_.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        try { $Tray.GetType().GetMethod('ShowContextMenu', [Reflection.BindingFlags]'Instance, NonPublic').Invoke($Tray, $null) } catch { }
    }
})
[System.Windows.Forms.Application]::add_ThreadException({ Write-TrayLog "ОШИБКА: $($_.Exception.Message)"; Show-Error "$($_.Exception.Message)" })

# The events of Windows go into the log 30 s after the start, then once an hour (and when it is opened)
$ReportTimer = New-Object System.Windows.Forms.Timer
$ReportTimer.Interval = 30000
$ReportTimer.add_Tick({
    $ReportTimer.Interval = 3600000
    Invoke-Quietly { [void](Start-ReportUpdate) }   # in a process of its own: nothing waits for it
})
# whether Reports.ps1 has ended (then its error goes into the log, the log window shows the new lines)
$ReportWatch = New-Object System.Windows.Forms.Timer
$ReportWatch.Interval = 500
$ReportWatch.add_Tick({ Invoke-Quietly { Watch-ReportUpdate }; Invoke-Quietly { Watch-BluetoothRestore } })
$StatusTimer = New-Object System.Windows.Forms.Timer
$StatusTimer.Interval = 60000
$StatusTimer.add_Tick({ Invoke-Quietly { Start-StateRefresh } })   # then Watch-StateRefresh: Update-Status
# whether the states asked for in the background are there; runs only while they are being read
$StateWatch = New-Object System.Windows.Forms.Timer
$StateWatch.Interval = 100
$StateWatch.add_Tick({ Invoke-Quietly { Watch-StateRefresh } })
# Started by the task through conhost: stopping the task ends only conhost, so the tray leaves with it
$ParentTimer = New-Object System.Windows.Forms.Timer
$ParentTimer.Interval = 5000
$ParentTimer.add_Tick({
    if ($Parent -and $Parent.Name -eq 'conhost' -and -not (Test-ParentAlive $Parent)) { Exit-Tray 'Закрыта: задача остановлена (её conhost завершён)'; return }
    if (Test-WokeUp (Get-Date)) { Invoke-Quietly { Update-MenuAfterSleep } }
})

# The menu is built once before the icon shows up (2026-12-09.5): the first build draws all icons,
# loads the icon font and compiles the menu code (~260 ms). In .3 a timer did it 3 s after the start,
# but the menu was usually opened sooner than that (log of 09.12: within 1 s of every start)
Invoke-Quietly { Build-Menu -Warm }
$Tray.Visible = $true
Invoke-Quietly { Update-Status }
$StatusTimer.Start()
$ParentTimer.Start()
$ReportTimer.Start()
$ReportWatch.Start()
Write-TrayLog "Запущена (версия $Version)"   # only now: -Install waits for this line
foreach ($n in $StartNotes) { Write-TrayLog $n }   # settings made again at start: after "Запущена" (2026-12-13)
try { [LaptopHelper.SessionEndLog]::Start($LogFile, "[$LogTag] ", 'Закрыта: Windows выключается или перезагружается', 'Закрыта: выход из учётной записи') } catch { }
Invoke-Quietly { Update-OutdatedScripts }

[System.Windows.Forms.Application]::Run()

$ReportTimer.Stop(); $ReportWatch.Stop(); $StatusTimer.Stop(); $StateWatch.Stop(); $ParentTimer.Stop()
$Tray.Visible = $false
$Tray.Dispose()
try { $mutex.ReleaseMutex() } catch { }
if (-not [LaptopHelper.SessionEndLog]::Logged) { Write-TrayLog $(if ($ExitWhy) { $ExitWhy } else { 'Закрыта' }) }
