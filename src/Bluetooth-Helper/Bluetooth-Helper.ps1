# Bluetooth-Helper.ps1 - version 2026-12-28.13
# Module "Bluetooth Helper" of Laptop Helper Toolkit (until 28.12.2026 "Bluetooth Sleep"). Two things:
# Bluetooth is off while the laptop sleeps, and it is brought back after the adapter drops out.
# 1. Sleep. The built-in Bluetooth (MediaTek MT7921 on the
# TUF A17) keeps working in Modern Standby while a phone, headphones or a mouse talk to it, and the
# laptop does not sleep deeply (USBHUB3 196 "USB device draining system power when system is idle",
# VID 13D3 PID 3563, 18.12.2026). This script turns Bluetooth off when the screen goes off (that is
# when Modern Standby starts: idle timeout, lid, Fn+F11) and on again when the screen comes back -
# only if it was on before and only on battery (OnlyOnBattery). A Bluetooth that the user turned off
# himself stays off. Turned off by this script and the computer restarted or the script stopped:
# turned on again at the next start (Logs\BluetoothHelper.state).
# Event-driven: Windows notifies the script when the screen (GUID_CONSOLE_DISPLAY_STATE)
# or the power source (GUID_ACDC_POWER_SOURCE) changes. Bluetooth is switched like the switch in Quick
# Settings (Windows.Devices.Radios), not by disabling the device. Only one copy runs at a time.
# 2. Dropping out. While the screen is on it looks every 15 s whether the adapter is still there
# (2026-12-21). Gone for a minute (the driver unloaded after a firmware crash, BTHUSB 17) - it is brought
# back without a restart of Windows (AutoRestore, RestoreTries): the MT7921 then hangs on its USB port as
# "Unknown USB Device (Device Descriptor Request Failed)", USB\VID_0000&PID_0002, and restarting that
# device brings it back (28.12.2026; not always: a deeper hang needs a restart). The utility shows what
# came of it as a notification.
#   -Restore    the same once, by hand, from the menu of the utility: a process of its own, also when the
#               module is off or not installed. Exit code 0: Bluetooth works.
# Settings: section BluetoothHelper of settings.psd1 in the main folder. Windows PowerShell 5.1.

param([switch]$Restore)

$ErrorActionPreference = 'Stop'
$Version = '2026-12-28.13'
$LogTag = 'Bluetooth Helper'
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
$StateFile = Join-Path $LogDir 'BluetoothHelper.state'   # exists while Bluetooth is off because of this script

trap { Write-Log "ОШИБКА: $_"; exit 1 }

# Only one copy: two would fight over the switch (-Restore runs beside it: Repair-Bluetooth has its own lock)
if (-not $Restore) {
    $mutex = New-Object Threading.Mutex $false, 'Local\Bluetooth-Helper'
    try { $single = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $single = $true }
    if (-not $single) { Write-Log 'Уже запущена другая копия, эта закрывается'; exit 0 }
}

