<# 
    PwshBkp.ps1
    Version: 1.1.0 (2025-12-23)
        - Refactored code to be more maintainable
    GitHub: https://github.com/voidbrain/PwshBkp
    Author: Guido Kleine
    eMail: guidokl@pm.me
#>

<#     
    Backup & restore config folders with a menu.

    MENU:
        1) Backup item
        2) Backup all
        3) Restore item
        4) Restore all
        5) Show backup items and paths
        6) Show restore items and paths
        7) Script Documentation
        8) Quit

    ZIP POLICY (simple & robust)
    - Backup always produces a *folder* at Desktop\PwshBkp_YYMMDD.
    - Then it also creates Desktop\PwshBkp_YYMMDD.zip for archival.
    - The ZIP includes this script file (if available).
    - Restore ONLY works from a real folder. If you have a ZIP, unzip it first.

    USER-DIR RESTORE SET (used by Restore All / Restore Item):
        PowerShell        -> C:\Users\<user>\Documents\PowerShell
        WindowsTerminal   -> C:\Users\<user>\AppData\Local\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState
        PowerToys         -> C:\Users\<user>\AppData\Local\Microsoft\PowerToys
        Everything        -> C:\Users\<user>\AppData\Roaming\Everything
        Calibre           -> C:\Users\<user>\AppData\Roaming\calibre
        Links             -> C:\Users\<user>\Links
        SSH               -> C:\Users\<user>\.ssh
#>

# -------- Settings --------
$UserDesktop = [Environment]::GetFolderPath('Desktop')
$TodayStamp = (Get-Date).ToString('yyMMdd')
$DefaultBackupRoot = Join-Path $UserDesktop "PwshBkp_$TodayStamp"
$DefaultZipPath = "$DefaultBackupRoot.zip"
$UserHome = $env:USERPROFILE

# Toggle if you ever want to skip zip creation
$CreateZip = $true

# Included paths (Key = logical name -> Value = path)
$IncludePaths = [ordered]@{
    "PowerShell"      = Join-Path $env:USERPROFILE  "Documents\PowerShell"
    "Links"           = Join-Path $env:USERPROFILE  "Links"
    "WindowsTerminal" = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState"
    "PowerToys"       = Join-Path $env:LOCALAPPDATA "Microsoft\PowerToys"
    "OneCommander"    = Join-Path $env:LOCALAPPDATA "OneCommander"
    "Everything"      = Join-Path $env:APPDATA      "Everything"
    "Calibre"         = Join-Path $env:APPDATA      "calibre"
    "CopyQ"           = Join-Path $env:APPDATA      "copyq"
    "FlowLauncher"    = Join-Path $env:APPDATA      "FlowLauncher\Settings"
    "FreeFileSync"    = Join-Path $env:APPDATA      "FreeFileSync"
    "ScreenToGif"     = Join-Path $env:APPDATA      "ScreenToGif"
    "Windhawk"        = Join-Path $env:ProgramFiles "Windhawk"
    "Scripts"         = "E:\Home\Files\Scripts"
}

# -------- Documentation text (shown in menu) --------
$ScriptDocumentation = @"
SCRIPT DOCUMENTATION
====================
What this does
--------------
- Backs up your config folders into Desktop\PwshBkp_YYMMDD (each item to its own subfolder).
- Also creates Desktop\PwshBkp_YYMMDD.zip that INCLUDES THIS SCRIPT for convenience.
- Restores from a chosen backup *folder* (not directly from .zip).

Backup
------
- "Backup item": choose one logical item to copy into today's backup folder.
- "Backup all": copies all IncludePaths into today's backup folder.
- After copying, a .zip is created next to the folder; the script file is copied into the folder before zipping.

Restore
-------
- Auto-detects backup root in this order:
    1) If the script lives inside a PwshBkp_* folder anywhere, use that.
    2) Newest PwshBkp_* on your Desktop.
    3) Otherwise, you're prompted to enter a path.
- "Restore item": choose one user-dir item to restore.
- "Restore all": restores all user-dir items.
- You must unzip if you only have a .zip; restore reads real folders.

Safe to edit
------------
- Edit `$IncludePaths` to add/remove items.
- Restore never deletes; it copies over with robocopy, preserving timestamps/attrs.

"@

# -------- Helpers --------
function Write-Title($text) {
    Write-Host ""
    Write-Host "========= $text =========" -ForegroundColor Cyan
}

function Confirm($message) {
    $ans = Read-Host "$message [y/N]"
    return ($ans -match '^(y|yes)$')
}

function New-DirectoryIfMissing($path) {
    if (-not (Test-Path -LiteralPath $path)) {
        New-Item -ItemType Directory -Path $path -Force | Out-Null
    }
}

