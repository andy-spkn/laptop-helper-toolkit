# Clean-Junk.ps1 - version 2026-12-22.1
# Removes Windows junk from drive C: (ASUS TUF A17), what is safe to remove without asking each time:
#   - temporary files of the user (%TEMP%) and of Windows (C:\Windows\Temp);
#   - unpacked driver installers: C:\AMD, C:\NVIDIA, C:\ProgramData\NVIDIA Corporation\Downloader;
#   - the Delivery Optimization cache (pieces of Windows updates kept to share them);
#   - downloaded iPhone/iPad firmware (.ipsw) of iTunes - NOT the iPhone backup;
#   - off by default: shader caches of the video cards (games may stutter on the first runs after it)
#     and the Recycle Bin.
# Never touched: Downloads, driver packages (DriverStore: rolling a driver back needs them), the iPhone
# backup (MobileSync\Backup), hiberfil.sys, pagefile.sys, WinSxS (only through -Components: DISM).
# Files younger than MinAgeHours are left (a program may be using them right now), files that are open
# are skipped; links (junctions, symlinks) are never followed or removed.
#
#   (no keys)    removes, shows what was freed and writes the log
#   -Preview     only counts what would be freed, removes nothing
#   -Components  DISM /StartComponentCleanup: old Windows components after updates (10-20 min).
#                Without /ResetBase: installed updates can still be uninstalled
# Started from the menu of Laptop Helper Toolkit ("Очистка мусора"), which runs it with admin rights; the settings
# below are changed there too. Without admin rights C:\Windows\Temp, the driver installers and the
# Delivery Optimization cache are skipped.
# Log: the one log of the utility, Logs\Laptop-Helper-Toolkit.log in its main folder, lines [Очистка].
# Settings: section Cleanup of settings.psd1 in the main folder (the defaults are below).
# Windows PowerShell 5.1.
#
# 2026-12-05.3: -Components fell with "Cannot convert ... to type System.Int32" after DISM had freed
#   more than 2 GB: [Math]::Max(0, ...) took the Int32 overload. Now Get-SpaceGain (Int64)

param([switch]$Preview, [switch]$Components)

$ErrorActionPreference = 'Stop'
$Version = '2026-12-22.1'

# Defaults; section Cleanup of settings.psd1 in the main folder overrides them
$DefaultSettings = @{
    MinAgeHours       = 1        # files younger than this are left alone (0: all that are not open)
    UserTemp          = $true    # %TEMP%
    WindowsTemp       = $true    # C:\Windows\Temp
    DriverInstallers  = $true    # C:\AMD, C:\NVIDIA, NVIDIA Downloader
    DeliveryCache     = $true    # Delivery Optimization cache
    IPhoneFirmware    = $true    # .ipsw downloaded by iTunes (not the backup)
    ShaderCache       = $false   # DirectX/OpenGL shader caches of NVIDIA, AMD and Windows
    RecycleBin        = $false   # empties the Recycle Bin
}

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

# A line of the cleanup in the one log; if it can not be written there, %LOCALAPPDATA%\Laptop-Helper-Toolkit.log
function Write-JunkLog([string]$Text) {
    $line = '{0:yyyy-MM-dd HH:mm:ss}  [Очистка] {1}' -f (Get-Date), $Text
    if (Add-UtilityLogLine $line) { return }
    $script:LogFile = Join-Path $env:LOCALAPPDATA 'Laptop-Helper-Toolkit.log'
    [void](Add-UtilityLogLine $line)
}

