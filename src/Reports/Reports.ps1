# Reports.ps1 - version 2026-12-28.13
# Module "Отчёты" of Laptop Helper Toolkit (ASUS TUF A17 FA706QM): ONE log for everything. The utility
# writes its own lines there ([Утилита]); this script adds the events of Windows that matter for this
# laptop:
#   [Сбой]        reset without a normal shutdown (Kernel-Power 41, with the blue screen code if there
#                 was one), unexpected shutdown (EventLog 6008), out of memory (Resource-Exhaustion 2004),
#                 a new memory dump, WER LiveKernelEvent/BlueScreen reports (each dump only once:
#                 Windows re-sends its old unsent queue many times a day; what was written is kept in
#                 Reports.known, so it does not come back after the log is cleared). A WER report is
#                 sent later than the crash: the line says what it was (a blue screen: dump in Minidump;
#                 a live dump without a restart: LiveKernelReports), the code in words and when the crash
#                 was (from the dump file), and stands at the time of the crash when that is known and
#                 not before the events already collected (a crash from before a clearing of the log
#                 stands at the time the report came)
#   [Синий экран] BugCheck 1001
#   [Железо] [Видео] [Диск] [USB]  WHEA, video driver resets (Display 4101, nvlddmkm, amdkmdag),
#                 NVMe/disk/NTFS errors (stornvme, storahci, disk, Ntfs), USB controller errors, a USB
#                 device that keeps the laptop from sleeping deeply (USBHUB3 196, once a day)
#   [Bluetooth] [Wi-Fi]  errors of the MediaTek MT7921 adapters (BTHUSB, mtk*), Wi-Fi connects and
#                 disconnects (WLAN-AutoConfig 8001-8003)
#   [Питание]     on charger / on battery (with the charge), sleep and wake with how long it slept
#                 (Modern Standby: Kernel-Power 506/507; a wake or a sleep shorter than a minute is left
#                 out), hibernation (Kernel-Power 42 with the hibernation state, back: Power-Troubleshooter
#                 1), Windows start and shutdown, a shutdown or restart and who asked for it (User32 1074:
#                 the Start menu, the lock screen, Windows Update or the program)
#   [Обновления]  updates of Windows and drivers installed or failed (WindowsUpdateClient 19, 20);
#                 apps of the Store and the definitions of Microsoft Defender are left out
#   [Программа]   crashes and hangs of programs (Application Error 1000, Application Hang 1002)
# The same event repeated in a row is one line ("×12, до 14:05:10"). Lines are kept in time order;
# lines older than KeepDays days are removed.
#
# Module folder: C:\Program Files\Laptop Helper Toolkit\Reports - this file; its settings (what to
# collect: section Reports of settings.psd1 in the main folder; changed from the menu of the utility: Отчёты -> Настройки...). In Logs of the main folder:
#   Laptop-Helper-Toolkit.log  the log (the utility, Auto Mode and the cleanup append to it; this script
#                           rewrites it in time order with the file locked, they wait meanwhile)
#   Reports.state           up to when the events are in the log. The utility writes it when the log
#                           is cleared, so the older events are not brought back
#   Reports.known           what is written only once (WER reports by their dump, the USB warning of a
#                           day), kept when the log is cleared
# The utility runs this script (with its admin rights) when the log is opened from the menu and once an
# hour. By hand: powershell -NoProfile -ExecutionPolicy Bypass -File Reports.ps1 -Open (in an admin
# terminal: without admin rights some events can not be read). Windows PowerShell 5.1.

param([switch]$Open)

$ErrorActionPreference = 'Stop'
$Version = '2026-12-28.13'
$LogTag = 'Отчёты'
# The log and the settings, the same for all modules: Common\Common.ps1 in the main folder. Without it,
# or with one of another version (an update not copied whole), this module says so in the log and ends
$CommonVersion = $null
try { . (Join-Path (Split-Path $PSScriptRoot) 'Common\Common.ps1') } catch { }
if ($CommonVersion -ne $Version) {
    $why = if ($CommonVersion) { "Common\Common.ps1 версии $CommonVersion, а нужна $Version" } else { 'нет файла Common\Common.ps1 или он не читается' }
    $line = '{0:yyyy-MM-dd HH:mm:ss}  [{1}] ОШИБКА: {2}. Скопируйте в папку утилиты все файлы из архива' -f (Get-Date), $LogTag, $why
    Write-Host $line
    try { [IO.File]::AppendAllText((Join-Path (New-Item -ItemType Directory -Force -Path (Join-Path (Split-Path $PSScriptRoot) 'Logs')).FullName 'Laptop-Helper-Toolkit.log'), "$line`r`n", (New-Object Text.UTF8Encoding $true)) } catch { }
    exit 1
}
$StateFile = Join-Path $LogDir 'Reports.state'
$KnownFile = Join-Path $LogDir 'Reports.known'

# Defaults; section Reports of settings.psd1 in the main folder overrides them
$DefaultSettings = @{
    FirstDays  = 7       # with no Reports.state (first run, the state removed): events of this many days
    KeepDays   = 90      # lines older than this many days are removed
    Crashes    = $true   # resets, unexpected shutdowns, blue screens, dumps, out of memory
    Hardware   = $true   # WHEA, video driver resets, disk and USB errors
    BtWifi     = $true   # Bluetooth and Wi-Fi errors, Wi-Fi connects and disconnects
    Power      = $true   # charger / battery, sleep and wake, start and shutdown
    AppCrashes = $true   # crashes and hangs of programs
    Updates    = $true   # updates of Windows and drivers installed or failed
}

$TimeFormat = 'yyyy-MM-dd HH:mm:ss'
$Invariant = [Globalization.CultureInfo]::InvariantCulture

# ---------- one event -> one entry ----------

function Limit-Text([string]$Text, [int]$Max = 220) {
    $Text = ($Text -replace '\s+', ' ').Trim()
    if ($Text.Length -le $Max) { return $Text }
    $Text.Substring(0, $Max - 1) + '…'
}

