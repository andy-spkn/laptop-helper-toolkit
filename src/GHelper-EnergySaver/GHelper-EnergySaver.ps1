# GHelper-EnergySaver.ps1 - version 2026-12-22.1
# Windows Energy Saver lowers the G-Helper mode and the screen brightness by one step
# (Modes in section EnergySaver of settings.psd1 in the main folder; the defaults are below):
#   plugged in: OFF -> Turbo, 100%      ON -> Balanced, 75%
#   on battery: OFF -> Balanced, 75%    ON -> Silent, 50%
# Both are set when the power source changes and when Energy Saver is toggled;
# a mode or brightness changed manually stays until one of those happens.
# What is already set (G-Helper mode from its config.json, current brightness) is not set again.
# While the lock screen, sign-in screen or a UAC prompt is shown, keys can't reach G-Helper:
# the mode is set right after unlock. Only one copy of the script runs at a time.
# Event-driven, no polling: Windows notifies the script when Energy Saver
# (GUID_ENERGY_SAVER_STATUS, covers both manual and automatic) or the power source changes.
# Requires Windows PowerShell 5.1 (powershell.exe).

$ErrorActionPreference = 'Stop'
$Version = '2026-12-22.1'
# The one log of the utility: Logs in its main folder (the folder above this module's); where that can
# not be made, %LOCALAPPDATA% (so too when dot-sourced without a file: the tests)
$LogDir = $env:LOCALAPPDATA
if ($PSScriptRoot) {
    try { $LogDir = (New-Item -ItemType Directory -Force -Path (Join-Path (Split-Path $PSScriptRoot) 'Logs')).FullName } catch { }
}
$LogFile = Join-Path $LogDir 'Laptop-Helper-Toolkit.log'

# Appends a line to the one log. The utility and its other modules write there too, and the reports
# rewrite it in time order: a busy file is tried again for up to 3 s. $true if written
function Add-UtilityLogLine([string]$Line, [string]$Path = $LogFile) {
    $bytes = [Text.Encoding]::UTF8.GetBytes("$Line`r`n")
    for ($i = 0; $i -lt 30; $i++) {
        try {
            $fs = [IO.File]::Open($Path, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::Read)
            try {
                if ($fs.Length -eq 0) { $fs.Write([byte[]](0xEF, 0xBB, 0xBF), 0, 3) }   # UTF-8 with BOM, as the utility writes it
                $fs.Write($bytes, 0, $bytes.Length)
            } finally { $fs.Dispose() }
            return $true
        } catch [IO.IOException] { Start-Sleep -Milliseconds 100 }
        catch { return $false }
    }
    $false
}

function Write-Log([string]$Text) {
    $line = '{0:yyyy-MM-dd HH:mm:ss}  [Energy Saver] {1}' -f (Get-Date), $Text
    Write-Host $line
    [void](Add-UtilityLogLine $line)   # a failed log write must not stop the script
}

trap { Write-Log "ОШИБКА: $_"; exit 1 }

# Only one copy: a manual test run next to the scheduled task would do every action twice
$mutex = New-Object Threading.Mutex $false, 'Local\GHelper-EnergySaver'
try { $single = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $single = $true }
if (-not $single) { Write-Log 'Уже запущена другая копия, эта закрывается'; exit 0 }

# G-Helper uses config.json next to GHelper.exe if it exists, otherwise %AppData%\GHelper\config.json
function Find-GHelperConfig($Process) {
    if ($Process.Path) {
        $portable = Join-Path (Split-Path $Process.Path) 'config.json'
        if (Test-Path $portable) { return $portable }
    }
    Join-Path $env:APPDATA 'GHelper\config.json'
}

# G-Helper's saved settings, $null if unreadable. G-Helper saves them 2 s after each change.
function Read-GHelperConfig {
    try { Get-Content -Path $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
}

# Waits up to $Seconds until G-Helper's saved current mode is $Id; returns $true if it is.
function Wait-GHelperMode($Id, [int]$Seconds) {
    if ($null -eq $Id) { return $false }
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Read-GHelperConfig).performance_mode -ne $Id) {
        if ((Get-Date) -ge $deadline) { return $false }
        Start-Sleep -Milliseconds 500
    }
    $true
}