# Settings: section Cleanup of settings.psd1 in the main folder of the utility, one file for all its
# settings (2026-12-17; the utility changes it from its menu). A value that is
# missing there or is of another kind than its default keeps the default; a file that can not be
# read leaves all defaults. Returns @{ Values; Note } (Note: what went wrong, for the log)
function Read-ModuleSettings([hashtable]$Defaults) {
    $values = @{} + $Defaults
    $file = if ($PSScriptRoot) { Join-Path (Split-Path $PSScriptRoot) 'settings.psd1' } else { $null }
    if (-not $file -or -not [IO.File]::Exists($file)) { return @{ Values = $values; Note = 'settings.psd1 не найден, взяты значения по умолчанию' } }
    try { $data = Import-PowerShellDataFile -Path $file }
    catch { return @{ Values = $values; Note = "settings.psd1 не читается, взяты значения по умолчанию: $_" } }
    $data = $data['Cleanup']
    if ($data -isnot [hashtable]) { return @{ Values = $values; Note = 'settings.psd1: нет раздела Cleanup, взяты значения по умолчанию' } }
    $skipped = @()
    foreach ($k in @($Defaults.Keys)) {
        if (-not $data.ContainsKey($k)) { $skipped += $k; continue }
        $v = $data[$k]; $d = $Defaults[$k]
        $same = ($d -is [bool] -and $v -is [bool]) -or ($d -is [int] -and $v -is [int]) -or
            ($d -is [string] -and $v -is [string]) -or ($d -is [hashtable] -and $v -is [hashtable])
        if ($same) { $values[$k] = $v } else { $skipped += $k }
    }
    $note = if ($skipped.Count) { "settings.psd1, раздел Cleanup: для $($skipped -join ', ') взято значение по умолчанию (нет в файле или не того вида)" } else { $null }
    @{ Values = $values; Note = $note }
}

$SettingsRead = Read-ModuleSettings $DefaultSettings
$Settings = $SettingsRead.Values