# The first non-empty line of the event's text ("событие N" if Windows has no text for it)
function Get-FirstLine($Event) {
    $lines = @("$($Event.Message)" -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($lines.Count) { return Limit-Text $lines[0] }
    "событие $($Event.Id)"
}

# The value of a "Name: value" line of the event's text (English or Russian name), $null if none
function Get-MessageField($Event, [string[]]$Names) {
    foreach ($n in $Names) {
        if ("$($Event.Message)" -match "(?m)^\s*$([regex]::Escape($n))\s*:\s*(.+?)\s*$") { return $Matches[1] }
    }
    $null
}

function Get-Prop($Event, [int]$Index) {
    try { $p = @($Event.Properties); if ($Index -lt $p.Count) { return $p[$Index].Value } } catch { }
    $null
}

function ConvertTo-Number($Value) {
    $n = [uint64]0
    if ($null -ne $Value -and [uint64]::TryParse("$Value", [ref]$n)) { return $n }
    [uint64]0
}

# User32 1074 as a short line: what was asked (restart / power off), from where or by which program,
# for which user, and the reason when Windows gives one. The first line of the event's text was cut at
# 220 characters and lost the reason (2026-12-09). 2026-12-13: the usual ones in words (the Start
# menu, the lock screen, Windows Update): "по запросу: StartMenuExperienceHost.exe, причина: Другое
# (Незапланированное)" read like a fault; Windows itself cuts the reason of an update restart
# ("...(Запланирован"), so for updates it is not shown
function Format-ShutdownRequest($E) {
    $proc = "$(Get-Prop $E 0)"; $reason = "$(Get-Prop $E 2)"; $code = ConvertTo-ReasonCode (Get-Prop $E 3); $type = "$(Get-Prop $E 4)"; $user = "$(Get-Prop $E 6)"
    if (-not $proc -and -not $type) { return "Выключение или перезагрузка по запросу: $(Get-FirstLine $E)" }
    $what = if ($type -match 'перезап|restart|перезагр') { 'Перезагрузка' } elseif ($type -match 'заверш|выключ|power ?off|shutdown') { 'Выключение' } else { "Выключение или перезагрузка ($type)" }
    $name = ($proc -replace '\s*\(.*$', '').Trim() -replace '^.*\\', ''
    $user = $user -replace '^.*\\', ''
    $who = if ($user -and $user -notmatch '^(SYSTEM|СИСТЕМА)$') { " ($user)" } else { '' }
    $reason = ($reason -replace '\s+', ' ').Trim()
    # Windows Update: its restart notification, the installer, or an operating system reason of a
    # service pack, hotfix or security fix (major 0x00020000, minor 0x10-0x12)
    $update = $name -match '^(MoNotificationUx|MusNotification|MusNotificationUx|TrustedInstaller|UsoClient)\.exe$' -or
        ((($code -band 0x00FF0000) -eq 0x00020000) -and ($code -band 0xFFFF) -in 0x10, 0x11, 0x12)
    if ($update) { return "$what для установки обновлений$who" }
    if ($name -match '^StartMenuExperienceHost\.exe$') { return "$what из меню Пуск$who" }
    if ($name -match '^SystemSettingsAdminFlows\.exe$') { return "$what из Параметров Windows$who" }   # e.g. an update removed there
    if ($name -match '^winlogon\.exe$') { return "$what с экрана блокировки или Ctrl+Alt+Del$who" }
    $text = "$what по запросу: $name$who"
    if ($reason -and $reason -notmatch 'перечислен|не указан|No title for this reason') { $text += ", причина: $(Limit-Text (Repair-Reason $reason) 80)" }
    $text
}

# The reason code of User32 1074 ("0x80020010") as a number, 0 if none
function ConvertTo-ReasonCode($Value) {
    $n = [uint32]0
    $s = "$Value".Trim()
    if ($s -match '^0x([0-9a-fA-F]{1,8})$') { [void][uint32]::TryParse($Matches[1], [Globalization.NumberStyles]::HexNumber, $Invariant, [ref]$n) }
    elseif ($s) { [void][uint32]::TryParse($s, [ref]$n) }
    [int64]$n
}

# A reason Windows cut in the middle ("... (Запланирован"): the bracket is closed
function Repair-Reason([string]$Reason) {
    $r = $Reason -replace '\((Запланирован|Незапланирован)$', '($1о)'
    if (([regex]::Matches($r, '\(')).Count -gt ([regex]::Matches($r, '\)')).Count) { $r += ')' }
    $r
}

# Context for the power lines (2026-12-09): a change of the power source soon after waking is marked
# (the blue screens 0x19C of 03.12.2026 came the second the charger went in after a wake), and the
# "на батарее" Windows logs while it shuts down (the adapter goes away) is left out
function Add-PowerContext($Rows) {
    $rows = @($Rows)
    $wake = $null
    for ($i = 0; $i -lt $rows.Count; $i++) {
        $r = $rows[$i]
        if ($r.Tag -ne 'Питание') { $r; continue }   # 2026-12-09.2: .1 dropped every other line here
        if ($r.Text -like 'Выход из сна*' -or $r.Text -like 'Выход из гибернации*') { $wake = $r.Time; $r; continue }
        if ($r.Text -like 'Windows запущена') { $wake = $null }
        if ($r.Text -like 'Питание: от *') {
            $down = $false
            for ($j = $i + 1; $j -lt $rows.Count -and ($rows[$j].Time - $r.Time).TotalSeconds -le 15; $j++) {
                if ($rows[$j].Text -eq 'Windows выключена') { $down = $true; break }
            }
            if ($down) { continue }
            if ($wake -and ($r.Time - $wake).TotalSeconds -ge 0 -and ($r.Time - $wake).TotalSeconds -le 180) {
                $r = [pscustomobject]@{ Time = $r.Time; Tag = $r.Tag; Text = "$($r.Text), через $([int]($r.Time - $wake).TotalSeconds) с после выхода из сна"; Once = $r.Once; Key = $r.Key; Kind = $r.Kind }
            }
        }
        $r
    }
}

# A row with another text (the rest kept)
function Copy-Row($R, [string]$Text) {
    [pscustomobject]@{ Time = $R.Time; Tag = $R.Tag; Text = $Text; Once = $R.Once; Key = $R.Key; Kind = $R.Kind; Source = $R.Source }
}

# Sleep and hibernation rows joined (2026-12-13). Modern Standby wakes the laptop for a moment many
# times a night (a 507 and a 506 within a second) and passes through a short sleep on the way back from
# hibernation: a wake or a sleep of up to a minute is left out together with its pair. A wake says how
# long it slept, from the sleep in these rows or, if that came earlier, the last one in the log ($Last:
# @{ Time; Hib } from Get-LastSleep). Power-Troubleshooter 1 right after a wake is the same wake: only
# its wake source is added
function Resolve-SleepRows($Rows, $Last) {
    $rows = @($Rows)
    $kinds = 'sleep', 'hibernate', 'wake', 'resume'
    # a wake within 10 s of a Power-Troubleshooter 1 is the same wake (2026-12-17: the 507 "Lid" right
    # after hibernation was paired with the next sleep and both were lost): it takes no part in pairing
    $merged = @{}
    for ($i = 0; $i -lt $rows.Count; $i++) {
        if ($rows[$i].Kind -ne 'resume') { continue }
        for ($j = 0; $j -lt $rows.Count; $j++) {
            if ($rows[$j].Kind -eq 'wake' -and [Math]::Abs(($rows[$j].Time - $rows[$i].Time).TotalSeconds) -le 10) { $merged[$j] = $true }
        }
    }
    $idx = @(for ($i = 0; $i -lt $rows.Count; $i++) { if ($rows[$i].Kind -in $kinds -and -not $merged.ContainsKey($i)) { $i } })
    $drop = @{}
    for ($k = 0; $k -lt $idx.Count - 1; $k++) {
        $a = $rows[$idx[$k]]; $b = $rows[$idx[$k + 1]]
        $pair = ($a.Kind -eq 'sleep' -and $b.Kind -eq 'wake') -or ($a.Kind -eq 'wake' -and $b.Kind -eq 'sleep')
        if ($pair -and ($b.Time - $a.Time).TotalSeconds -le 60) { $drop[$idx[$k]] = $true; $drop[$idx[$k + 1]] = $true; $k++ }
    }
    $start = $Last
    $woke = $null
    for ($i = 0; $i -lt $rows.Count; $i++) {
        if ($drop.ContainsKey($i)) { continue }
        $r = $rows[$i]
        if ($r.Tag -eq 'Питание' -and $r.Text -eq 'Windows запущена') { $start = $null; $woke = $null; $r; continue }
        switch ("$($r.Kind)") {
            'sleep' { $start = @{ Time = $r.Time; Hib = $false }; $woke = $null; $r }
            'hibernate' {
                # 2026-12-17: from sleep, how long it slept first ("Гибернация после" counts from the
                # sleep; with the screen going out by itself the laptop sleeps only after "Сон после")
                if ($start -and -not $start.Hib -and $r.Time -ge $start.Time -and $r.Text -notmatch 'после .* сна\)?$') { $r = Copy-Row $r "$($r.Text), после $(Format-Duration ($r.Time - $start.Time)) сна" }
                $start = @{ Time = $r.Time; Hib = $true }; $woke = $null; $r
            }
            { $_ -in 'wake', 'resume' } {
                if ($woke -and [Math]::Abs(($r.Time - $woke.Time).TotalSeconds) -le 10) {
                    if ($r.Source -and $woke.Text -notmatch 'разбудил:') { $woke.Text = if ($woke.Text.EndsWith(')')) { $woke.Text.Substring(0, $woke.Text.Length - 1) + ", разбудил: $($r.Source))" } else { "$($woke.Text) (разбудил: $($r.Source))" } }
                    continue
                }
                $hib = $start -and $start.Hib
                $parts = @()
                if ($start -and $r.Time -ge $start.Time) { $parts += "$(if ($hib) { 'в гибернации' } else { 'спал' }) $(Format-Duration ($r.Time - $start.Time))" }
                if ($r.Source) { $parts += "разбудил: $($r.Source)" }
                $text = $(if ($hib) { 'Выход из гибернации' } else { 'Выход из сна' }) + $(if ($parts.Count) { " ($($parts -join ', '))" } else { '' })
                $woke = Copy-Row $r $text
                $start = $null
                $woke
            }
            default { $r }
        }
    }
}

# The sleep the log ends in: @{ Time; Hib } of its last "Уход в сон / в гибернацию" if no wake, start
# or shutdown came after it; $null otherwise
function Get-LastSleep([string[]]$Lines) {
    $lines = @($Lines)
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        if ("$($lines[$i])" -notmatch '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})  \[Питание\] (Уход в (сон|гибернацию)|Выход из |Windows запущена|Windows выключена)') { continue }
        if ($Matches[2] -notlike 'Уход в*') { return $null }
        return @{ Time = [DateTime]::ParseExact($Matches[1], $TimeFormat, $Invariant); Hib = ($Matches[3] -eq 'гибернацию') }
    }
    $null
}

