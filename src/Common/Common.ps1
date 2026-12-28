# Common.ps1 - version 2026-12-28.13
# What the modules of Laptop Helper Toolkit share: where the one log is, writing to it, reading
# settings.psd1. Each module loads this file at its start (". Common.ps1") and checks $CommonVersion:
# all files of the utility have one version. Before loading it a module that uses Write-Log sets
# $LogTag, its tag in the log. Nothing runs here by itself. Windows PowerShell 5.1.

$CommonVersion = '2026-12-28.13'

# The one log of the utility: Logs in its main folder (the folder above this file's); where that can
# not be made, %LOCALAPPDATA%
$LogDir = $env:LOCALAPPDATA
try { $LogDir = (New-Item -ItemType Directory -Force -Path (Join-Path (Split-Path $PSScriptRoot) 'Logs')).FullName } catch { }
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
    $line = '{0:yyyy-MM-dd HH:mm:ss}  [{1}] {2}' -f (Get-Date), $LogTag, $Text
    Write-Host $line
    [void](Add-UtilityLogLine $line)   # a failed log write must not stop the script
}

# Which version of a module runs, for the utility: after an update it restarts a module that runs from
# an older file (2026-12-22: by the log alone it could not tell once the log was cleared)
function Write-RunningFile([string]$Id) {
    try { [IO.File]::WriteAllText((Join-Path $LogDir "$Id.running"), "$PID $CommonVersion") } catch { }
}

# Section $Section of settings.psd1 in the main folder, one file for all settings (the utility changes
# it from its menu). A value that is missing there or is of another kind than its default keeps the
# default; a file that can not be read leaves all defaults. Returns @{ Values; Note } (Note: what went
# wrong, for the log)
function Read-ModuleSettings([string]$Section, [hashtable]$Defaults) {
    $values = @{} + $Defaults
    $file = Join-Path (Split-Path $PSScriptRoot) 'settings.psd1'
    if (-not [IO.File]::Exists($file)) { return @{ Values = $values; Note = 'settings.psd1 не найден, взяты значения по умолчанию' } }
    try { $data = Import-PowerShellDataFile -Path $file }
    catch { return @{ Values = $values; Note = "settings.psd1 не читается, взяты значения по умолчанию: $_" } }
    $data = $data[$Section]
    if ($data -isnot [hashtable]) { return @{ Values = $values; Note = "settings.psd1: нет раздела $Section, взяты значения по умолчанию" } }
    $skipped = @()
    foreach ($k in @($Defaults.Keys)) {
        if (-not $data.ContainsKey($k)) { $skipped += $k; continue }
        $v = $data[$k]; $d = $Defaults[$k]
        $same = ($d -is [bool] -and $v -is [bool]) -or ($d -is [int] -and $v -is [int]) -or
            ($d -is [string] -and $v -is [string]) -or ($d -is [hashtable] -and $v -is [hashtable])
        if ($same) { $values[$k] = $v } else { $skipped += $k }
    }
    $note = if ($skipped.Count) { "settings.psd1, раздел ${Section}: для $($skipped -join ', ') взято значение по умолчанию (нет в файле или не того вида)" } else { $null }
    @{ Values = $values; Note = $note }
}