function Test-Elevated {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# 1536 -> '2 КБ', 1026048 -> '0,98 МБ'; 1 KB = 1024 bytes as in Explorer. From 1000 of a unit on, the
# next unit (2026-12-13: "1002 КБ" read badly)
function Format-Size([double]$Bytes) {
    $ru = [Globalization.CultureInfo]::GetCultureInfo('ru-RU')
    if ($Bytes -ge 1000MB) { return ($Bytes / 1GB).ToString('0.##', $ru) + ' ГБ' }
    if ($Bytes -ge 1000KB) { $mb = $Bytes / 1MB; return $mb.ToString($(if ($mb -lt 10) { '0.##' } else { '0.#' }), $ru) + ' МБ' }
    if ($Bytes -ge 1000) { return ([Math]::Max(1, [Math]::Round($Bytes / 1KB))).ToString('0', $ru) + ' КБ' }
    "$([int64]$Bytes) Б"
}

# "1 файл", "3 файла", "32 файла", "11 файлов"
function Format-Files([int]$N) {
    $tail = $N % 100; $last = $N % 10
    $word = if ($tail -ge 11 -and $tail -le 14) { 'файлов' } elseif ($last -eq 1) { 'файл' } elseif ($last -ge 2 -and $last -le 4) { 'файла' } else { 'файлов' }
    "$N $word"
}

# Free space gained between two readings of the drive; never below 0 (other programs may write to C:
# meanwhile). Int64 on purpose: [Math]::Max(0, ...) with a plain 0 takes the Int32 overload and fails
# on more than 2 GB
function Get-SpaceGain([int64]$Before, [int64]$After) { [Math]::Max([int64]0, $After - $Before) }

function Test-Link([IO.FileSystemInfo]$Item) { [bool]($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) }

# What to clean: @{ Key; Name; Paths; Admin; Kind = files | delivery | recycle }
function Get-Targets {
    $local = $env:LOCALAPPDATA
    $j = { param($a, $b) Join-Path $a $b }   # Join-Path in 5.1 takes two parts
    $itunes = & $j $env:APPDATA 'Apple Computer\iTunes'
    $firmware = @((& $j $itunes 'iPhone Software Updates'), (& $j $itunes 'iPad Software Updates'))
    foreach ($pkg in @(Get-ChildItem -LiteralPath (& $j $local 'Packages') -Filter 'AppleInc.*' -Directory -ErrorAction SilentlyContinue)) {
        $firmware += & $j $pkg.FullName 'LocalCache\Roaming\Apple Computer\iTunes\iPhone Software Updates'
    }
    @(
        @{ Key = 'UserTemp'; Name = 'Временные файлы (%TEMP%)'; Paths = @($env:TEMP); Admin = $false; Kind = 'files' }
        @{ Key = 'WindowsTemp'; Name = 'Временные файлы Windows'; Paths = @(& $j $env:windir 'Temp'); Admin = $true; Kind = 'files' }
        @{ Key = 'DriverInstallers'; Name = 'Установщики драйверов AMD и NVIDIA'; Admin = $true; Kind = 'files'
           Paths = @((& $j $env:SystemDrive 'AMD'), (& $j $env:SystemDrive 'NVIDIA'), (& $j $env:ProgramData 'NVIDIA Corporation\Downloader')) }
        @{ Key = 'DeliveryCache'; Name = 'Кэш оптимизации доставки обновлений'; Admin = $true; Kind = 'delivery'
           Paths = @(& $j $env:windir 'ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache') }
        @{ Key = 'IPhoneFirmware'; Name = 'Прошивки iPhone/iPad (.ipsw)'; Paths = $firmware; Admin = $false; Kind = 'files' }
        @{ Key = 'ShaderCache'; Name = 'Кэши шейдеров видеокарт'; Admin = $false; Kind = 'files'
           Paths = @('NVIDIA\DXCache', 'NVIDIA\GLCache', 'AMD\DxCache', 'AMD\DxcCache', 'AMD\GLCache', 'AMD\VkCache', 'D3DSCache' | ForEach-Object { & $j $local $_ }) }
        @{ Key = 'RecycleBin'; Name = 'Корзина'; Paths = @(); Admin = $false; Kind = 'recycle' }
    )
}

# The room a file really takes on the disk (2026-12-22: the Delivery Optimization cache counted as
# 4,44 ГБ by the length of its files, but only 0,16 ГБ of the disk came free). Sparse and compressed
# files take less than their length; a file with several hard links frees nothing until the last goes
try {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

public static class JunkDisk
{
    [StructLayout(LayoutKind.Sequential, Pack = 4)]   // FILETIMEs are not aligned to 8
    struct INFO
    {
        public uint Attributes; public long Created, Accessed, Written;
        public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern uint GetCompressedFileSizeW(string name, out uint high);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security, uint creation, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetFileInformationByHandle(SafeFileHandle file, out INFO info);

    // Bytes on the disk that deleting the file frees; -1 if Windows does not say
    public static long Size(string path)
    {
        string name = path.StartsWith(@"\\") ? path : @"\\?\" + path;   // longer than 260 characters too
        uint high;
        uint low = GetCompressedFileSizeW(name, out high);
        if (low == 0xFFFFFFFF && Marshal.GetLastWin32Error() != 0) return -1;
        long size = ((long)high << 32) | low;
        if (size == 0) return 0;
        // attributes only (0x80), everything shared: works for files open in programs too
        using (SafeFileHandle h = CreateFileW(name, 0x80, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero))
        {
            INFO info;
            if (!h.IsInvalid && GetFileInformationByHandle(h, out info) && info.Links > 1) return 0;
        }
        return size;
    }
}
'@
} catch { }   # then by the length, as before
function Get-DiskSize([IO.FileInfo]$File) {
    try { $n = [JunkDisk]::Size($File.FullName); if ($n -ge 0) { return [int64]$n } } catch { }
    [int64]$File.Length
}

# Files under a folder that are older than $Cutoff; links are not followed (a junction in %TEMP% could
# point at anything). Returns @{ Files; Dirs } (Dirs deepest first, for removing the empty ones)
function Get-JunkItems([string]$Root, [DateTime]$Cutoff) {
    $files = New-Object System.Collections.Generic.List[IO.FileInfo]
    $dirs = New-Object System.Collections.Generic.List[IO.DirectoryInfo]
    $rootInfo = [IO.DirectoryInfo]::new($Root)
    if (-not $rootInfo.Exists -or (Test-Link $rootInfo)) { return @{ Files = $files; Dirs = $dirs } }
    $stack = New-Object System.Collections.Generic.Stack[IO.DirectoryInfo]
    $stack.Push($rootInfo)
    while ($stack.Count) {
        $dir = $stack.Pop()
        try { $children = @($dir.EnumerateFileSystemInfos()) } catch { continue }   # no access
        foreach ($c in $children) {
            if (Test-Link $c) { continue }
            if ($c -is [IO.DirectoryInfo]) { $dirs.Add($c); $stack.Push($c) }
            elseif ($c.LastWriteTime -lt $Cutoff -and $c.CreationTime -lt $Cutoff) { $files.Add($c) }
        }
    }
    $dirs.Reverse()   # pushed parents first: reversed, children come before their parents
    @{ Files = $files; Dirs = $dirs }
}

# Removes old files under the folders (or only counts them): @{ Found; Freed; Count; Skipped;
# SkippedBytes } (Skipped: files that could not be removed, SkippedBytes: their size)
function Clear-Folders([string[]]$Paths, [DateTime]$Cutoff, [bool]$Count) {
    $r = @{ Found = [int64]0; Freed = [int64]0; Count = 0; Skipped = 0; SkippedBytes = [int64]0; Top = @{} }
    foreach ($root in @($Paths)) {
        if (-not $root) { continue }
        $items = Get-JunkItems $root $Cutoff
        $prefix = $root.TrimEnd('\') + '\'
        foreach ($f in $items.Files) {
            $size = Get-DiskSize $f
            $r.Found += $size
            # by the first folder (or file) under the root: what is big there (2026-12-17)
            $rel = $f.FullName
            if ($rel.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { $rel = $rel.Substring($prefix.Length) }
            $top = ($rel -split '\\')[0]
            $r.Top[$top] = [int64]$r.Top[$top] + $size
            if ($Count) { continue }
            try {
                if ($f.IsReadOnly) { $f.IsReadOnly = $false }
                $f.Delete()
                $r.Freed += $size; $r.Count++
            } catch { $r.Skipped++; $r.SkippedBytes += $size }   # open in a program, or no access
        }
        if ($Count) { continue }
        foreach ($d in $items.Dirs) {
            try {
                $d.Refresh()
                if ($d.Exists -and $d.CreationTime -lt $Cutoff -and -not @($d.EnumerateFileSystemInfos()).Count) { $d.Delete() }
            } catch { }
        }
    }
    $r
}

# The 3 biggest of a folder's first-level items, 100 MB and more: "2xyjzuw4 1,59 ГБ, abr3cpk3.vmi
# 174 МБ" ('' if none). For the log (2026-12-17): the preview counted 5,52 ГБ, the cleanup 9 s later
# found 0,77 ГБ - now it shows what was there
function Format-Top([hashtable]$Top) {
    $big = @($Top.GetEnumerator() | Where-Object { $_.Value -ge 100MB } | Sort-Object Value -Descending | Select-Object -First 3)
    @($big | ForEach-Object { "$($_.Key) $(Format-Size $_.Value)" }) -join ', '
}

# A target in a line of the log: "Временные файлы (%TEMP%) 2 ГБ (крупнее всего: …)" for the preview,
# "… найдено 2 ГБ, удалено 0,3 ГБ (…)" for the cleanup
function Format-TargetLog($R, [bool]$Count) {
    $notes = @()
    if ($R.Top) { $notes += "крупнее всего: $($R.Top)" }
    if ($R.Note) { $notes += $R.Note }
    $size = if ($Count) { Format-Size $R.Found } elseif ($R.Found -ne $R.Freed) { "найдено $(Format-Size $R.Found), удалено $(Format-Size $R.Freed)" } else { Format-Size $R.Freed }
    "$($R.Name) $size$(if ($notes.Count) { " ($($notes -join '; '))" })"
}

# @{ Disk; Length }: the room the files take on the disk and the sum of their lengths
function Get-FolderSize([string[]]$Paths) {
    $r = @{ Disk = [int64]0; Length = [int64]0 }
    foreach ($p in @($Paths)) {
        foreach ($f in (Get-JunkItems $p ([DateTime]::MaxValue)).Files) {
            try { $r.Length += [int64]$f.Length; $r.Disk += Get-DiskSize $f } catch { }   # gone meanwhile
        }
    }
    $r
}

# Size of the Recycle Bin of this user (Shell: the bins of all drives)
function Get-RecycleBinSize {
    try {
        $bin = (New-Object -ComObject Shell.Application).Namespace(10)
        $sum = [int64]0
        foreach ($i in @($bin.Items())) { $sum += [int64]$i.Size }
        return $sum
    } catch { return [int64]0 }
}

function Get-FreeSpace { try { [int64](Get-PSDrive ($env:SystemDrive.TrimEnd(':'))).Free } catch { [int64]0 } }

# One target: @{ Name; Found; Freed; Skipped; Note }
function Invoke-Target($T, [DateTime]$Cutoff, [bool]$Count, [bool]$Elevated) {
    $res = @{ Name = $T.Name; Found = [int64]0; Freed = [int64]0; Skipped = 0; Note = ''; Top = '' }
    if ($T.Admin -and -not $Elevated) { $res.Note = 'пропущено: нужны права администратора'; return $res }
    switch ($T.Kind) {
        'files' {
            $r = Clear-Folders $T.Paths $Cutoff $Count
            $res.Found = $r.Found; $res.Freed = $r.Freed; $res.Skipped = $r.Skipped
            $res.Top = Format-Top $r.Top
            # how much stayed: the preview counts these too (10.12: 2,54 ГБ counted, 2,04 ГБ freed)
            if ($r.Skipped) { $res.Note = "не удалось удалить $(Format-Files $r.Skipped), $(Format-Size $r.SkippedBytes): заняты или нет доступа" }
        }
        'delivery' {
            $size = Get-FolderSize $T.Paths
            $res.Found = $size.Disk
            if ($size.Length - $size.Disk -ge 100MB) { $res.Note = "размер файлов $(Format-Size $size.Length), но на диске они занимают меньше" }
            if (-not $Count -and $size.Length) {
                try {
                    # 2026-12-21: 1,93 ГБ found, 22,9 МБ freed - the rest were files pinned by Windows
                    # Update (pieces of updates not installed yet); -IncludePinnedFiles (newer Windows 11)
                    # takes them too. The service deletes in the background: the size is looked at for up to 20 s
                    $cmd = Get-Command Delete-DeliveryOptimizationCache -ErrorAction Stop
                    if ($cmd.Parameters.ContainsKey('IncludePinnedFiles')) { Delete-DeliveryOptimizationCache -IncludePinnedFiles -Force -ErrorAction Stop }
                    else { Delete-DeliveryOptimizationCache -Force -ErrorAction Stop }
                    $left = Get-FolderSize $T.Paths
                    for ($i = 0; $i -lt 10 -and $left.Length -gt 0; $i++) { Start-Sleep -Seconds 2; $left = Get-FolderSize $T.Paths }
                    $res.Freed = [Math]::Max([int64]0, $res.Found - $left.Disk)
                    if ($left.Disk -ge 50MB) { $res.Note = "осталось $(Format-Size $left.Disk): Windows держит их для обновлений, которые ещё скачиваются или ставятся" }
                } catch { $res.Note = "не удалось: $($_.Exception.Message)" }
            }
        }
        'recycle' {
            $res.Found = Get-RecycleBinSize
            if (-not $Count -and $res.Found) {
                try { Clear-RecycleBin -Force -ErrorAction Stop; $res.Freed = $res.Found } catch { $res.Note = "не удалось: $($_.Exception.Message)" }
            }
        }
    }
    $res
}

function Invoke-Cleanup([bool]$Count) {
    $elevated = Test-Elevated
    $cutoff = (Get-Date).AddHours(-[double]$Settings.MinAgeHours)
    $before = Get-FreeSpace
    $results = @()
    foreach ($t in Get-Targets) {
        if (-not $Settings[$t.Key]) { continue }
        Write-Host "  $($t.Name)..." -NoNewline
        $r = Invoke-Target $t $cutoff $Count $elevated
        $shown = if ($Count) { Format-Size $r.Found } else { Format-Size $r.Freed }
        Write-Host " $shown$(if ($r.Note) { " ($($r.Note))" })"
        if ($r.Top) { Write-Host "    крупнее всего: $($r.Top)" -ForegroundColor DarkGray }
        $results += $r
    }
    $total = [int64]0
    foreach ($r in $results) { $total += $(if ($Count) { $r.Found } else { $r.Freed }) }
    $after = Get-FreeSpace
    $short = ''
    if (-not $Count) {
        # the free space may grow a little later: up to 10 s for it; still much less than removed - said
        for ($i = 0; $i -lt 10 -and $total - ($after - $before) -ge 500MB; $i++) { Start-Sleep -Seconds 1; $after = Get-FreeSpace }
        if ($total - ($after - $before) -ge 500MB) { $short = ", места прибавилось только на $(Format-Size (Get-SpaceGain $before $after))" }
    }
    @{ Results = $results; Total = $total; Before = $before; After = $after; Short = $short; Elevated = $elevated }
}

# ---------- start (the tests load the file up to this line) ----------

try {
    $Host.UI.RawUI.WindowTitle = 'Очистка мусора'
    if ($Components) {
        Write-Host 'Очистка старых компонентов Windows (DISM). Обычно 10-20 минут, окно не закрывайте.' -ForegroundColor Cyan
        if (-not (Test-Elevated)) { throw 'нужны права администратора (запустите из меню утилиты или из «Терминала (Администратор)»)' }
        $before = Get-FreeSpace
        Write-JunkLog 'DISM: очистка старых компонентов Windows запущена'
        & "$env:windir\System32\Dism.exe" /Online /Cleanup-Image /StartComponentCleanup
        $code = $LASTEXITCODE
        $freed = Get-SpaceGain $before (Get-FreeSpace)
        Write-JunkLog "DISM: завершено, код $code, освобождено $(Format-Size $freed)"
        Write-Host ''
        if ($code -eq 0) { Write-Host "Готово. Освобождено: $(Format-Size $freed)" -ForegroundColor Green }
        else { Write-Host "DISM завершился с кодом $code (подробности: C:\Windows\Logs\DISM\dism.log)" -ForegroundColor Yellow }
    } else {
        $title = if ($Preview) { 'Сколько можно освободить (ничего не удаляется):' } else { 'Очистка мусора:' }
        Write-Host $title -ForegroundColor Cyan
        Write-Host "  файлы моложе $($Settings.MinAgeHours) ч и открытые в программах не трогаются" -ForegroundColor DarkGray
        if ($SettingsRead.Note) { Write-Host "  $($SettingsRead.Note)" -ForegroundColor Yellow; Write-JunkLog $SettingsRead.Note }
        $s = Invoke-Cleanup ([bool]$Preview)
        Write-Host ''
        if ($Preview) {
            Write-Host "Можно освободить: $(Format-Size $s.Total). Свободно на ${env:SystemDrive} $(Format-Size $s.After)" -ForegroundColor Green
            $parts = @($s.Results | ForEach-Object { Format-TargetLog $_ $true })
            Write-JunkLog "Подсчёт: можно освободить $(Format-Size $s.Total): $($parts -join '; ')"
        } else {
            Write-Host "Освобождено: $(Format-Size $s.Total). Свободно на ${env:SystemDrive} $(Format-Size $s.Before) -> $(Format-Size $s.After)$($s.Short)" -ForegroundColor Green
            $parts = @($s.Results | ForEach-Object { Format-TargetLog $_ $false })
            Write-JunkLog "Очищено $(Format-Size $s.Total), свободно на ${env:SystemDrive} $(Format-Size $s.Before) -> $(Format-Size $s.After)$($s.Short): $($parts -join '; ')"
        }
        if (-not $s.Elevated) { Write-Host 'Без прав администратора часть пунктов пропущена.' -ForegroundColor Yellow }
    }
} catch {
    Write-JunkLog "ОШИБКА: $_"
    Write-Host "Ошибка: $_" -ForegroundColor Red
}
Write-Host ''
Read-Host 'Нажмите Enter, чтобы закрыть окно' | Out-Null