function Get-UserItems {
    $IncludePaths.Keys | Where-Object {
        $path = $IncludePaths[$_]
        try {
            $full = [IO.Path]::GetFullPath($path)
            $full.StartsWith([IO.Path]::GetFullPath($UserHome), [StringComparison]::OrdinalIgnoreCase)
        }
        catch { $false }
    }
}

function Get-LatestBackupRootOnDesktop {
    Get-ChildItem -LiteralPath $UserDesktop -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -like 'PwshBkp_*' } |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 1 -ExpandProperty FullName -ErrorAction SilentlyContinue
}

function Get-ScriptDirectory {
    if ($PSCommandPath) { return (Split-Path -Parent $PSCommandPath) }
    elseif ($PSScriptRoot) { return $PSScriptRoot }
    else { return (Get-Location).Path }
}

function Select-BackupRoot {
    # 1. Check if running from inside a backup folder
    $scriptDir = Get-ScriptDirectory
    $cur = $scriptDir
    while ($cur -and (Test-Path -LiteralPath $cur)) {
        if ((Split-Path $cur -Leaf) -like 'PwshBkp_*') {
            Write-Host "Detected backup folder from script location: $cur"
            if (Confirm "Use this backup folder?") { return $cur }
            break # Found but rejected, fall through
        }
        $parent = Split-Path $cur -Parent
        if ([string]::IsNullOrWhiteSpace($parent) -or ($parent -eq $cur)) { break }
        $cur = $parent
    }

    # 2. Check Desktop for latest backup
    $latestDesktop = Get-LatestBackupRootOnDesktop
    if ($latestDesktop) {
        Write-Host "Detected latest Desktop backup folder: $latestDesktop"
        if (Confirm "Use this backup folder?") { return $latestDesktop }
    }
    else {
        Write-Warning "No PwshBkp_* folder found on Desktop."
    }

    # 3. Manual entry
    do {
        $custom = Read-Host "Enter path to a backup folder (e.g. $DefaultBackupRoot)"
        if ([string]::IsNullOrWhiteSpace($custom)) { continue }
        if (Test-Path -LiteralPath $custom) { return $custom }
        Write-Warning "Path not found. Try again."
    } while ($true)
}

function Copy-WithRobocopy($Source, $Dest) {
    if (-not (Test-Path -LiteralPath $Source)) {
        Write-Warning "Missing source: $Source"
        return
    }
    New-DirectoryIfMissing $Dest

    $robocopyParams = @(
        "`"$Source`"", "`"$Dest`"",
        "/E", "/COPY:DAT", "/DCOPY:DAT",
        "/R:1", "/W:1",
        "/NFL", "/NDL", "/NP", "/XJ"
    )

    $p = Start-Process -FilePath "robocopy.exe" -ArgumentList $robocopyParams -Wait -PassThru -WindowStyle Hidden
    if ($p.ExitCode -ge 8) {
        Write-Error "Robocopy failed for `"$Source`" -> `"$Dest`" with code $($p.ExitCode)"
    }
    else {
        Write-Host "Copied: $Source -> $Dest"
    }
}

function Select-Key([string[]]$Keys) {
    if (-not $Keys -or $Keys.Count -eq 0) {
        Write-Warning "No items available."
        return $null
    }
    Write-Host ""
    for ($i = 0; $i -lt $Keys.Count; $i++) {
        $k = $Keys[$i]
        $p = $IncludePaths[$k]
        Write-Host ("{0,2}) {1,-16}  {2}" -f ($i + 1), $k, $p)
    }
    $sel = Read-Host "Choose item number"
    if ($sel -match '^\d+$' -and [int]$sel -ge 1 -and [int]$sel -le $Keys.Count) {
        return $Keys[[int]$sel - 1]
    }
    Write-Warning "Invalid selection."
    return $null
}

# -------- ZIP Logic --------
function Create-BackupZip([string]$BackupRoot) {
    if (-not $CreateZip) { return }

    # Copy script to backup folder
    try {
        if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
            $destFile = Join-Path $BackupRoot (Split-Path $PSCommandPath -Leaf)
            Copy-Item -LiteralPath $PSCommandPath -Destination $destFile -Force
            Write-Host "Included script in backup: $destFile"
        }
    }
    catch {
        Write-Warning "Failed to include script: $($_.Exception.Message)"
    }

    # Zip folder
    try {
        if (Test-Path -LiteralPath $DefaultZipPath) {
            Remove-Item -LiteralPath $DefaultZipPath -Force -ErrorAction SilentlyContinue
        }
        Compress-Archive -Path (Join-Path $BackupRoot '*') -DestinationPath $DefaultZipPath -Force
        Write-Host "Created archive: $DefaultZipPath"
    }
    catch {
        Write-Warning "Failed to create zip: $($_.Exception.Message)"
    }
}