# Stop codes in words (blue screens and live dumps that happen on this kind of laptop)
$StopCodes = @{
    0x19C = 'экран не включился после сна (WIN32K_POWER_WATCHDOG_TIMEOUT)'
    0x10E = 'сбой видеопамяти (VIDEO_MEMORY_MANAGEMENT_INTERNAL)'
    0x116 = 'видеодрайвер не восстановился (VIDEO_TDR_FAILURE)'
    0x117 = 'видеодрайвер завис и перезапущен (VIDEO_TDR_TIMEOUT_DETECTED)'
    0x141 = 'видеодрайвер завис и перезапущен (VIDEO_ENGINE_TIMEOUT_DETECTED)'
    0x1A1 = 'долгий вызов win32k (WIN32K_CALLOUT_WATCHDOG_LIVEDUMP)'
    0x15F = 'видеодрайвер: переход питания (CONNECTED_STANDBY_WATCHDOG_TIMEOUT_LIVEDUMP)'
    0x9F  = 'драйвер не перешёл в режим питания (DRIVER_POWER_STATE_FAILURE)'
    0x133 = 'драйвер завис (DPC_WATCHDOG_VIOLATION)'
    0x124 = 'аппаратная ошибка (WHEA_UNCORRECTABLE_ERROR)'
    0x1A  = 'ошибка памяти (MEMORY_MANAGEMENT)'
    0xD1  = 'ошибка драйвера (DRIVER_IRQL_NOT_LESS_OR_EQUAL)'
    0x3B  = 'ошибка в системном вызове (SYSTEM_SERVICE_EXCEPTION)'
    0x7E  = 'необработанное исключение драйвера (SYSTEM_THREAD_EXCEPTION_NOT_HANDLED)'
    0xEF  = 'завершился критический процесс (CRITICAL_PROCESS_DIED)'
}

# "0x19C, экран не включился после сна (...)" for a hex code ("19c"), the code alone if unknown
function Format-StopCode([string]$Hex) {
    $n = [uint64]0
    if (-not [uint64]::TryParse(("$Hex".Trim() -replace '^0x', ''), [Globalization.NumberStyles]::HexNumber, $Invariant, [ref]$n)) { return "код $Hex" }
    $text = '0x{0:X}' -f $n
    if ($n -le 0xFFFF -and $StopCodes.ContainsKey([int]$n)) { $text += ', ' + $StopCodes[[int]$n] }
    $text
}

# The dump a WER report carries: @{ Kind = 'Minidump' | 'LiveKernelReports'; Path; Name; Time } or $null.
# Time: the dump file's time if it is still on the disk, else from its name (LiveKernelReports:
# NAME-YYYYMMDD-HHMM.dmp; Minidump: MMDDYY-NNNNN-NN.dmp, the day only), $null if neither
function Get-WerDump($Event) {
    $m = [regex]::Match("$($Event.Message)", '(?i)([A-Z]:\\[^\r\n]*?\\(Minidump|LiveKernelReports)\\[^\r\n]*?\.dmp)')
    if (-not $m.Success) { return $null }
    $path = $m.Groups[1].Value
    $kind = if ($m.Groups[2].Value -match '^(?i)minidump$') { 'Minidump' } else { 'LiveKernelReports' }
    $name = $path -replace '^.*\\', ''
    $time = $null; $day = $false
    try { if ([IO.File]::Exists($path)) { $time = [IO.File]::GetLastWriteTime($path) } } catch { }
    if (-not $time) {
        $t = [DateTime]::MinValue
        if ($name -match '-(\d{8}-\d{4})\.dmp$' -and [DateTime]::TryParseExact($Matches[1], 'yyyyMMdd-HHmm', $Invariant, [Globalization.DateTimeStyles]::None, [ref]$t)) { $time = $t }
        elseif ($name -match '^(\d{6})-' -and [DateTime]::TryParseExact($Matches[1], 'MMddyy', $Invariant, [Globalization.DateTimeStyles]::None, [ref]$t)) { $time = $t; $day = $true }
    }
    @{ Kind = $kind; Path = $path; Name = $name; Time = $time; DayOnly = $day }
}

# The line of a WER LiveKernelEvent/BlueScreen report. The report is sent later than the crash
# (often many at once): the line says what the crash was and when; Time (when known to the minute)
# puts the line at the crash, not at the sending
function Format-WerEntry($E, [string]$Name) {
    $code = Format-StopCode (Get-MessageField $E 'P1')
    $dump = Get-WerDump $E
    $live = if ($dump) { $dump.Kind -eq 'LiveKernelReports' } else { $Name -eq 'LiveKernelEvent' }
    $text = if ($live) { "Отчёт Windows (WER): живой дамп без перезагрузки: $code" } elseif ($dump) { "Отчёт Windows (WER): синий экран с перезагрузкой: $code" } else { "Отчёт Windows (WER): синий экран (дамп в отчёте не указан): $code" }
    $time = $null
    if ($dump -and $dump.Time) {
        $when = if ($dump.DayOnly) { $dump.Time.ToString('dd.MM.yyyy', $Invariant) } else { $dump.Time.ToString('dd.MM.yyyy HH:mm', $Invariant); $time = $dump.Time }
        $text += ", сбой был $when"
    }
    if ($dump) { $text += ", дамп $($dump.Name)" }
    else { $sig = @(foreach ($k in 'P2', 'P3') { $v = Get-MessageField $E $k; if ($v) { "$k=$v" } }) -join ' '; if ($sig) { $text += " ($sig)" } }
    $key = if ($dump) { "wer:$($dump.Name)" } else { "wer:$text" }
    $entry = @{ Tag = 'Сбой'; Text = $text; Once = $true; Key = $key }
    if ($time) { $entry.Time = $time }
    $entry
}