function Get-PowerSource { if ([EnergySaverWatch]::OnBattery) { 'Battery' } else { 'AC' } }

# Presses the G-Helper hotkey for $Target and waits until G-Helper saves the mode. Right after
# logon G-Helper may not take hotkeys yet, so up to 3 tries. Returns '' (done on the first try),
# a note for the log, 'locked' (keys can't be sent now) or 'changed' (power source or Energy
# Saver changed meanwhile: the old target is no longer valid).
function Set-GHelperMode($Target, $Source, $Saver) {
    for ($try = 1; $try -le 3; $try++) {
        if (-not [EnergySaverWatch]::CanSendKeys) { return 'locked' }
        [EnergySaverWatch]::PressCtrlShiftAlt($Target.Key)
        $saved = Wait-GHelperMode $Target.Id 10
        # checked first: after a power change G-Helper restores its own mode, which may match by chance
        if ((Get-PowerSource) -ne $Source -or [EnergySaverWatch]::EnergySaverOn -ne $Saver) { return 'changed' }
        if ($saved) { return $(if ($try -gt 1) { "с попытки $try" } else { '' }) }
    }
    'G-Helper не подтвердил'
}

# Built-in display brightness in %, $null if there is none (e.g. lid closed, external monitor only)
function Get-Brightness {
    try { (Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness | Select-Object -First 1).CurrentBrightness }
    catch { $null }
}