# -------- Core Ops --------
function Run-Backup {
    param([string[]]$Keys)

    if (-not $Keys) { return }

    Write-Title "Backup Operation"
    Write-Host "Target: $DefaultBackupRoot"
    New-DirectoryIfMissing $DefaultBackupRoot

    foreach ($k in $Keys) {
        $src = $IncludePaths[$k]
        $dest = Join-Path $DefaultBackupRoot $k
        Copy-WithRobocopy -Source $src -Dest $dest
    }

    Create-BackupZip -BackupRoot $DefaultBackupRoot
    Write-Host "`nBackup completed." -ForegroundColor Green
}

function Run-Restore {
    param([string[]]$Keys, [string]$BackupRoot)

    if (-not $Keys) { return }

    Write-Title "Restore Operation"
    Write-Host "Source Root: $BackupRoot"
    
    # Confirm once for the batch
    if (-not (Confirm "Restore items from `"$BackupRoot`"? (Overwrites when needed)")) {
        Write-Host "Restore canceled."
        return
    }

    foreach ($k in $Keys) {
        if (-not $IncludePaths.Contains($k)) {
            Write-Warning "Unknown key: $k"
            continue
        }
        $src = Join-Path $BackupRoot $k
        $dest = $IncludePaths[$k]

        if (-not (Test-Path -LiteralPath $src)) {
            Write-Warning "Backup missing for $k at $src"
            continue
        }

        Write-Host "Restoring $k..."
        Copy-WithRobocopy -Source $src -Dest $dest
    }
    Write-Host "`nRestore completed." -ForegroundColor Green
}

# -------- Public Scenarios --------
function Start-BackupAll {
    Run-Backup -Keys $IncludePaths.Keys
}

function Start-BackupItem {
    $k = Select-Key -Keys $IncludePaths.Keys
    if ($k) {
        Run-Backup -Keys @($k)
    }
}

function Start-RestoreAll {
    $userItems = Get-UserItems
    if (-not $userItems) {
        Write-Warning "No user-dir items found to restore."
        return
    }
    
    # Preview
    Write-Title "Restore All Plan"
    foreach ($k in $userItems) {
        Write-Host ("{0,-16} -> {1}" -f $k, $IncludePaths[$k])
    }

    $backupRoot = Select-BackupRoot
    Run-Restore -Keys $userItems -BackupRoot $backupRoot
}

function Start-RestoreItem {
    $userItems = Get-UserItems
    $k = Select-Key -Keys $userItems
    if ($k) {
        $backupRoot = Select-BackupRoot
        Run-Restore -Keys @($k) -BackupRoot $backupRoot
    }
}

function Show-IncludedPaths {
    Write-Title "Included Paths"
    $IncludePaths.GetEnumerator() | ForEach-Object {
        $exists = if (Test-Path -LiteralPath $_.Value) { "✓" } else { "✗" }
        "{0,-16}  {1}  {2}" -f $_.Key, $exists, $_.Value
    } | Write-Host
}

function Show-RestorePaths {
    Write-Title "Restore Sources (User Dir Items)"
    $detected = Get-LatestBackupRootOnDesktop
    if ($detected) {
        Write-Host "Latest Desktop Backup: $detected" 
    }

    foreach ($k in (Get-UserItems)) {
        $target = $IncludePaths[$k]
        Write-Host ("{0,-16} -> {1}" -f $k, $target)
    }
}

function Show-Documentation {
    Write-Title "Script Documentation"
    $ScriptDocumentation | Write-Host
}

# -------- Menu --------
function Show-MainMenu {
    do {
        Write-Title "PwshBkp Menu"
        Write-Host "1) Backup item"
        Write-Host "2) Backup all"
        Write-Host "3) Restore item"
        Write-Host "4) Restore all"
        Write-Host "5) Show backup items and paths"
        Write-Host "6) Show restore items and paths"
        Write-Host "7) Script Documentation"
        Write-Host "8) Quit"
        $choice = Read-Host "Choose option"

        switch ($choice) {
            '1' { Start-BackupItem }
            '2' { Start-BackupAll }
            '3' { Start-RestoreItem }
            '4' { Start-RestoreAll }
            '5' { Show-IncludedPaths }
            '6' { Show-RestorePaths }
            '7' { Show-Documentation }
            '8' { return }
            default { Write-Warning "Invalid selection." }
        }
    } while ($true)
}

# Entry
Show-MainMenu