# How long, in words: "6 ч 18 мин", "3 мин", "меньше минуты", "2 дн 4 ч"
function Format-Duration([TimeSpan]$Span) {
    if ($Span.TotalMinutes -lt 1) { return 'меньше минуты' }
    if ($Span.TotalHours -lt 1) { return "$([int][Math]::Floor($Span.TotalMinutes)) мин" }
    if ($Span.TotalDays -lt 1) { $m = $Span.Minutes; return "$($Span.Hours) ч" + $(if ($m) { " $m мин" } else { '' }) }
    $h = $Span.Hours; "$([int][Math]::Floor($Span.TotalDays)) дн" + $(if ($h) { " $h ч" } else { '' })
}

# "Reason" of Kernel-Power 506/507 ("The system is entering Modern Standby Reason: Idle Timeout."),
# $null if none
function Get-StandbyReason($E) {
    $m = "$($E.Message)"
    if ($m -match '(?:Reason|Причина)\s*:\s*([^\r\n]+?)\.?\s*$') { return $Matches[1].Trim() }
    if ($m -match '(?:Reason|Причина)\s*:\s*([^\r\n]+?)\.?\s*(\r?\n|$)') { return $Matches[1].Trim() }
    $null
}

# Reasons of entering and leaving Modern Standby that are Windows' own, not the user's (2026-12-17,
# journal of 13.12): the battery budget of standby, the display burst on a change of power, and the
# passage to hibernation and back
function Test-InternalStandby([string]$Reason) {
    # 16777220 (22.12.2026): with Fn+F11 Windows wrote, in one second, in "Sleep Button", out "16777220",
    # in "16777220": its own step, and the short pair took the real reason with it
    if ($Reason -eq '16777220') { return $true }
    $Reason -match '(?i)Austerity|Battery Drain Budget|Display Burst|Sleep, Hibernate|Hibernate, or Shutdown|Sleep, Hibernate, or Shutdown'
}

$StandbyReasons = @{
    'Idle Timeout' = 'бездействие'
    'Lid' = 'крышка'
    'Power Button' = 'кнопка питания'
    'Sleep Button' = 'клавиша сна'
    'Input Keyboard' = 'клавиатура'
    'Input Mouse' = 'мышь'
    'Input Touchpad' = 'тачпад'
    'Input Pen' = 'перо'
    'Input Touch' = 'сенсорный экран'
    'Input Accelerometer' = 'датчик движения'
    'Application API' = 'команда из Windows или программы'
    'Remote Desktop' = 'удалённый рабочий стол'
    'Settings Change' = 'смена настроек питания'
    'User Presence Change' = 'датчик присутствия'
    'External Monitor' = 'внешний монитор'
    'AC/DC Power Source' = 'смена питания'
}
function Format-StandbyReason([string]$Reason) {
    foreach ($k in $StandbyReasons.Keys) { if ($Reason -eq $k) { return $StandbyReasons[$k] } }
    if ($Reason -match '^\d+$') { return "причина не указана, код $Reason" }   # a number Windows has no words for
    Limit-Text $Reason 60
}

# A time of Power-Troubleshooter 1 ("Wake Time: 2026-12-13T20:50:18.6399386Z", with invisible marks
# around the digits) as local time, $null if not found
function Get-TroubleshooterTime($E, [string[]]$Names) {
    $m = ("$($E.Message)" -replace '[\u200e\u200f\u202a-\u202e]', '')
    foreach ($n in $Names) {
        if ($m -match "$([regex]::Escape($n))\s*:\s*(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})") {
            $t = [DateTime]::ParseExact($Matches[1], 'yyyy-MM-ddTHH:mm:ss', $Invariant, [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal)
            return [DateTime]::SpecifyKind($t, [DateTimeKind]::Utc).ToLocalTime()
        }
    }
    $null
}

# Why Windows went to sleep or hibernation (Kernel-Power 42, "Sleep Reason" of its text) in words,
# $null if it does not say
$SleepReasons = @{
    'Button or Lid' = 'кнопка питания или крышка'
    'Application API' = 'команда из Windows или программы'
    'System Idle' = 'бездействие'
    'Hibernate from Sleep - Fixed Timeout' = 'долгий сон перешёл в гибернацию'
    'Battery' = 'низкий заряд батареи'
    'Low Battery' = 'низкий заряд батареи'
    'Critical Battery' = 'критический заряд батареи'
}
function Get-SleepReason($E) {
    $r = Get-MessageField $E 'Sleep Reason', 'Причина перехода в спящий режим', 'Причина перехода в режим сна', 'Причина'
    if (-not $r) { return $null }
    $r = $r.Trim()
    foreach ($k in $SleepReasons.Keys) { if ($r -eq $k) { return $SleepReasons[$k] } }
    Limit-Text $r 80
}

# The update of WindowsUpdateClient 19/20: its title (the longest text among the event's values that
# is not a code, a GUID or a number), $null if none
function Get-UpdateTitle($E) {
    $best = $null
    try {
        foreach ($p in @($E.Properties)) {
            $v = "$($p.Value)".Trim()
            if (-not $v -or $v -match '^(0x[0-9a-fA-F]+|\{?[0-9a-fA-F-]{36}\}?|\d+)$') { continue }
            if (-not $best -or $v.Length -gt $best.Length) { $best = $v }
        }
    } catch { }
    if (-not $best -and "$($E.Message)" -match '(?m)(?:update|обновлени[ея])\s*:\s*(.+?)\s*$') { $best = $Matches[1] }
    $best
}

# Updates that are not written: apps of the Store (their ids: "9NMPJ99VJBWV-Microsoft.YourPhone") and
# the definitions of Microsoft Defender (several a day)
function Test-QuietUpdate([string]$Title) {
    $Title -match '^[0-9A-Z]{12}-' -or $Title -match 'KB2267602|Security Intelligence|механизма обнаружения угроз|определени[йя] .*Defender'
}

# The error of WindowsUpdateClient 20 ("0x80073D02"), $null if not found
function Get-UpdateError($E) {
    if ("$($E.Message)" -match '(0x[0-9a-fA-F]{8})') { return '0x' + $Matches[1].Substring(2).ToUpperInvariant() }
    try { foreach ($p in @($E.Properties)) { $v = "$($p.Value)".Trim(); if ($v -match '^0x[0-9a-fA-F]+$') { return '0x' + $v.Substring(2).ToUpperInvariant() } } } catch { }
    $null
}

# The charge in % from Kernel-Power 105 (remaining and full capacity), $null if not given
function Get-ChargePercent($E) {
    $rest = ConvertTo-Number (Get-Prop $E 1); $full = ConvertTo-Number (Get-Prop $E 2)
    if (-not $full -or $rest -gt $full * 1.05) { return $null }
    [int][Math]::Min(100, [Math]::Round(100.0 * $rest / $full))
}

# @{ Tag; Text } for an event that goes into the log, $null for the others. $S: the settings
# The device of a USBHUB3 196 by its VID/PID in the message: its name in Windows (not the "USB
# Composite Device" wrapper), e.g. "USB-устройство MediaTek Bluetooth Adapter (13D3:3563)"; unknown -
# "USB-устройство 13D3:3563"; no VID in the message - "USB-устройство" (18.12.2026: it was the
# built-in Bluetooth, while the line said "usually a mouse receiver")
function Get-UsbDeviceName([string]$Message) {
    if ($Message -notmatch 'VID:\s*0x([0-9A-Fa-f]{4})\s+PID:\s*0x([0-9A-Fa-f]{4})') { return 'USB-устройство' }
    $vid = $Matches[1].ToUpper(); $pid4 = $Matches[2].ToUpper()
    $name = $null
    try {
        $all = @(Get-CimInstance Win32_PnPEntity -Filter "DeviceID LIKE 'USB\\VID_$vid&PID_$pid4%'" -ErrorAction Stop)
        $best = @($all | Where-Object { $_.Name -and "$($_.PNPClass)" -ne 'USB' }) + @($all | Where-Object { $_.Name })
        if ($best.Count) { $name = "$($best[0].Name)" }
    } catch { }
    if ($name) { "USB-устройство $name ($vid`:$pid4)" } else { "USB-устройство $vid`:$pid4" }
}

# Was the laptop on the charger at $Time: by the last Kernel-Power 105 (power source change) before it;
# none before - the opposite of the first one after it; none at all - the power source now.
# $null if unknown (2026-12-20, for the USBHUB3 196 line)
function Test-OnChargerAt([DateTime]$Time) {
    $f = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 105 }
    try {
        $before = Get-WinEvent -FilterHashtable ($f + @{ EndTime = $Time }) -MaxEvents 1 -ErrorAction Stop
        $ac = Get-Prop $before 0
        if ($null -ne $ac) { return [bool]$ac }
    } catch { }
    try {
        $after = @(Get-WinEvent -FilterHashtable ($f + @{ StartTime = $Time }) -Oldest -ErrorAction Stop | Select-Object -First 1)
        if ($after.Count) { $ac = Get-Prop $after[0] 0; if ($null -ne $ac) { return -not [bool]$ac }; return $null }
    } catch { }
    try {
        $bat = @(Get-CimInstance Win32_Battery -ErrorAction Stop)
        if ($bat.Count) { return [int]$bat[0].BatteryStatus -ne 1 }   # 1: on battery
    } catch { }
    $null
}

