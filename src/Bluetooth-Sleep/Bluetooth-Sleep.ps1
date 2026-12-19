# Bluetooth-Sleep.ps1 - version 2026-12-19.7
# Module "Bluetooth Sleep" of Laptop Helper Toolkit: the built-in Bluetooth (MediaTek MT7921 on the
# TUF A17) keeps working in Modern Standby while a phone, headphones or a mouse talk to it, and the
# laptop does not sleep deeply (USBHUB3 196 "USB device draining system power when system is idle",
# VID 13D3 PID 3563, 18.12.2026). This script turns Bluetooth off when the screen goes off (that is
# when Modern Standby starts: idle timeout, lid, Fn+F11) and on again when the screen comes back -
# only if it was on before and only on battery (OnlyOnBattery). A Bluetooth that the user turned off
# himself stays off. Turned off by this script and the computer restarted or the script stopped:
# turned on again at the next start (Logs\BluetoothSleep.state).
# Event-driven, no polling: Windows notifies the script when the screen (GUID_CONSOLE_DISPLAY_STATE)
# or the power source (GUID_ACDC_POWER_SOURCE) changes. Bluetooth is switched like the switch in Quick
# Settings (Windows.Devices.Radios), not by disabling the device. Only one copy runs at a time.
# Settings: section BluetoothSleep of settings.psd1 in the main folder. Windows PowerShell 5.1.

$ErrorActionPreference = 'Stop'
$Version = '2026-12-19.7'
# The one log of the utility: Logs in its main folder (the folder above this module's); where that can
# not be made, %LOCALAPPDATA% (so too when dot-sourced without a file: the tests)
$LogDir = $env:LOCALAPPDATA
if ($PSScriptRoot) {
    try { $LogDir = (New-Item -ItemType Directory -Force -Path (Join-Path (Split-Path $PSScriptRoot) 'Logs')).FullName } catch { }
}
$LogFile = Join-Path $LogDir 'Laptop-Helper-Toolkit.log'
$StateFile = Join-Path $LogDir 'BluetoothSleep.state'   # exists while Bluetooth is off because of this script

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
    $line = '{0:yyyy-MM-dd HH:mm:ss}  [Bluetooth Sleep] {1}' -f (Get-Date), $Text
    Write-Host $line
    [void](Add-UtilityLogLine $line)   # a failed log write must not stop the script
}

trap { Write-Log "ОШИБКА: $_"; exit 1 }

# Only one copy: two would fight over the switch
$mutex = New-Object Threading.Mutex $false, 'Local\Bluetooth-Sleep'
try { $single = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $single = $true }
if (-not $single) { Write-Log 'Уже запущена другая копия, эта закрывается'; exit 0 }

# Defaults; section BluetoothSleep of settings.psd1 in the main folder overrides them
$DefaultSettings = @{
    OnlyOnBattery = $true   # on the charger Bluetooth is left alone
}

# Settings: section BluetoothSleep of settings.psd1 in the main folder of the utility, one file for all its
# settings (the utility changes it from its menu). A value that is missing there or is of another kind
# than its default keeps the default; a file that can not be read leaves all defaults.
# Returns @{ Values; Note } (Note: what went wrong, for the log)
function Read-ModuleSettings([hashtable]$Defaults) {
    $values = @{} + $Defaults
    $file = if ($PSScriptRoot) { Join-Path (Split-Path $PSScriptRoot) 'settings.psd1' } else { $null }
    if (-not $file -or -not [IO.File]::Exists($file)) { return @{ Values = $values; Note = 'settings.psd1 не найден, взяты значения по умолчанию' } }
    try { $data = Import-PowerShellDataFile -Path $file }
    catch { return @{ Values = $values; Note = "settings.psd1 не читается, взяты значения по умолчанию: $_" } }
    $data = $data['BluetoothSleep']
    if ($data -isnot [hashtable]) { return @{ Values = $values; Note = 'settings.psd1: нет раздела BluetoothSleep, взяты значения по умолчанию' } }
    $skipped = @()
    foreach ($k in @($Defaults.Keys)) {
        if (-not $data.ContainsKey($k)) { $skipped += $k; continue }
        $v = $data[$k]; $d = $Defaults[$k]
        $same = ($d -is [bool] -and $v -is [bool]) -or ($d -is [int] -and $v -is [int]) -or ($d -is [string] -and $v -is [string])
        if ($same) { $values[$k] = $v } else { $skipped += $k }
    }
    $note = if ($skipped.Count) { "settings.psd1, раздел BluetoothSleep: для $($skipped -join ', ') взято значение по умолчанию (нет в файле или не того вида)" } else { $null }
    @{ Values = $values; Note = $note }
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class BluetoothSleepWatch
{
    delegate uint PowerSettingCallback(IntPtr context, uint type, IntPtr setting);

    [DllImport("powrprof.dll")]
    static extern uint PowerSettingRegisterNotification(ref Guid settingGuid, uint flags,
        IntPtr recipient, out IntPtr registrationHandle);

    static readonly AutoResetEvent Changed = new AutoResetEvent(false);
    static PowerSettingCallback callback;   // kept in a field so the GC never frees it
    static volatile int powerSource = -1;   // GUID_ACDC_POWER_SOURCE: 0 AC, 1 battery, 2 UPS
    static volatile int display = -1;       // GUID_CONSOLE_DISPLAY_STATE: 0 off, 1 on, 2 dimmed

    public static void Start()
    {
        callback = OnSettingChanged;
        Subscribe("5d3e9a59-e9d5-4b00-a6bd-ff34ff516548", 0);   // GUID_ACDC_POWER_SOURCE
        Subscribe("6fe69556-704a-47a0-8f24-c28d936fda47", 1);   // GUID_CONSOLE_DISPLAY_STATE

        // Windows sends the current values right after subscribing
        while (powerSource < 0 || display < 0)
            if (!Changed.WaitOne(5000))
                throw new Exception("No initial power notifications from Windows");
    }

    public static bool OnBattery { get { return powerSource == 1; } }

    // Off only when really off: dimmed is still on (the user may move the mouse)
    public static bool DisplayOff { get { return display == 0; } }

    public static bool WaitForChange(int milliseconds) { return Changed.WaitOne(milliseconds); }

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
        if (context == IntPtr.Zero) powerSource = value; else display = value;
        Changed.Set();
        return 0;
    }
}
'@

