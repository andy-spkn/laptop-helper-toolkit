# Copilot-AutoDelete.ps1 - version 2026-12-28.13
# Module "Copilot Auto Delete" of Laptop Helper Toolkit (until 28.12.2026 "Copilot Blocker"): Windows 11 Home installs the Copilot app again by
# itself after it was removed (05.12.2026). Home has no AppLocker and the policy "Remove Microsoft
# Copilot app" removes it only once, so this script removes it every time it finds it. One check per
# run, then it exits (no process in the background): the task "Copilot Auto Delete" runs it at logon and
# then every IntervalHours hours (4) while the computer is on - counted again from the next logon.
#   - Microsoft.Copilot (and, if OfficeHub is on, "Microsoft 365 Copilot" = Microsoft.MicrosoftOfficeHub)
#     is removed for all users;
#   - if Provisioned is on, its provisioned package too (Windows installs it again from that copy for
#     every user after big updates);
#   - every removal or error is a line [Copilot Auto Delete] in the one log of the utility (the utility
#     shows a notification for it); every check ends with one line of its result, also when there was
#     nothing to remove (at most a few lines a day).
# The task (highest privileges, hidden) is installed from the menu of the utility, which also changes
# its period when IntervalHours is saved. By hand (admin terminal):
# powershell -NoProfile -ExecutionPolicy Bypass -File Copilot-AutoDelete.ps1. Settings: section CopilotAutoDelete
# of settings.psd1 in the main folder. Windows PowerShell 5.1.

$ErrorActionPreference = 'Stop'
$Version = '2026-12-28.13'

$LogTag = 'Copilot Auto Delete'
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

# Defaults; section CopilotAutoDelete of settings.psd1 in the main folder overrides them
$DefaultSettings = @{
    IntervalHours   = 4       # the period of the task (the utility sets it; not used by this script)
    OfficeHub       = $false  # also remove "Microsoft 365 Copilot" (Microsoft.MicrosoftOfficeHub)
    Provisioned     = $true   # also remove the provisioned copy Windows installs it from again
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
$mutex = New-Object Threading.Mutex $false, 'Local\Copilot-AutoDelete'
try { $single = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $single = $true }
if (-not $single) { exit 0 }

$read = Read-ModuleSettings 'CopilotAutoDelete' $DefaultSettings
if ($read.Note) { Write-Log $read.Note }
$removed = Invoke-Check $read.Values
Write-Log (Format-Result $removed $script:Errors $read.Values)