# Sets built-in display brightness in %; returns $true on success
function Set-Brightness([int]$Percent) {
    try {
        Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightnessMethods |
            Invoke-CimMethod -MethodName WmiSetBrightness -Arguments @{ Timeout = [uint32]1; Brightness = [byte]$Percent } |
            Out-Null
        $true
    } catch { $false }
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class EnergySaverWatch
{
    delegate uint PowerSettingCallback(IntPtr context, uint type, IntPtr setting);

    [DllImport("user32.dll")]
    static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extraInfo);

    [DllImport("user32.dll")]
    static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);

    [DllImport("user32.dll")]
    static extern bool CloseDesktop(IntPtr desktop);

    [DllImport("powrprof.dll")]
    static extern uint PowerSettingRegisterNotification(ref Guid settingGuid, uint flags,
        IntPtr recipient, out IntPtr registrationHandle);

    static readonly AutoResetEvent Changed = new AutoResetEvent(false);
    static PowerSettingCallback callback;   // kept in a field so the GC never frees it
    static volatile int powerSource = -1;   // GUID_ACDC_POWER_SOURCE: 0 AC, 1 battery, 2 UPS
    static volatile int energySaver = -1;   // GUID_ENERGY_SAVER_STATUS: 0 off, 1 standard, 2 high savings

    public static void Start()
    {
        callback = OnSettingChanged;
        Subscribe("5d3e9a59-e9d5-4b00-a6bd-ff34ff516548", 0);   // GUID_ACDC_POWER_SOURCE
        Subscribe("550e8400-e29b-41d4-a716-446655440000", 1);   // GUID_ENERGY_SAVER_STATUS

        // Windows sends the current values right after subscribing
        while (powerSource < 0 || energySaver < 0)
            if (!Changed.WaitOne(5000))
                throw new Exception("No initial power notifications from Windows");
    }

    public static bool OnBattery { get { return powerSource == 1; } }

    public static bool EnergySaverOn { get { return energySaver > 0; } }

    // Blocks until Energy Saver or the power source changes (true) or the timeout passes (false);
    // -1 waits without a timeout.
    public static bool WaitForChange(int milliseconds)
    {
        return Changed.WaitOne(milliseconds);
    }

    // False while the lock screen, sign-in screen or a UAC prompt is shown: keys sent then are lost
    public static bool CanSendKeys
    {
        get
        {
            IntPtr desktop = OpenInputDesktop(0, false, 0x0100 /* DESKTOP_SWITCHDESKTOP */);
            if (desktop == IntPtr.Zero) return false;
            CloseDesktop(desktop);
            return true;
        }
    }

    public static void PressCtrlShiftAlt(byte fKey)
    {
        byte[] keys = { 0x11, 0x10, 0x12, fKey };   // Ctrl, Shift, Alt, F-key
        foreach (byte k in keys) keybd_event(k, 0, 0, UIntPtr.Zero);
        for (int i = keys.Length - 1; i >= 0; i--) keybd_event(keys[i], 0, 2 /* KEYEVENTF_KEYUP */, UIntPtr.Zero);
    }

    static void Subscribe(string guid, int id)
    {
        // DEVICE_NOTIFY_SUBSCRIBE_PARAMETERS { Callback, Context = id }, kept for the process lifetime
        IntPtr subscribe = Marshal.AllocHGlobal(2 * IntPtr.Size);
        Marshal.WriteIntPtr(subscribe, Marshal.GetFunctionPointerForDelegate(callback));
        Marshal.WriteIntPtr(subscribe, IntPtr.Size, new IntPtr(id));

        Guid setting = new Guid(guid);
        IntPtr registration;
        uint error = PowerSettingRegisterNotification(ref setting, 2 /* DEVICE_NOTIFY_CALLBACK */,
            subscribe, out registration);
        if (error != 0)
            throw new Exception("PowerSettingRegisterNotification failed for " + guid + ", error " + error);
    }

    static uint OnSettingChanged(IntPtr context, uint type, IntPtr setting)
    {
        int value = Marshal.ReadInt32(setting, 20);   // POWERBROADCAST_SETTING.Data (after GUID + DataLength)
        if (context == IntPtr.Zero) powerSource = value; else energySaver = value;
        Changed.Set();
        return 0;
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
'@

# G-Helper modes: id in its config.json and F-key of its Ctrl+Shift+Alt hotkey
$GHelperModes = @{
    Balanced = @{ Id = 0; Key = 0x80 }   # F17
    Turbo    = @{ Id = 1; Key = 0x81 }   # F18
    Silent   = @{ Id = 2; Key = 0x7F }   # F16
}
# Power source -> Energy Saver state -> G-Helper mode and screen brightness (%). Defaults; Modes in
# section EnergySaver of settings.psd1 in the main folder overrides them
$DefaultModes = @{
    AC      = @{ $false = 'Turbo',    100; $true = 'Balanced', 75 }
    Battery = @{ $false = 'Balanced', 75;  $true = 'Silent',   50 }
}

# Settings: section EnergySaver of settings.psd1 in the main folder of the utility, one file for all its
# settings (2026-12-17; the utility changes it from its menu). A value that is
# missing there or is of another kind than its default keeps the default; a file that can not be
# read leaves all defaults. Returns @{ Values; Note } (Note: what went wrong, for the log)
function Read-ModuleSettings([hashtable]$Defaults) {
    $values = @{} + $Defaults
    $file = if ($PSScriptRoot) { Join-Path (Split-Path $PSScriptRoot) 'settings.psd1' } else { $null }
    if (-not $file -or -not [IO.File]::Exists($file)) { return @{ Values = $values; Note = 'settings.psd1 не найден, взяты значения по умолчанию' } }
    try { $data = Import-PowerShellDataFile -Path $file }
    catch { return @{ Values = $values; Note = "settings.psd1 не читается, взяты значения по умолчанию: $_" } }
    $data = $data['EnergySaver']
    if ($data -isnot [hashtable]) { return @{ Values = $values; Note = 'settings.psd1: нет раздела EnergySaver, взяты значения по умолчанию' } }
    $skipped = @()
    foreach ($k in @($Defaults.Keys)) {
        if (-not $data.ContainsKey($k)) { $skipped += $k; continue }
        $v = $data[$k]; $d = $Defaults[$k]
        $same = ($d -is [bool] -and $v -is [bool]) -or ($d -is [int] -and $v -is [int]) -or
            ($d -is [string] -and $v -is [string]) -or ($d -is [hashtable] -and $v -is [hashtable])
        if ($same) { $values[$k] = $v } else { $skipped += $k }
    }
    $note = if ($skipped.Count) { "settings.psd1, раздел EnergySaver: для $($skipped -join ', ') взято значение по умолчанию (нет в файле или не того вида)" } else { $null }
    @{ Values = $values; Note = $note }
}

# Modes from the file only if every one of the 4 cases is a known mode and a brightness of 0-100
function Test-Modes($M) {
    if ($M -isnot [hashtable]) { return $false }
    foreach ($src in 'AC', 'Battery') {
        if ($M[$src] -isnot [hashtable]) { return $false }
        foreach ($saver in $false, $true) {
            $v = @($M[$src][$saver])
            if ($v.Count -ne 2 -or -not $GHelperModes.ContainsKey("$($v[0])") -or $v[1] -isnot [int] -or $v[1] -lt 0 -or $v[1] -gt 100) { return $false }
        }
    }
    $true
}
$SettingsRead = Read-ModuleSettings @{ Modes = $DefaultModes }
$Modes = $SettingsRead.Values.Modes
if (-not (Test-Modes $Modes)) { $Modes = $DefaultModes; $SettingsRead.Note = 'settings.psd1: Modes - не полная таблица режимов и яркости, взяты значения по умолчанию' }
$session = $null   # power source of the current session ($null: not started yet)
$handled = $null   # Energy Saver state already handled in this session ($null: none yet)
$waited  = $false  # the mode had to wait for unlock

[EnergySaverWatch]::Start()
# Which version runs, for the utility: after an update it restarts a module that runs from an older
# file (2026-12-22: by the log alone it could not tell once the log was cleared)
try { [IO.File]::WriteAllText((Join-Path $LogDir 'EnergySaver.running'), "$PID $Version") } catch { }
Write-Log "Запущен (версия $Version)"
# a line when Windows shuts down or the user signs out (2026-12-13): the process is ended then
try { [SessionEndLog]::Start($LogFile, '[Energy Saver] ', 'Остановлен: Windows выключается или перезагружается', 'Остановлен: выход из учётной записи') } catch { }
if ($SettingsRead.Note) { Write-Log $SettingsRead.Note }

while ($true) {
    $source = Get-PowerSource
    if ($source -ne $session) {
        # Plugged in, unplugged or just started: G-Helper restores the mode it remembers for this
        # power source (performance_1 = AC, performance_0 = battery) 2 s after the change.
        # Wait until it has done so and saved it, otherwise it would override our mode.
        $session = $source
        $handled = $null
        while (-not ($process = Get-Process -Name GHelper -ErrorAction SilentlyContinue)) { Start-Sleep -Seconds 5 }
        $ConfigFile = Find-GHelperConfig $process[0]
        Start-Sleep -Seconds 5
        $restored = (Read-GHelperConfig)."performance_$(if ($source -eq 'AC') { 1 } else { 0 })"
        [void](Wait-GHelperMode $restored 10)
        continue   # re-check: the power source may have changed again meanwhile
    }
    $saver = [EnergySaverWatch]::EnergySaverOn
    if ($saver -ne $handled) {
        $mode, $brightness = $Modes[$source][$saver]
        $line = "$(if ($source -eq 'AC') { 'Зарядка' } else { 'Батарея' }), энергосбережение $(if ($saver) { 'вкл.' } else { 'выкл.' }) -> $mode"
        $target = $GHelperModes[$mode]
        if ((Read-GHelperConfig).performance_mode -eq $target.Id) {
            $line += ' (уже стоит)'
        } else {
            $result = Set-GHelperMode $target $source $saver
            if ($result -eq 'locked') {
                # check again every 5 s until unlock, or at once if something changes
                $waited = $true
                [void][EnergySaverWatch]::WaitForChange(5000)
                continue
            }
            if ($result -eq 'changed') { Write-Log "$line (прервано: питание или энергосбережение снова сменились)"; continue }
            if ($waited) { $line += ' (после разблокировки)' }
            if ($result) { $line += " ($result)" }
        }
        $waited = $false
        # after the mode: G-Helper may switch the Windows power plan, which has its own brightness
        $line += ", яркость $brightness%"
        $current = Get-Brightness
        if ($null -eq $current) { $line += ' (нет встроенного экрана)' }
        elseif ($current -eq $brightness) { $line += ' (уже стоит)' }
        elseif (-not (Set-Brightness $brightness)) { $line += ' (не удалось)' }
        Write-Log $line
        $handled = $saver
    }
    [void][EnergySaverWatch]::WaitForChange(-1)
}