# ---------- the Bluetooth switch (Windows.Devices.Radios, as in Quick Settings) ----------

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Devices.Radios.Radio, Windows.System.Devices, ContentType = WindowsRuntime]
$null = [Windows.Devices.Radios.RadioAccessStatus, Windows.System.Devices, ContentType = WindowsRuntime]
$null = [Windows.Devices.Radios.RadioState, Windows.System.Devices, ContentType = WindowsRuntime]
$AsTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1

# The result of a WinRT operation; an exception after 10 s
function Wait-WinRt($Operation, [type]$ResultType) {
    $task = $AsTask.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
    if (-not $task.Wait(10000)) { throw 'Windows не ответила за 10 с' }
    $task.Result
}

# The Bluetooth radio, $null if there is none (adapter off in Device Manager, driver lost)
function Get-BluetoothRadio {
    $access = Wait-WinRt ([Windows.Devices.Radios.Radio]::RequestAccessAsync()) ([Windows.Devices.Radios.RadioAccessStatus])
    if ("$access" -ne 'Allowed') { throw "нет доступа к переключателю Bluetooth ($access)" }
    $radios = Wait-WinRt ([Windows.Devices.Radios.Radio]::GetRadiosAsync()) ([System.Collections.Generic.IReadOnlyList[Windows.Devices.Radios.Radio]])
    @($radios | Where-Object { "$($_.Kind)" -eq 'Bluetooth' })[0]
}

# 'On', 'Off', 'Disabled' (device off), 'Unknown' or 'none'
function Get-BluetoothState {
    $r = Get-BluetoothRadio
    if (-not $r) { return 'none' }
    "$($r.State)"
}

# $null when done, else what went wrong (for the log)
function Set-BluetoothState([string]$State) {
    try {
        $r = Get-BluetoothRadio
        if (-not $r) { return 'адаптер Bluetooth не найден' }
        $res = Wait-WinRt ($r.SetStateAsync([Windows.Devices.Radios.RadioState]$State)) ([Windows.Devices.Radios.RadioAccessStatus])
        if ("$res" -ne 'Allowed') { return "Windows не дала переключить ($res)" }
        $null
    } catch { "$_" }
}

function Set-StateFile([bool]$On) {
    try {
        if ($On) { [IO.File]::WriteAllText($StateFile, (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) }
        elseif ([IO.File]::Exists($StateFile)) { [IO.File]::Delete($StateFile) }
    } catch { }
}

# Bluetooth back on, if this script turned it off. $Why: the start of the log line
function Restore-Bluetooth([string]$Why) {
    if (-not [IO.File]::Exists($StateFile)) { return }
    $err = Set-BluetoothState 'On'
    if ($err) { Write-Log "$Why -> не удалось включить Bluetooth: $err"; return }   # the state file stays: tried again next time
    Set-StateFile $false
    Write-Log "$Why -> Bluetooth включён обратно"
}

$SettingsRead = Read-ModuleSettings $DefaultSettings
$OnlyOnBattery = $SettingsRead.Values.OnlyOnBattery

[BluetoothSleepWatch]::Start()
Write-Log "Запущен (версия $Version)"
if ($SettingsRead.Note) { Write-Log $SettingsRead.Note }
# turned off by the last run and never turned on again (restart, crash, update): on again now,
# unless the screen is off right now (then it stays off until the screen comes back)
if (-not [BluetoothSleepWatch]::DisplayOff) { Restore-Bluetooth 'Остался выключенным с прошлого раза' }

$wasOff = [BluetoothSleepWatch]::DisplayOff
while ($true) {
    [void][BluetoothSleepWatch]::WaitForChange(-1)
    $off = [BluetoothSleepWatch]::DisplayOff
    if ($off -eq $wasOff) { continue }   # only the power source changed (or dimmed <-> on)
    $wasOff = $off
    if ($off) {
        if ($OnlyOnBattery -and -not [BluetoothSleepWatch]::OnBattery) { continue }
        if ([IO.File]::Exists($StateFile)) { continue }   # already off because of us
        try { $state = Get-BluetoothState } catch { Write-Log "Экран погас: не удалось узнать состояние Bluetooth: $_"; continue }
        if ($state -ne 'On') { continue }   # off by the user, or no adapter: nothing to do, nothing to restore
        # the state file first: if Windows ends the process right after the switch, it is still turned on again
        Set-StateFile $true
        $err = Set-BluetoothState 'Off'
        if ($err) { Set-StateFile $false; Write-Log "Экран погас -> не удалось выключить Bluetooth: $err"; continue }
        Write-Log "Экран погас$(if ([BluetoothSleepWatch]::OnBattery) { ' (батарея)' } else { ' (зарядка)' }) -> Bluetooth выключен на время сна"
    } else {
        Restore-Bluetooth 'Экран включился'
    }
}