# The rows of BTHUSB 17 (the adapter failed, the driver unloaded; Kind 'btcrash') get what came next.
# Crashes that follow within 10 s with no start of the adapter (BTHUSB 18) in between are one line,
# "(сбой ×3 за 3 с)" (2026-12-23: a line each said different things about the same start). Then: the
# adapter started within 60 s - " -> Bluetooth перезапустился сам через N с" (from the first crash), or
# crashed again first; neither and it was recent (2 h) - by the adapter now; older - nothing said.
# Whole seconds, as in the log
function Join-BluetoothCrashes($Rows) {
    $sec = { param($a, $b) [int]([Math]::Floor($b.Ticks / 1e7) - [Math]::Floor($a.Ticks / 1e7)) }
    $rows = @($Rows)
    $upTo = [DateTime]::MinValue   # the crashes up to here are in a line already
    foreach ($r in $rows) {
        if ($r.Kind -ne 'btcrash') { $r; continue }
        if ($r.Time -le $upTo) { continue }
        $events = @()
        try {
            $f = @{ LogName = 'System'; ProviderName = 'BTHUSB'; Id = 17, 18; StartTime = $r.Time; EndTime = $r.Time.AddMinutes(5) }
            $events = @(Get-WinEvent -FilterHashtable $f -Oldest -ErrorAction Stop | Where-Object { $_.TimeCreated -gt $r.Time })
        } catch { }
        $last = $r.Time
        $tail = ''
        foreach ($e in $events) {
            $gap = & $sec $last $e.TimeCreated
            if ($gap -gt 60) { break }
            if ([int]$e.Id -eq 18) { $tail = " -> Bluetooth перезапустился сам через $([Math]::Max(1, (& $sec $r.Time $e.TimeCreated))) с"; break }
            if ($gap -gt 10) { $tail = " -> снова сбой через $gap с"; break }
            $last = $e.TimeCreated
        }
        if (-not $tail) { $tail = Get-BluetoothNow $last }
        $upTo = $last
        $n = @($rows | Where-Object { $_.Kind -eq 'btcrash' -and $_.Time -ge $r.Time -and $_.Time -le $last }).Count
        $series = if ($n -gt 1) { " (сбой ×$n за $([Math]::Max(1, (& $sec $r.Time $last))) с)" } else { '' }
        Copy-Row $r "$($r.Text)$series$tail"
    }
}

# No event says that Bluetooth came back after the crash at $Time: is the adapter there now
function Get-BluetoothNow([DateTime]$Time) {
    if (((Get-Date) - $Time).TotalHours -gt 2) { return '' }
    try {
        $bt = @(Get-CimInstance Win32_PnPEntity -Filter "PNPClass = 'Bluetooth' AND DeviceID LIKE 'USB%'" -ErrorAction Stop)
        if (-not $bt.Count) { return ' -> адаптера Bluetooth сейчас нет: перезагрузите ноутбук' }
        if (@($bt | Where-Object { "$($_.Status)" -eq 'OK' }).Count) { return ' -> Bluetooth потом заработал' }
        return ' -> Bluetooth не вернулся: перезагрузите ноутбук'
    } catch { '' }
}

# BTHUSB 16 in words (2026-12-27): the device by the address in the message, with its name in Windows if
# it is paired ("BTHENUM\DEV_6C47601C047F\..." or BTHLE; its services have no DEV_ before the address)
function Format-PairingError([string]$Message) {
    $who = 'Устройство'
    if ($Message -match '(?i)\b[0-9a-f]{2}(:[0-9a-f]{2}){5}\b') {
        $address = $Matches[0]
        $name = $null
        try {
            $all = @(Get-CimInstance Win32_PnPEntity -Filter "DeviceID LIKE 'BTH%DEV_$($address.Replace(':', '').ToUpper())%'" -ErrorAction Stop | Where-Object { $_.Name })
            if ($all.Count) { $name = "$($all[0].Name)" }
        } catch { }
        $who += if ($name) { " $name ($address)" } else { " $address" }
    }
    "$who не прошло проверку подлинности (BTHUSB 16). Если повторяется, сопрягите его заново"
}