# Defaults; section BluetoothHelper of settings.psd1 in the main folder overrides them
$DefaultSettings = @{
    OnlyOnBattery = $true   # on the charger Bluetooth is not turned off for the sleep
    AutoRestore   = $true   # bring Bluetooth back by itself when the adapter is gone for a minute
    RestoreTries  = 1       # how many times in a row
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class BluetoothWatch
{
    delegate uint PowerSettingCallback(IntPtr context, uint type, IntPtr setting);

    [DllImport("powrprof.dll")]
    static extern uint PowerSettingRegisterNotification(ref Guid settingGuid, uint flags,
        IntPtr recipient, out IntPtr registrationHandle);

    static readonly AutoResetEvent Changed = new AutoResetEvent(false);
    static PowerSettingCallback callback;   // kept in a field so the GC never frees it
    static volatile int powerSource = -1;   // GUID_ACDC_POWER_SOURCE: 0 AC, 1 battery, 2 UPS
    static volatile int display = -1;       // GUID_CONSOLE_DISPLAY_STATE: 0 off, 1 on, 2 dimmed
    static long offAt = 0;                  // when the display went off (UTC ticks)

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

    // Seconds since the display went off, the time asleep included (the clock, not a timer)
    public static double OffSeconds { get { return (DateTime.UtcNow.Ticks - Interlocked.Read(ref offAt)) / 1e7; } }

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
        if (context == IntPtr.Zero) powerSource = value;
        else
        {
            if (value == 0 && display != 0) Interlocked.Exchange(ref offAt, DateTime.UtcNow.Ticks);
            display = value;
        }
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

# The innermost message of an error: a failed WinRT task comes wrapped in AggregateException and
# MethodInvocationException ("One or more errors occurred.", 21.12.2026) - the real cause is inside
function Get-ErrorText($Err) {
    $e = if ($Err -is [Management.Automation.ErrorRecord]) { $Err.Exception } else { $Err }
    if ($e -isnot [Exception]) { return "$Err" }
    while ($e.InnerException) { $e = $e.InnerException }
    $text = "$($e.Message)".Trim()
    if ($e.HResult -and $e.HResult -ne -2146233088) { $text += ' (0x{0:X8})' -f $e.HResult }   # not the generic COR_E_EXCEPTION
    $text
}

# The result of a WinRT operation; an exception after 10 s
function Wait-WinRt($Operation, [type]$ResultType) {
    $task = $AsTask.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
    try { $done = $task.Wait(10000) } catch { throw (Get-ErrorText $_) }
    if (-not $done) { throw 'Windows не ответила за 10 с' }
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
        if (-not $r) { return $NoAdapterText }
        $res = Wait-WinRt ($r.SetStateAsync([Windows.Devices.Radios.RadioState]$State)) ([Windows.Devices.Radios.RadioAccessStatus])
        if ("$res" -ne 'Allowed') { return "Windows не дала переключить ($res)" }
        $null
    } catch { Get-ErrorText $_ }
}

function Set-StateFile([bool]$On) {
    try {
        if ($On) { [IO.File]::WriteAllText($StateFile, (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) }
        elseif ([IO.File]::Exists($StateFile)) { [IO.File]::Delete($StateFile) }
    } catch { }
}

# Bluetooth back on, if this script turned it off. $Why: the start of the log line. Right away; failed -
# again in 5 s, 3 tries in all (21.12.2026: right after waking from hibernation the adapter did not
# answer, one try failed). No adapter at all: it is waited for, up to 1 min ($AdapterWait), as after a
# crash it comes back by itself (22.12.2026: back after 30 s, while the log already said "failed").
# With -Once one try, no waiting. The screen off again in between: no more tries. All failed: the state
# file stays - tried again when the adapter is back (Watch-Adapter) and at the next wake. $true if on
$NoAdapterText = 'адаптер Bluetooth не найден'
$AdapterWait = 60
function Restore-Bluetooth([string]$Why, [switch]$Once) {
    if (-not [IO.File]::Exists($StateFile)) { return $true }
    $start = Get-Date
    $tries = 0        # the ones with the adapter there
    $gone = $false    # was there a try without the adapter
    while ($true) {
        $err = Set-BluetoothState 'On'
        $waited = [int]((Get-Date) - $start).TotalSeconds
        if (-not $err) {
            Set-StateFile $false
            $how = if ($gone) { " (адаптер появился через $waited с)" } elseif ($tries) { " (с $($tries + 1)-й попытки)" } else { '' }
            Write-Log "$Why -> Bluetooth включён обратно$how"
            return $true
        }
        if ($err -eq $NoAdapterText) {
            $gone = $true
            if (-not $Once -and $waited -ge $AdapterWait) {
                return (Invoke-LostBluetooth $start)   # Watch-Adapter goes on from here: not told twice
            }
        } else { $tries++ }
        if ($Once -or $tries -ge 3) {
            Write-Log "$Why -> не удалось включить Bluetooth за $(if ($Once) { '1 попытку' } else { '3 попытки' }): $err"
            return $false
        }
        Start-Sleep -Seconds 5
        if ([BluetoothWatch]::DisplayOff) { Write-Log "$Why -> Bluetooth не включился ($err), экран снова погас: включу при следующем пробуждении"; return $false }
    }
}

# Every 15 s while the screen is on: has the adapter gone (BTHUSB 17: the driver unloaded)? Usually
# it comes back by itself in a few seconds; gone for 1 min - Invoke-LostBluetooth. Back after that - a
# line too. Back and still off because of this script - turned on
$BtLostText = 'Bluetooth пропал и не вернулся за минуту'
$BtFailText = 'Bluetooth не поднялся сам - перезагрузите ноутбук'
$script:GoneSince = $null
$script:GoneTold = $false
function Watch-Adapter {
    try { $state = Get-BluetoothState } catch { return }   # Windows did not answer: no conclusion
    if ($state -in 'none', 'Unknown', 'Disabled') {
        if (-not $script:GoneSince) { $script:GoneSince = Get-Date }
        if (-not $script:GoneTold -and ((Get-Date) - $script:GoneSince).TotalSeconds -ge 60) {
            [void](Invoke-LostBluetooth $script:GoneSince)
        }
        return
    }
    if ($script:GoneTold) { Write-Log "Bluetooth снова на месте (пропадал на $([int]((Get-Date) - $script:GoneSince).TotalMinutes) мин)" }
    $script:GoneSince = $null; $script:GoneTold = $false
    if ($state -eq 'Off' -and [IO.File]::Exists($StateFile)) { [void](Restore-Bluetooth 'Адаптер Bluetooth снова доступен' -Once) }
}

# ---------- bringing the adapter back ----------

# Devices of Windows by a WQL filter, the ones there now
function Get-Devices([string]$Filter) {
    @(Get-CimInstance Win32_PnPEntity -Filter $Filter -ErrorAction Stop | Where-Object { $_ -and $_.Present -ne $false })
}
function Get-BluetoothAdapters { Get-Devices "PNPClass = 'Bluetooth' AND DeviceID LIKE 'USB%'" }
# USB devices that did not even say what they are: what a hung adapter looks like
function Get-HungPorts { Get-Devices "DeviceID LIKE 'USB\\VID_0000&PID_000%'" }

# Does Bluetooth work: the adapter is fine and Windows has its switch (on or off)
function Test-BluetoothUp {
    try { @(Get-BluetoothAdapters | Where-Object { "$($_.Status)" -eq 'OK' }).Count -and (Get-BluetoothState) -in 'On', 'Off' } catch { $false }
}

# pnputil, its exit code: 0 done, 3010 and 50 only after a restart of Windows
function Invoke-PnpUtil([string[]]$Arguments) {
    & pnputil.exe $Arguments | Out-Null   # no 2>&1: with "Stop" PowerShell 5.1 would throw on any text there
    $LASTEXITCODE
}

# One attempt: the hung USB port is restarted; none - the adapter, if it is there but does not work; then
# Windows looks for new devices, and the adapter is waited for up to $RepairWait s (a hung port that shows
# up meanwhile is restarted too). @{ Ok; How; Why; Stop }: How - what helped; Why - what is wrong;
# Stop - further attempts make no sense. One attempt at a time, the one from the menu included
$RepairWait = 30
function Repair-Bluetooth {
    $lock = New-Object Threading.Mutex $false, 'Local\Bluetooth-Helper-Repair'
    try { $own = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $own = $true }
    if (-not $own) { $lock.Dispose(); return @{ Ok = $false; Why = 'его уже поднимает другая попытка'; Stop = $true } }
    try {
        if (Test-BluetoothUp) { return @{ Ok = $true; How = '' } }
        $adapters = @(Get-BluetoothAdapters)
        if (@($adapters | Where-Object { [int]$_.ConfigManagerErrorCode -eq 22 }).Count) { return @{ Ok = $false; Why = 'адаптер отключён в Диспетчере устройств'; Stop = $true } }
        $codes = @()
        $ports = @(Get-HungPorts)
        $how = if ($ports.Count) { 'перезапущен зависший USB-порт' } elseif ($adapters.Count) { 'перезапущен адаптер' } else { 'Windows нашла адаптер заново' }
        foreach ($d in $(if ($ports.Count) { $ports } else { $adapters })) { $codes += Invoke-PnpUtil '/restart-device', "$($d.DeviceID)" }
        $null = Invoke-PnpUtil '/scan-devices'
        $end = (Get-Date).AddSeconds($RepairWait)
        while ((Get-Date) -lt $end) {
            Start-Sleep -Seconds 1
            if ([BluetoothWatch]::DisplayOff) { return @{ Ok = $false; Why = 'экран погас, продолжу после пробуждения'; Stop = $true } }
            if (Test-BluetoothUp) {
                Start-Sleep -Seconds 3   # after a crash it may start and fail again at once
                if (Test-BluetoothUp) { return @{ Ok = $true; How = $how } }
            } elseif (-not $ports.Count) {
                $ports = @(Get-HungPorts)
                if ($ports.Count) {
                    $how = 'перезапущен зависший USB-порт'
                    foreach ($d in $ports) { $codes += Invoke-PnpUtil '/restart-device', "$($d.DeviceID)" }
                    $null = Invoke-PnpUtil '/scan-devices'
                }
            }
        }
        if (@($codes | Where-Object { $_ -in 3010, 50 }).Count) { return @{ Ok = $false; Why = 'Windows перезапустит его только при перезагрузке'; Stop = $true; Reboot = $true } }
        @{ Ok = $false; Why = "адаптер не появился за $RepairWait с" }
    } finally { $lock.ReleaseMutex(); $lock.Dispose() }
}

# The switch on after the adapter is back. $null when done, else what went wrong
function Enable-Bluetooth {
    for ($i = 1; ; $i++) {
        $err = Set-BluetoothState 'On'
        if (-not $err) { Set-StateFile $false; return }
        if ($i -ge 3) { return $err }
        Start-Sleep -Seconds 2
    }
}

# The adapter has been gone for a minute, since $Since: brought back if the settings say so. Failed - left
# alone until it is back or the next wake ($script:GoneTold). $true if Bluetooth works again
function Invoke-LostBluetooth([DateTime]$Since) {
    $script:GoneSince = $Since; $script:GoneTold = $true
    if (-not $AutoRestore) { Write-Log "$BtLostText - поднимите его из меню утилиты"; return $false }
    Write-Log "$BtLostText, поднимаю"
    $tries = [Math]::Max(1, $RestoreTries)
    for ($i = 1; $i -le $tries; $i++) {
        $start = Get-Date
        $r = Repair-Bluetooth
        if ($r.Ok) {
            $how = if ($r.How) { "$($r.How), " } else { '' }
            Write-Log "Автопопытка $i из $tries -> Bluetooth снова работает ($how$([int]((Get-Date) - $start).TotalSeconds) с)"
            $script:GoneSince = $null; $script:GoneTold = $false
            if ([IO.File]::Exists($StateFile)) {   # turned off for the sleep before it was lost
                $err = Enable-Bluetooth
                if ($err) { Write-Log "Не удалось включить Bluetooth: $err"; return $false }
            }
            return $true
        }
        Write-Log "Автопопытка $i из $tries -> не удалось: $($r.Why)"
        if ($r.Stop) { if ($r.Reboot) { break }; return $false }
    }
    Write-Log $BtFailText
    $false
}

# -Restore: by hand. Bluetooth that is only turned off is turned on. The exit code
function Invoke-ManualRestore {
    $start = Get-Date
    $r = Repair-Bluetooth
    if (-not $r.Ok) { Write-Log "Поднятие вручную -> не удалось: $($r.Why)"; return 1 }
    $state = try { Get-BluetoothState } catch { '' }
    if ($state -eq 'Off') {
        $err = Enable-Bluetooth
        if ($err) { Write-Log "Поднятие вручную -> не удалось: $err"; return 1 }
    }
    if ($r.How) { Write-Log "Поднятие вручную -> Bluetooth снова работает ($($r.How), $([int]((Get-Date) - $start).TotalSeconds) с)" }
    elseif ($state -eq 'Off') { Write-Log 'Поднятие вручную -> Bluetooth был выключен, теперь включён' }
    else { Write-Log 'Поднятие вручную -> Bluetooth и так работает' }
    0
}

# Bluetooth off for the sleep. With the sleep key Windows may stop this process before it is done, and it
# goes on only at the wake (26.12.2026: asleep at 19:42:15, turned off at 21:03:06, on again at 21:03:09).
# Too late, more than $LateSeconds after the screen went off: Bluetooth is left alone. $Waited: how long
# the wait for the notice took; much longer than $WaitSeconds - the notice itself came after the sleep
$WaitSeconds = 15
$LateSeconds = 10
function Disable-Bluetooth([double]$Waited) {
    try { $state = Get-BluetoothState } catch { Write-Log "Экран погас: не удалось узнать состояние Bluetooth: $(Get-ErrorText $_)"; return }
    if ($state -ne 'On') { return }   # off by the user, or no adapter: nothing to do, nothing to restore
    if ($Waited -gt $WaitSeconds + $LateSeconds -or [BluetoothWatch]::OffSeconds -gt $LateSeconds) { Write-Log 'Экран погас -> не успел выключить Bluetooth до сна'; return }
    # the state file first: if Windows ends the process right after the switch, it is still turned on again
    Set-StateFile $true
    $err = Set-BluetoothState 'Off'
    if ($err) { Set-StateFile $false; Write-Log "Экран погас -> не удалось выключить Bluetooth: $err"; return }
    $how = if ([BluetoothWatch]::OffSeconds -gt $LateSeconds) { 'с опозданием: ноутбук уснул раньше' } else { 'на время сна' }
    Write-Log "Экран погас$(if ([BluetoothWatch]::OnBattery) { ' (батарея)' } else { ' (зарядка)' }) -> Bluetooth выключен $how"
}

if ($Restore) { exit (Invoke-ManualRestore) }

$SettingsRead = Read-ModuleSettings 'BluetoothHelper' $DefaultSettings
$OnlyOnBattery = $SettingsRead.Values.OnlyOnBattery
$AutoRestore = $SettingsRead.Values.AutoRestore
$RestoreTries = $SettingsRead.Values.RestoreTries

[BluetoothWatch]::Start()
Write-RunningFile 'BluetoothHelper'
Write-Log "Запущен (версия $Version)"
if ($SettingsRead.Note) { Write-Log $SettingsRead.Note }
# turned off by the last run and never turned on again (restart, crash, update): on again now,
# unless the screen is off right now (then it stays off until the screen comes back)
if (-not [BluetoothWatch]::DisplayOff) { [void](Restore-Bluetooth 'Остался выключенным с прошлого раза') }

$wasOff = [BluetoothWatch]::DisplayOff
while ($true) {
    $start = Get-Date
    $changed = [BluetoothWatch]::WaitForChange($WaitSeconds * 1000)
    $waited = ((Get-Date) - $start).TotalSeconds   # by the clock: longer than asked - this process was stopped
    $off = [BluetoothWatch]::DisplayOff
    if (-not $changed) { if (-not $off) { Watch-Adapter }; continue }   # 15 s, nothing changed: look at the adapter
    if ($off -eq $wasOff) { continue }   # only the power source changed (or dimmed <-> on)
    $wasOff = $off
    if ($off) {
        if ($OnlyOnBattery -and -not [BluetoothWatch]::OnBattery) { continue }
        if ([IO.File]::Exists($StateFile)) { continue }   # already off because of us
        Disable-Bluetooth $waited
    } else {
        $script:GoneSince = $null; $script:GoneTold = $false   # the time asleep does not count as gone
        [void](Restore-Bluetooth 'Экран включился')
    }
}
