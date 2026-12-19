# Copilot-Blocker.ps1 - version 2026-12-19.2
# Module "Copilot Blocker" of Laptop Helper Toolkit: Windows 11 Home installs the Copilot app again by
# itself after it was removed (05.12.2026). Home has no AppLocker and the policy "Remove Microsoft
# Copilot app" removes it only once, so this script removes it every time it finds it. One check per
# run, then it exits (no process in the background): the task "Copilot Blocker" runs it at logon and
# then every IntervalHours hours (4) while the computer is on - counted again from the next logon.
#   - Microsoft.Copilot (and, if OfficeHub is on, "Microsoft 365 Copilot" = Microsoft.MicrosoftOfficeHub)
#     is removed for all users;
#   - if Provisioned is on, its provisioned package too (Windows installs it again from that copy for
#     every user after big updates);
#   - every removal or error is a line [Copilot Blocker] in the one log of the utility (the utility
#     shows a notification for it); every check ends with one line of its result, also when there was
#     nothing to remove (at most a few lines a day).
# The task (highest privileges, hidden) is installed from the menu of the utility, which also changes
# its period when IntervalHours is saved. By hand (admin terminal):
# powershell -NoProfile -ExecutionPolicy Bypass -File Copilot-Blocker.ps1. Settings: section CopilotBlocker
# of settings.psd1 in the main folder. Windows PowerShell 5.1.

$ErrorActionPreference = 'Stop'
$Version = '2026-12-19.2'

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
    $line = '{0:yyyy-MM-dd HH:mm:ss}  [Copilot Blocker] {1}' -f (Get-Date), $Text
    Write-Host $line
    [void](Add-UtilityLogLine $line)   # a failed log write must not stop the script
}

# Defaults; section CopilotBlocker of settings.psd1 in the main folder overrides them
$DefaultSettings = @{
    IntervalHours   = 4       # the period of the task (the utility sets it; not used by this script)
    OfficeHub       = $false  # also remove "Microsoft 365 Copilot" (Microsoft.MicrosoftOfficeHub)
    Provisioned     = $true   # also remove the provisioned copy Windows installs it from again
}

# Settings: section CopilotBlocker of settings.psd1 in the main folder of the utility, one file for all its
# settings (2026-12-17; the utility changes it from its menu). A value that is
# missing there or is of another kind than its default keeps the default; a file that can not be
# read leaves all defaults. Returns @{ Values; Note } (Note: what went wrong, for the log)
function Read-ModuleSettings([hashtable]$Defaults) {
    $values = @{} + $Defaults
    $file = if ($PSScriptRoot) { Join-Path (Split-Path $PSScriptRoot) 'settings.psd1' } else { $null }
    if (-not $file -or -not [IO.File]::Exists($file)) { return @{ Values = $values; Note = 'settings.psd1 не найден, взяты значения по умолчанию' } }
    try { $data = Import-PowerShellDataFile -Path $file }
    catch { return @{ Values = $values; Note = "settings.psd1 не читается, взяты значения по умолчанию: $_" } }
    $data = $data['CopilotBlocker']
    if ($data -isnot [hashtable]) { return @{ Values = $values; Note = 'settings.psd1: нет раздела CopilotBlocker, взяты значения по умолчанию' } }
    $skipped = @()
    foreach ($k in @($Defaults.Keys)) {
        if (-not $data.ContainsKey($k)) { $skipped += $k; continue }
        $v = $data[$k]; $d = $Defaults[$k]
        $same = ($d -is [bool] -and $v -is [bool]) -or ($d -is [int] -and $v -is [int]) -or
            ($d -is [string] -and $v -is [string]) -or ($d -is [hashtable] -and $v -is [hashtable])
        if ($same) { $values[$k] = $v } else { $skipped += $k }
    }
    $note = if ($skipped.Count) { "settings.psd1, раздел CopilotBlocker: для $($skipped -join ', ') взято значение по умолчанию (нет в файле или не того вида)" } else { $null }
    @{ Values = $values; Note = $note }
}

# Package names to remove
function Get-TargetNames($S) {
    $names = @('Microsoft.Copilot')
    if ($S.OfficeHub) { $names += 'Microsoft.MicrosoftOfficeHub' }
    $names
}

$script:Errors = 0   # removals that failed in this run

# The result line of a check
function Format-Result([int]$Removed, [int]$Errors, $S) {
    # 2026-12-13: "Copilot и Microsoft 365 Copilot не установлен" - two of them: "не установлены"
    $what = if ($S.OfficeHub) { 'Copilot и Microsoft 365 Copilot не установлены' } else { 'Copilot не установлен' }
    if ($Errors) { return "Проверка: удалено $Removed, не удалось удалить $Errors (причины выше)" }
    if ($Removed) { return "Проверка: удалено $Removed" }
    "Проверка: $what, удалять нечего"
}

# One check: removes what is installed (for all users) and the provisioned copies. Returns the count removed
function Invoke-Check($S) {
    $removed = 0
    foreach ($name in Get-TargetNames $S) {
        foreach ($p in @(Get-AppxPackage -AllUsers -Name $name -ErrorAction SilentlyContinue)) {
            if (-not $p) { continue }
            try {
                Remove-AppxPackage -Package $p.PackageFullName -AllUsers -ErrorAction Stop
                Write-Log "Удалён $($p.Name) $($p.Version): Windows снова его установила"
                $removed++
            } catch {
                $script:Errors++
                Write-Log "ОШИБКА: не удалось удалить $($p.Name) $($p.Version): $($_.Exception.Message)"
            }
        }
    }
    if ($S.Provisioned) {
        $names = @(Get-TargetNames $S)
        foreach ($p in @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -in $names })) {
            try {
                [void](Remove-AppxProvisionedPackage -Online -PackageName $p.PackageName -ErrorAction Stop)
                Write-Log "Удалена заготовка $($p.DisplayName) $($p.Version) (из неё Windows ставит его заново)"
                $removed++
            } catch {
                $script:Errors++
                Write-Log "ОШИБКА: не удалось удалить заготовку $($p.DisplayName): $($_.Exception.Message)"
            }
        }
    }
    $removed
}

if ($MyInvocation.InvocationName -eq '.') { return }   # dot-sourced (the tests): the functions only

trap { Write-Log "ОШИБКА: $_"; exit 1 }

# Only one copy: a manual run next to the task would remove the same packages twice
$mutex = New-Object Threading.Mutex $false, 'Local\Copilot-Blocker'
try { $single = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $single = $true }
if (-not $single) { exit 0 }

$read = Read-ModuleSettings $DefaultSettings
if ($read.Note) { Write-Log $read.Note }
$removed = Invoke-Check $read.Values
Write-Log (Format-Result $removed $script:Errors $read.Values)