function Get-EventEntry($E, $S) {
    $p = "$($E.ProviderName)" -replace '^Microsoft-Windows-', ''
    $id = [int]$E.Id
    $bad = [int]$E.Level -in 1, 2, 3   # critical, error, warning
    $first = { Get-FirstLine $E }

    if ($S.Crashes) {
        if ($p -eq 'Kernel-Power' -and $id -eq 41) {
            $code = ConvertTo-Number (Get-Prop $E 0)
            $text = 'Перезагрузка без нормального выключения (Kernel-Power 41)'
            if ($code) { $text += ', синий экран 0x{0:X}' -f $code }
            elseif (ConvertTo-Number (Get-Prop $E 6)) { $text += ', перед этим держали кнопку питания' }
            else { $text += ', без синего экрана: зависание или пропало питание' }
            return @{ Tag = 'Сбой'; Text = $text }
        }
        if ($p -eq 'EventLog' -and $id -eq 6008) { return @{ Tag = 'Сбой'; Text = "Неожиданное выключение (EventLog 6008): $(& $first)" } }
        if ($id -eq 1001 -and $p -match '^(BugCheck|WER-SystemErrorReporting)$') { return @{ Tag = 'Синий экран'; Text = "$(& $first) (BugCheck 1001)" } }
        if ($p -eq 'Resource-Exhaustion-Detector' -and $id -eq 2004) { return @{ Tag = 'Сбой'; Text = "Не хватило памяти (Resource-Exhaustion-Detector 2004): $(& $first)" } }
        if ($p -eq 'Windows Error Reporting' -and $id -eq 1001) {
            $name = Get-MessageField $E 'Имя события', 'Event Name'
            if ($name -match '^(LiveKernelEvent|BlueScreen)$') { return Format-WerEntry $E $name }
            return $null
        }
    }
    if ($S.Hardware) {
        if ($p -eq 'WHEA-Logger') { return @{ Tag = 'Железо'; Text = "WHEA $id`: $(& $first)" } }
        if (($p -eq 'Display' -and $id -eq 4101) -or ($p -match '^(nvlddmkm|amdkmdag|amdwddmg)$' -and $bad)) { return @{ Tag = 'Видео'; Text = "$p $id`: $(& $first)" } }
        if ($p -match '^(stornvme|storahci|disk|Ntfs)$' -and $bad) { return @{ Tag = 'Диск'; Text = "$p $id`: $(& $first)" } }
        if ($p -eq 'USBXHCI' -and $bad) { return @{ Tag = 'USB'; Text = "USBXHCI $id`: $(& $first)" } }
        if ($p -eq 'USB-USBHUB3' -and $id -eq 196) {
            # Windows writes it again and again while the device stays: once a day is enough
            # 2026-12-20: on the charger it costs no battery - said so; its own once-a-day key, so a
            # later one on battery is still written
            $day = $E.TimeCreated.ToString('yyyy-MM-dd', $Invariant)
            $dev = Get-UsbDeviceName "$($E.Message)"
            if (Test-OnChargerAt $E.TimeCreated) {
                return @{ Tag = 'USB'; Text = "$dev мешает глубокому сну (USBHUB3 196; был на зарядке - батарея не тратится)"; Once = $true; Key = "usb196:$day`:ac" }
            }
            return @{ Tag = 'USB'; Text = "$dev мешает глубокому сну и тратит батарею во сне (USBHUB3 196)"; Once = $true; Key = "usb196:$day" }
        }
    }
    if ($S.BtWifi) {
        if ($p -eq 'BTHUSB' -and $bad -and $id -eq 16) { return @{ Tag = 'Bluetooth'; Text = Format-PairingError "$($E.Message)" } }
        if ($p -eq 'BTHUSB' -and $bad) {
            $text = "BTHUSB $id`: $(& $first)"
            return @{ Tag = 'Bluetooth'; Text = $text; Kind = $(if ($id -eq 17) { 'btcrash' }) }   # Join-BluetoothCrashes
        }
        if ($p -match '^mtk' -and $bad) {
            $tag = if ($p -match 'bt') { 'Bluetooth' } else { 'Wi-Fi' }
            return @{ Tag = $tag; Text = "$p $id`: $(& $first)" }
        }
        if ($p -eq 'WLAN-AutoConfig' -and $id -in 8001, 8002, 8003) {
            $ssid = Get-MessageField $E 'SSID'
            $why = Get-MessageField $E 'Причина', 'Reason', 'Причина сбоя', 'Failure Reason'
            $what = @{ 8001 = 'Wi-Fi подключён'; 8002 = 'Wi-Fi не подключился'; 8003 = 'Wi-Fi отключён' }[$id]
            $text = $what + $(if ($ssid) { ": $ssid" } else { '' }) + $(if ($why -and $id -ne 8001) { " ($(Limit-Text $why 120))" } else { '' })
            return @{ Tag = 'Wi-Fi'; Text = $text }
        }
    }
    if ($S.Power) {
        if ($p -eq 'Kernel-Power' -and $id -eq 105) {
            $ac = Get-Prop $E 0
            $text = if ($null -eq $ac) { 'Смена источника питания' } elseif ([bool]$ac) { 'Питание: от сети' } else { 'Питание: от батареи' }
            $pct = Get-ChargePercent $E
            if ($null -ne $ac -and $null -ne $pct) { $text += " ($pct%)" }
            return @{ Tag = 'Питание'; Text = $text }
        }
        # Sleep (2026-12-13): this laptop has Modern Standby - its sleep is Kernel-Power 506 (in) and
        # 507 (out); 42 comes only for hibernation (the power button) and is followed by 107 (its time
        # is not reliable: left out) and Power-Troubleshooter 1 when it is back. Resolve-SleepRows
        # joins them: how long it slept, short wakes and sleeps left out
        # 2026-12-17: by the "Reason" of 506/507. Windows leaves and enters Modern Standby on its own
        # (battery budget, display burst) and on the way to hibernation and back ("Sleep, Hibernate, or
        # Shutdown"): no sleep and no wake for the user, left out. The reason of a 507 is who woke it
        # (Power-Troubleshooter says Unknown on this laptop)
        if ($p -eq 'Kernel-Power' -and $id -in 506, 507) {
            $why = Get-StandbyReason $E
            if ($why -and (Test-InternalStandby $why)) { return $null }
            $said = if ($why) { Format-StandbyReason $why } else { $null }
            if ($id -eq 506) { return @{ Tag = 'Питание'; Text = 'Уход в сон' + $(if ($said) { " ($said)" } else { '' }); Kind = 'sleep' } }
            return @{ Tag = 'Питание'; Text = 'Выход из сна'; Kind = 'wake'; Source = $said }
        }
        if ($p -eq 'Kernel-Power' -and $id -eq 42) {
            $state = ConvertTo-Number (Get-Prop $E 0)   # TargetState: 5 hibernation, 2-4 sleep S1-S3
            $why = Get-SleepReason $E
            $text = if ($state -eq 5) { 'Уход в гибернацию' } elseif ($state -ge 2 -and $state -le 4) { 'Уход в сон' } else { "Уход в сон или гибернацию (состояние $state)" }
            if ($why) { $text += ", причина: $why" }
            return @{ Tag = 'Питание'; Text = $text; Kind = $(if ($state -eq 5) { 'hibernate' } else { 'sleep' }) }
        }
        if ($p -eq 'Power-Troubleshooter' -and $id -eq 1) {
            $src = Get-MessageField $E 'Источник выхода', 'Wake Source'
            $src = if ($src -and $src -notmatch '^(Unknown|Неизвестно|Неизвестный|Нет данных|0)$') { Limit-Text $src 100 } else { $null }
            # 2026-12-17: the real time of waking is its Wake Time: the event itself may come seconds
            # later, and 107 after hibernation carries the time before it (21:49:47 for a wake at 00:50:18)
            return @{ Tag = 'Питание'; Text = 'Выход из сна'; Kind = 'resume'; Source = $src; Time = (Get-TroubleshooterTime $E 'Wake Time', 'Время выхода') }
        }
        if ($p -eq 'Kernel-General' -and $id -eq 12) { return @{ Tag = 'Питание'; Text = 'Windows запущена' } }
        if ($p -eq 'Kernel-General' -and $id -eq 13) { return @{ Tag = 'Питание'; Text = 'Windows выключена' } }
        if ($p -eq 'User32' -and $id -eq 1074) { return @{ Tag = 'Питание'; Text = Format-ShutdownRequest $E } }
    }
    if ($S.Updates -and $p -eq 'WindowsUpdateClient' -and $id -in 19, 20) {
        $title = Get-UpdateTitle $E
        if (-not $title -or (Test-QuietUpdate $title)) { return $null }
        if ($id -eq 19) { return @{ Tag = 'Обновления'; Text = "Установлено: $(Limit-Text $title 160)" } }
        $err = Get-UpdateError $E
        return @{ Tag = 'Обновления'; Text = "Не установилось: $(Limit-Text $title 160)" + $(if ($err) { ", ошибка $err" } else { '' }) }
    }
    if ($S.AppCrashes) {
        if ($p -eq 'Application Error' -and $id -eq 1000) {
            $app = Get-Prop $E 0; $module = Get-Prop $E 3; $code = Get-Prop $E 6
            if (-not $app) { return @{ Tag = 'Программа'; Text = "Падение программы: $(& $first)" } }
            return @{ Tag = 'Программа'; Text = "Падение: $app" + $(if ($module) { ", модуль $module" } else { '' }) + $(if ($code) { ", код $code" } else { '' }) }
        }
        if ($p -eq 'Application Hang' -and $id -eq 1002) {
            $app = Get-Prop $E 0
            return @{ Tag = 'Программа'; Text = 'Зависла и закрыта: ' + $(if ($app) { $app } else { & $first }) }
        }
    }
    $null
}

# ---------- reading the event logs ----------

function Get-TimeXPath([DateTime]$Since) {
    "TimeCreated[@SystemTime>='$($Since.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", $Invariant))']"
}

# The XPath queries: which events of which log are read at all (Get-EventEntry picks from them).
# System: every error and warning, and the informational events of the providers below
$InfoProviders = 'Microsoft-Windows-Kernel-Power', 'Microsoft-Windows-Kernel-General', 'Microsoft-Windows-Power-Troubleshooter',
    'User32', 'EventLog', 'Microsoft-Windows-WER-SystemErrorReporting', 'BugCheck', 'Microsoft-Windows-WHEA-Logger', 'Display'
function Get-Queries([DateTime]$Since, $S) {
    $time = Get-TimeXPath $Since
    $providers = @($InfoProviders | ForEach-Object { "@Name='$_'" }) -join ' or '
    # and two informational events of other providers: a USB device that keeps the laptop from
    # sleeping deeply, and the updates installed
    $extra = "(Provider[@Name='Microsoft-Windows-USB-USBHUB3'] and EventID=196)"
    if ($S.Updates) { $extra += " or (Provider[@Name='Microsoft-Windows-WindowsUpdateClient'] and (EventID=19 or EventID=20))" }
    $q = @(@{ Log = 'System'; XPath = "*[System[$time and (Level=1 or Level=2 or Level=3 or Provider[$providers] or $extra)]]" })
    if ($S.Crashes -or $S.AppCrashes) { $q += @{ Log = 'Application'; XPath = "*[System[$time and (EventID=1000 or EventID=1001 or EventID=1002)]]" } }
    if ($S.BtWifi) { $q += @{ Log = 'Microsoft-Windows-WLAN-AutoConfig/Operational'; XPath = "*[System[$time and (EventID=8001 or EventID=8002 or EventID=8003)]]" } }
    $q
}

# New memory dumps (blue screens: Minidump; driver resets: LiveKernelReports)
function Get-DumpEntries([DateTime]$Since, [DateTime]$UpTo = [DateTime]::MaxValue) {
    if (-not $env:SystemRoot) { return }   # never a search from the root of the disk
    $folders = @((Join-Path $env:SystemRoot 'Minidump'), (Join-Path $env:SystemRoot 'LiveKernelReports') | Where-Object { [IO.Directory]::Exists($_) })
    if (-not $folders.Count) { return }
    foreach ($f in @(Get-ChildItem -LiteralPath $folders -Recurse -File -Filter '*.dmp' -ErrorAction SilentlyContinue)) {
        if ($f.LastWriteTime -lt $Since -or $f.LastWriteTime -ge $UpTo) { continue }
        $what = if ($f.FullName -match '(?i)\\LiveKernelReports\\') { 'Новый живой дамп (без перезагрузки)' } else { 'Новый дамп синего экрана' }
        [pscustomobject]@{ Time = $f.LastWriteTime; Tag = 'Сбой'; Text = "${what}: $($f.FullName) ($([Math]::Round($f.Length / 1MB, 1)) МБ)"; Once = $false; Key = $null; Kind = $null; Source = $null }
    }
}

# Entries since $Since (and before $UpTo), in time order: @{ Time; Tag; Text; Once; Key; Kind; Source }. An entry that
# says its own time (a WER report: the time of the crash) stands there, unless that is before $Since:
# then at the time of the event (2026-12-13: after a clearing of the log the crashes of 03.12 came
# back above the line "Лог очищен"). Sleep and power lines are joined later, with the log
# (Resolve-SleepRows, Add-PowerContext)
function Get-NewEntries([DateTime]$Since, $S, [DateTime]$UpTo = [DateTime]::MaxValue) {
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($q in Get-Queries $Since $S) {
        $events = @()
        try { $events = @(Get-WinEvent -LogName $q.Log -FilterXPath $q.XPath -ErrorAction SilentlyContinue) } catch { }   # no events, no such log
        foreach ($e in $events) {
            if (-not $e -or $e.TimeCreated -ge $UpTo) { continue }   # not in the query: Windows limits how long that may be
            $entry = Get-EventEntry $e $S
            if (-not $entry) { continue }
            $time = if ($entry.Time -and $entry.Time -ge $Since) { $entry.Time } else { $e.TimeCreated }
            $rows.Add([pscustomobject]@{ Time = $time; Tag = $entry.Tag; Text = $entry.Text; Once = [bool]$entry.Once; Key = $entry.Key; Kind = $entry.Kind; Source = $entry.Source })
        }
    }
    if ($S.Crashes) { foreach ($d in Get-DumpEntries $Since $UpTo) { $rows.Add($d) } }
    @(Join-BluetoothCrashes @($rows | Sort-Object Time))
}

# ---------- the log ----------

function Format-LogLine([DateTime]$Time, [string]$Tag, [string]$Text) { '{0}  [{1}] {2}' -f $Time.ToString($TimeFormat, $Invariant), $Tag, $Text }

# Log lines for the entries: the same entry repeated in a row is one line with the count and the
# time of the last one. Entries marked Once are left out if their Key (or text) is in $Known already;
# the keys of the ones written are added to $script:NewKnown (kept in Reports.known)
$NewKnown = New-Object System.Collections.Generic.List[string]
function Format-Entries($Rows, $Known) {
    $seen = @{}
    foreach ($k in @($Known)) { if ($k) { $seen[$k] = $true } }
    $groups = New-Object System.Collections.Generic.List[object]
    foreach ($r in @($Rows)) {
        if (-not $r) { continue }
        if ($r.Once) {
            $key = if ($r.Key) { "$($r.Key)" } else { $r.Text }
            if ($seen.ContainsKey($key) -or $seen.ContainsKey($r.Text)) { continue }
            $seen[$key] = $true; $seen[$r.Text] = $true
            $script:NewKnown.Add($key)
        }
        $last = if ($groups.Count) { $groups[$groups.Count - 1] } else { $null }
        if ($last -and $last.Tag -eq $r.Tag -and $last.Text -eq $r.Text) { $last.Count++; $last.To = $r.Time; continue }
        $groups.Add([pscustomobject]@{ From = $r.Time; To = $r.Time; Tag = $r.Tag; Text = $r.Text; Count = 1 })
    }
    foreach ($g in $groups) {
        $text = $g.Text
        if ($g.Count -gt 1) {
            $end = if ($g.To.Date -eq $g.From.Date) { $g.To.ToString('HH:mm:ss', $Invariant) } else { $g.To.ToString('dd.MM HH:mm:ss', $Invariant) }
            $text += " (×$($g.Count), до $end)"
        }
        Format-LogLine $g.From $g.Tag $text
    }
}

# Texts of the Once entries already in the log ("Отчёт Windows (WER): ..."), to add each only once
function Get-KnownOnce([string[]]$Lines) {
    foreach ($l in @($Lines)) {
        if ("$l" -match '^\S+ \S+  \[Сбой\] (Отчёт Windows \(WER\): .*?)( \(×\d+, до [^)]*\))?$') { $Matches[1] }
    }
}

# The log and the new lines in time order; a line without a time stays with the line above it (the
# order of lines with the same time is kept: the log first, then the new ones). Lines older than
# $KeepFrom go
function Merge-LogLines([string[]]$Existing, [string[]]$Added, [DateTime]$KeepFrom) {
    $entries = New-Object System.Collections.Generic.List[object]
    $order = 0
    foreach ($line in @($Existing) + @($Added)) {
        if ($null -eq $line) { continue }
        $t = [DateTime]::MinValue
        if ($line.Length -ge 19 -and [DateTime]::TryParseExact($line.Substring(0, 19), $TimeFormat, $Invariant, [Globalization.DateTimeStyles]::None, [ref]$t)) {
            $entries.Add([pscustomobject]@{ Time = $t; Order = $order++; Lines = [System.Collections.Generic.List[string]]@($line) })
        } elseif ($entries.Count) {
            $entries[$entries.Count - 1].Lines.Add($line)
        } elseif ($line.Trim()) {
            $entries.Add([pscustomobject]@{ Time = [DateTime]::MinValue; Order = $order++; Lines = [System.Collections.Generic.List[string]]@($line) })
        }
    }
    foreach ($e in @($entries | Where-Object { $_.Time -eq [DateTime]::MinValue -or $_.Time -ge $KeepFrom } | Sort-Object Time, Order)) { $e.Lines }
}

# Up to when the events are in the log (Reports.state), $null if unknown
function Read-State {
    try {
        $t = [DateTime]::Parse(([IO.File]::ReadAllText($StateFile)).Trim(), $Invariant, [Globalization.DateTimeStyles]::RoundtripKind)
        return $t.ToLocalTime()
    } catch { }
    $null
}

function Write-State([DateTime]$Time) { [IO.File]::WriteAllText($StateFile, $Time.ToUniversalTime().ToString('o', $Invariant)) }

# Keys of what is written only once (Reports.known: "yyyy-MM-dd<Tab>key" a line)
function Read-Known {
    try { if ([IO.File]::Exists($KnownFile)) { return @([IO.File]::ReadAllLines($KnownFile) | ForEach-Object { ($_ -split "`t", 2)[-1] } | Where-Object { $_ }) } } catch { }
    @()
}

# Adds keys to Reports.known; the last 1000 are kept
function Add-Known([string[]]$Keys) {
    if (-not @($Keys).Count) { return }
    $old = @()
    try { if ([IO.File]::Exists($KnownFile)) { $old = @([IO.File]::ReadAllLines($KnownFile) | Where-Object { $_ }) } } catch { }
    $day = (Get-Date).ToString('yyyy-MM-dd', $Invariant)
    $all = @($old) + @($Keys | ForEach-Object { "$day`t$_" })
    if ($all.Count -gt 1000) { $all = $all[($all.Count - 1000)..($all.Count - 1)] }
    [IO.File]::WriteAllLines($KnownFile, [string[]]$all, (New-Object Text.UTF8Encoding $true))
}

# The log opened for rewriting, locked: the others that append to it wait (they try again for 3 s).
# Tried for up to 10 s; $null if it stays busy
function Open-LogLocked {
    for ($i = 0; $i -lt 100; $i++) {
        try { return [IO.File]::Open($LogFile, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None) }
        catch [IO.IOException] { Start-Sleep -Milliseconds 100 }
    }
    $null
}

function Read-LogLines($Stream) {
    $buf = New-Object byte[] $Stream.Length
    [void]$Stream.Seek(0, [IO.SeekOrigin]::Begin)
    $n = 0; while ($n -lt $buf.Length) { $r = $Stream.Read($buf, $n, $buf.Length - $n); if ($r -le 0) { break }; $n += $r }
    $text = [Text.Encoding]::UTF8.GetString($buf, 0, $n).TrimStart([char]0xFEFF)
    @($text -split "`r?`n" | Where-Object { $_ -ne '' })
}

function Write-LogLines($Stream, [string[]]$Lines) {
    $text = if (@($Lines).Count) { (@($Lines) -join "`r`n") + "`r`n" } else { '' }
    $bytes = [byte[]](0xEF, 0xBB, 0xBF) + [Text.Encoding]::UTF8.GetBytes($text)
    [void]$Stream.Seek(0, [IO.SeekOrigin]::Begin)
    $Stream.SetLength(0)
    $Stream.Write($bytes, 0, $bytes.Length)
}

# Adds the events since the last time to the log. Returns @{ Added; Since; LogFile }. The last
# $JournalLag seconds are left for the next time: Windows may put an event into the journal a little
# later than its time (25.12.2026: the laptop fell asleep in the second of a collection, its
# Kernel-Power 506 was not there yet and, being before the time in Reports.state, was never read again)
$JournalLag = 10
function Update-ReportLog {
    $read = Read-ModuleSettings 'Reports' $DefaultSettings
    $S = $read.Values
    $now = Get-Date
    $upTo = $now.AddSeconds(-$JournalLag)
    $upTo = $upTo.AddTicks(-($upTo.Ticks % 10000))   # whole milliseconds, as the queries ask: no event twice
    $since = Read-State
    if (-not $since -or $since -gt $now) { $since = $now.AddDays(-[Math]::Max(1, [int]$S.FirstDays)) }
    # collected or cleared a moment ago: nothing to read yet, the time in Reports.state stays
    if ($since -ge $upTo) { return [pscustomobject]@{ Added = 0; Since = $since; LogFile = $LogFile } }
    $rows = @(Get-NewEntries $since $S $upTo)   # reading the event logs takes time: before the log is locked
    $fs = Open-LogLocked
    if (-not $fs) { throw "лог занят другой программой больше 10 с: $LogFile" }
    try {
        $old = @(Read-LogLines $fs)
        $rows = @(Add-PowerContext @(Resolve-SleepRows $rows (Get-LastSleep $old)))
        $script:NewKnown.Clear()
        $new = @(Format-Entries $rows (@(Get-KnownOnce $old) + @(Read-Known)))
        if ($read.Note -and -not @($old | Where-Object { "$_".EndsWith($read.Note) }).Count) { $new = @(Format-LogLine $now 'Отчёты' $read.Note) + $new }
        $keepFrom = $now.Date.AddDays(-[Math]::Max(1, [int]$S.KeepDays))
        $all = @(Merge-LogLines $old $new $keepFrom)
        if ($new.Count -or $all.Count -ne $old.Count -or $fs.Length -eq 0) { Write-LogLines $fs $all }
    } finally { $fs.Dispose() }
    try { Add-Known @($script:NewKnown) } catch { }
    Write-State $upTo
    [pscustomobject]@{ Added = $new.Count; Since = $since; LogFile = $LogFile }
}

if ($MyInvocation.InvocationName -eq '.') { return }   # dot-sourced (the tests): the functions only

$result = Update-ReportLog
if ($Open) {
    Write-Host "Добавлено строк: $($result.Added) (события с $($result.Since.ToString('dd.MM.yyyy HH:mm'))). Лог: $($result.LogFile)"
    Start-Process notepad.exe -ArgumentList "`"$($result.LogFile)`""
} else {
    $result
}
