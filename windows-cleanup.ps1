<#
.SYNOPSIS
  Windows disk cleanup - scan and remove common junk/cache files safely.

.DESCRIPTION
  Categories:
    SAFE  - 100% junk, regenerated automatically
            (temp files, installer temp, browser/Steam caches, app logs,
             shader caches, crash dumps, thumbnails)
    ASK   - regenerable but possibly useful
            (package caches - conda via "conda clean", model weights,
             document recovery points, updater leftovers, old app versions,
             Service Worker data, recycle bin)
    ADMIN - system-level, requires an elevated shell
            (Windows Temp, Windows Update cache, ProgramData caches,
             CBS/WER logs; memory dumps are kept as crash evidence)

  Default mode is -Scan: nothing is deleted, only sizes are reported.
  Use -Clean to delete SAFE items. Add -Yes to also delete ASK items.
  ADMIN items are attempted only when running as Administrator.

.PARAMETER Scan
  Only report sizes and recommendations (default).

.PARAMETER Clean
  Delete SAFE items (and ASK items if -Yes is given).

.PARAMETER Yes
  Also delete ASK items. Use together with -Clean.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File windows-cleanup.ps1 -Scan
  powershell -ExecutionPolicy Bypass -File windows-cleanup.ps1 -Clean
  powershell -ExecutionPolicy Bypass -File windows-cleanup.ps1 -Clean -Yes
#>

param(
  [switch]$Scan,
  [switch]$Clean,
  [switch]$Yes
)

$ErrorActionPreference = "SilentlyContinue"

function Get-SizeMB([string]$path) {
  if (-not (Test-Path -LiteralPath $path)) { return 0 }
  $sum = (Get-ChildItem -LiteralPath $path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
  return [math]::Round($sum / 1MB, 1)
}

function Get-ItemSizeMB($item) {
  return [math]::Round($item.Length / 1MB, 1)
}

function Show-FreeSpace {
  foreach ($d in (Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction SilentlyContinue)) {
    Write-Output (" Free " + $d.DeviceID + "  " + [math]::Round($d.FreeSpace / 1GB, 1) + " GB")
  }
}

# Clear-RecycleBin empties EVERY drive's bin, so the reported size must be the
# sum over all fixed disks - otherwise clearing a 19 GB D: bin would look like
# it freed nothing. Fixed disks only: probing a dead network drive would stall.
function Get-RecycleBinSizeMB {
  $total = 0
  foreach ($d in (Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction SilentlyContinue)) {
    $total += Get-SizeMB ($d.DeviceID + "\`$Recycle.Bin")
  }
  return [math]::Round($total, 1)
}

$script:items = @()

function Add-Item([string]$path, [string]$label, [string]$cat, [switch]$ClearContents, [string]$Action) {
  if (-not $path) { return }
  if (-not (Test-Path -LiteralPath $path)) { return }
  $size = Get-SizeMB $path
  if ($size -gt 0) {
    $script:items += [PSCustomObject]@{ Path = $path; Label = $label; Cat = $cat; SizeMB = $size; ClearContents = [bool]$ClearContents; Action = $Action }
  }
}

function Add-File($item, [string]$label, [string]$cat) {
  if (-not $item) { return }
  $size = Get-ItemSizeMB $item
  if ($size -gt 0) {
    $script:items += [PSCustomObject]@{ Path = $item.FullName; Label = $label; Cat = $cat; SizeMB = $size; ClearContents = $false }
  }
}

function Scan-CacheDirs([string]$root, [string]$labelPrefix, [string[]]$names, [string]$cat) {
  if (-not $root -or -not (Test-Path -LiteralPath $root)) { return }
  Get-ChildItem -LiteralPath $root -Recurse -Directory -Force -ErrorAction SilentlyContinue |
    Where-Object { $names -ccontains $_.Name } |
    ForEach-Object {
      $rel = $_.FullName.Substring($root.Length).TrimStart('\')
      Add-Item $_.FullName ($labelPrefix + $rel) $cat
    }
}

# Numeric version key for "keep the newest" comparisons: plain string sort
# would rank v1.9 above v1.10 and delete the in-use newer version.
function Get-VersionKey([string]$name) {
  $m = [regex]::Match($name, '\d+(\.\d+)*')
  if (-not $m.Success) { return [long]-1 }
  $parts = @($m.Value.Split('.') | ForEach-Object { [int]$_ })
  while ($parts.Count -lt 4) { $parts += 0 }
  return [long](("{0:D5}{1:D5}{2:D5}{3:D5}" -f $parts[0], $parts[1], $parts[2], $parts[3]))
}

$L = $env:LOCALAPPDATA
$R = $env:APPDATA

# ---------- SAFE items ----------
Add-Item (Join-Path $L "Temp") "User temp files (contents)" "SAFE" -ClearContents
Add-Item (Join-Path $L "CrashDumps") "Crash dumps" "SAFE"
# Squirrel/Electron apps stage updates here and never clean up afterwards:
# the .nupkg + app.7z of an update that finished months ago stay forever.
Add-Item (Join-Path $L "SquirrelTemp") "Squirrel installer temp (nupkg/app.7z)" "SAFE"
Add-Item (Join-Path $L "Microsoft\Windows\WebCache") "WebCache (close browsers first)" "SAFE"

# Browser caches: exact folder names only, never profile/cookie data.
# Service Worker / Media Cache go to ASK (some web apps keep offline state there).
$cacheNames = @("Cache", "Code Cache", "GPUCache", "GrShaderCache", "ShaderCache", "DawnWebGPUCache", "cache2")
$swNames = @("Service Worker", "Media Cache")
$chromiumRoots = @(
  (Join-Path $L "Microsoft\Edge\User Data"),
  (Join-Path $L "Google\Chrome\User Data"),
  (Join-Path $L "BraveSoftware\Brave-Browser\User Data")
)
foreach ($root in $chromiumRoots) {
  Scan-CacheDirs $root "Browser cache: " $cacheNames "SAFE"
  Scan-CacheDirs $root "Browser Service Worker: " $swNames "ASK"
}
Scan-CacheDirs (Join-Path $R "Mozilla\Firefox\Profiles") "Browser cache: " $cacheNames "SAFE"
# Steam embedded browser: cache-like subfolders only, keeps cookies/localStorage
Scan-CacheDirs (Join-Path $L "Steam\htmlcache") "Steam web cache: " $cacheNames "SAFE"

# App logs / crash info (regenerate on next run; chat data folders untouched)
Add-Item (Join-Path $R "Tencent\xwechat\log") "WeChat(New) log" "SAFE"
Add-Item (Join-Path $R "Tencent\xwechat\crashinfo") "WeChat(New) crash info" "SAFE"
Add-Item (Join-Path $R "Tencent\WeChat\log") "WeChat classic log" "SAFE"
Add-Item (Join-Path $R "Tencent\QQ\webkitex_cache") "QQ embedded browser cache" "SAFE"
# Other app caches: same exact-name rule, local storage/cookies never touched.
Scan-CacheDirs (Join-Path $R "qq_guild") "QQ Guild cache: " $cacheNames "SAFE"
# NetEase live-streaming companion (webcast_mate): one folder per concern,
# keep the table explicit instead of five near-identical lines.
foreach ($lm in @(
  @("gecko_cache", "gecko cache"),
  @("logs", "logs"),
  @("biz-logs", "business logs"),
  @("Cache", "web cache"),
  @("mediasdk_log", "media SDK logs")
)) {
  Add-Item (Join-Path $R ("webcast_mate\" + $lm[0])) ("NetEase live-companion " + $lm[1]) "SAFE"
}
Add-Item (Join-Path $R "SodaMusic\LunaCacheV2") "Soda Music cache" "SAFE"
Add-Item (Join-Path $R "riot-client-ux\Cache") "Riot Client web cache" "SAFE"
Add-Item (Join-Path $env:PUBLIC "Documents\CNKI E-Study\cef_root_cache") "CNKI E-Study browser cache" "SAFE"

# CapCut runtime caches only; Projects/Resources hold user data. Download cache is ASK (below).
# CEF is scanned for cache-like subfolders only (it also holds cookies/local storage).
$capcut = Join-Path $L "JianyingPro\User Data"
Scan-CacheDirs (Join-Path $capcut "CEF") "CapCut CEF cache: " $cacheNames "SAFE"
Add-Item (Join-Path $capcut "Log") "CapCut log" "SAFE"
Add-Item (Join-Path $capcut "Tracking") "CapCut tracking logs" "SAFE"

Add-Item (Join-Path $capcut "Cache") "CapCut runtime cache" "SAFE"

# WeChat(New) radium webview profiles: Chromium HTTP caches only. Session and
# engine data lives in users/, web/, mmkv/ - the exact-name filter below
# matches nothing there, so only Cache / Code Cache / GPUCache get listed.
Scan-CacheDirs (Join-Path $R "Tencent\xwechat\radium\web\profiles") "WeChat(New) profile cache: " $cacheNames "SAFE"

# Epic Games Launcher embedded-browser cache (rebuilt on next launch)
Scan-CacheDirs (Join-Path $L "EpicGamesLauncher\Saved") "Epic launcher web cache: " @("webcache_4430") "SAFE"

# GPU shader caches (regenerated; first game/app launch recompiles shaders)
Add-Item (Join-Path $L "NVIDIA\DXCache") "NVIDIA DX shader cache" "SAFE"
Add-Item (Join-Path $L "NVIDIA\GLCache") "NVIDIA GL shader cache" "SAFE"
Add-Item (Join-Path $L "NVIDIA\OptixCache") "NVIDIA Optix cache" "SAFE"
Add-Item (Join-Path $env:USERPROFILE "AppData\LocalLow\NVIDIA\DXCache") "NVIDIA DX shader cache (LocalLow)" "SAFE"
Add-Item (Join-Path $env:USERPROFILE "AppData\LocalLow\NVIDIA\PerDriverVersion\DXCache") "NVIDIA DX shader cache (per driver)" "SAFE"
Add-Item (Join-Path $L "D3DSCache") "DirectX shader cache" "SAFE"

# Windows Error Reporting, user level: queued crash reports only
Add-Item (Join-Path $L "Microsoft\Windows\WER") "WER reports user (contents)" "SAFE" -ClearContents

# Explorer thumbnail cache
$thumbDir = Join-Path $L "Microsoft\Windows\Explorer"
if (Test-Path -LiteralPath $thumbDir) {
  Get-ChildItem -LiteralPath $thumbDir -Filter "thumbcache_*.db" -File -Force -ErrorAction SilentlyContinue |
    ForEach-Object { Add-File $_ ("Thumbnail cache: " + $_.Name) "SAFE" }
}

# MATLAB ServiceHost: old versions + logs (keep the newest by numeric version)
$msh = Join-Path $L "MathWorks\ServiceHost"
if (Test-Path -LiteralPath $msh) {
  $versions = Get-ChildItem -LiteralPath $msh -Directory -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^v[\d.]+$' } |
    Sort-Object { Get-VersionKey $_.Name } -Descending
  if ($versions.Count -gt 1) {
    $keep = $versions[0].Name
    $versions | Select-Object -Skip 1 |
      ForEach-Object { Add-Item $_.FullName ("MATLAB ServiceHost old: " + $_.Name + " (keep " + $keep + ")") "SAFE" }
  }
  Add-Item (Join-Path $msh "logs") "MATLAB ServiceHost logs" "SAFE"
}

# ---------- ASK items ----------
Add-Item (Join-Path $L "uv\cache") "uv package cache" "ASK"
Add-Item (Join-Path $L "npm-cache") "npm cache" "ASK"
Add-Item (Join-Path $L "pip\cache") "pip cache" "ASK"
Add-Item (Join-Path $L "Unity\cache") "Unity cache" "ASK"
Add-Item (Join-Path $L "ForzaHorizon4\scratch") "Forza Horizon 4 scratch cache" "ASK"
# Hugging Face / generic python model cache: re-downloaded on demand, may be
# needed offline, so it stays in ASK instead of SAFE.
Add-Item (Join-Path $env:USERPROFILE ".cache\huggingface") "Hugging Face model cache" "ASK"
# Local LLM weights: large but re-downloadable ("ollama pull"), and often
# wanted offline - ASK, never SAFE.
Add-Item (Join-Path $env:USERPROFILE ".ollama\models") "Ollama models (re-pull to restore)" "ASK"
# WPS Office crash-recovery copies of documents. Junk after a clean shutdown,
# but deleting them drops recovery points for unsaved work - ASK only.
Add-Item (Join-Path $R "Kingsoft\office6\backup") "WPS document recovery points" "ASK"

# Tencent WeChat embedded-browser runtime. Only the HTTP cache and the
# mini-program plugin package dir are junk. radium/users, /web, /mmkv,
# /locales and device_uuid hold session data and engine resources that
# WeChat does NOT regenerate while running: deleting them blanks the emoji
# search / built-in browser / mini-program panels until WeChat restarts.
# These entries are skipped automatically while any WeChat process is alive.
Add-Item (Join-Path $R "Tencent\xwechat\radium\cache") "WeChat(New) embedded-browser cache (close WeChat first)" "ASK" -Action "WeChatClean"
Add-Item (Join-Path $R "Tencent\xwechat\xplugin") "WeChat(New) mini-program plugin cache (close WeChat first)" "ASK" -Action "WeChatClean"
Add-Item (Join-Path $R "Tencent\WeChat\XPlugin") "WeChat classic mini-program plugin cache (close WeChat first)" "ASK" -Action "WeChatClean"
Add-Item (Join-Path $R "Kingsoft\wps\addons") "WPS addons/components" "ASK"
Add-Item (Join-Path $L "QuarkCloudDrive\User Data\updates") "Quark Cloud Drive updater leftovers" "ASK"

# conda: cleaned via "conda clean --all" in clean mode, never deleted directly.
# Resolve the install from conda.exe itself so the scanned pkgs dir and the
# "conda clean" run always belong to the same install (PATH may point at a
# different distribution than %USERPROFILE%\miniconda3).
function Get-CondaInstall {
  $exe = Join-Path $env:USERPROFILE "miniconda3\Scripts\conda.exe"
  if (-not (Test-Path -LiteralPath $exe)) {
    $cmd = Get-Command conda -ErrorAction SilentlyContinue
    if ($cmd) { $exe = $cmd.Source }
  }
  if (-not $exe -or -not (Test-Path -LiteralPath $exe)) { return $null }
  $root = Split-Path -Parent (Split-Path -Parent $exe)  # strip Scripts\condabin + exe
  if (-not (Test-Path -LiteralPath (Join-Path $root "pkgs"))) {
    $root = Split-Path -Parent $exe  # some layouts install conda.exe one level down
  }
  $pkgs = Join-Path $root "pkgs"
  if (-not (Test-Path -LiteralPath $pkgs)) { return $null }
  return @{ Exe = $exe; Pkgs = $pkgs }
}
$condaInstall = Get-CondaInstall
if ($condaInstall) {
  Add-Item $condaInstall.Pkgs "conda package cache (conda clean)" "ASK" -Action "CondaClean"
}
Add-Item (Join-Path $env:USERPROFILE ".cargo\registry") "cargo registry cache" "ASK"
Add-Item (Join-Path $env:USERPROFILE ".gradle\caches") "Gradle dependency cache" "ASK"
Add-Item (Join-Path $capcut "Download") "CapCut downloaded materials cache" "ASK"

# Recycle bin (permanent delete - only with -Yes)
$rbPath = "C:\`$Recycle.Bin"
$rbSize = Get-RecycleBinSizeMB
if ($rbSize -gt 0) {
  $script:items += [PSCustomObject]@{ Path = $rbPath; Label = "Recycle Bin, ALL drives (permanent)"; Cat = "ASK"; SizeMB = $rbSize; ClearContents = $false; Action = "RecycleBin" }
}

# Updater leftover installers: installer.exe inside *updater* folders
Get-ChildItem -LiteralPath $L -Directory -Force -ErrorAction SilentlyContinue |
  Where-Object { $_.Name -match "updater" } |
  ForEach-Object {
    Get-ChildItem -LiteralPath $_.FullName -File -Force -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -match "^installer.*\.exe$" } |
      ForEach-Object { Add-File $_ ("Updater leftover: " + $_.Directory.Name + "\" + $_.Name) "ASK" }
  }

# Douyin desktop installer cache: app_shell_cache_<id> folders in LocalAppData
Get-ChildItem -LiteralPath $L -Directory -Filter "app_shell_cache_*" -Force -ErrorAction SilentlyContinue |
  ForEach-Object { Add-Item $_.FullName "Douyin installer cache" "ASK" }

# Old app-* versions in launchers (group within the same parent folder only,
# keep the newest by numeric version - see Get-VersionKey)
Get-ChildItem -LiteralPath $L -Directory -Force -ErrorAction SilentlyContinue |
  Where-Object { $_.Name -match "^(app|pcr)-\d" } |
  Group-Object { $_.Parent.FullName + "::" + ($_.Name -replace "-\d[\d.]*$", "") } |
  ForEach-Object {
    $group = @($_.Group | Sort-Object { Get-VersionKey $_.Name } -Descending)
    if ($group.Count -gt 1) {
      $keep = $group[0].Name
      $group | Select-Object -Skip 1 |
        ForEach-Object { Add-Item $_.FullName ("Old launcher version: " + $_.Name + " (keep " + $keep + ")") "ASK" }
    }
  }

# QQ(NT) ships one bundled Chromium runtime per app version; only the newest is
# in use, the rest are leftovers. Confirm QQ is closed before deleting.
$qqlibcef = Join-Path $R "Tencent\QQ\libcef"
if (Test-Path -LiteralPath $qqlibcef) {
  $cef = Get-ChildItem -LiteralPath $qqlibcef -Directory -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^\d+(\.\d+)+$' } |
    Sort-Object { Get-VersionKey $_.Name } -Descending
  if ($cef.Count -gt 1) {
    $keep = $cef[0].Name
    $cef | Select-Object -Skip 1 |
      ForEach-Object { Add-Item $_.FullName ("QQ libcef old version: " + $_.Name + " (keep " + $keep + ")") "ASK" }
  }
}

# ---------- ADMIN items ----------
Add-Item (Join-Path $env:ProgramData "Timi Personal Computing\Update") "Timi game update leftovers" "ADMIN"
Add-Item (Join-Path $env:ProgramData "Microsoft\VisualStudio\Packages") "Visual Studio installer cache" "ADMIN"
Add-Item (Join-Path $env:ProgramData "Package Cache") "System Package Cache" "ADMIN"
Add-Item (Join-Path $env:ProgramData "LGHUB\cache") "Logitech G HUB cache" "ADMIN"
Add-Item (Join-Path $env:ProgramData "MI\XiaoaiService\cache") "Xiaomi Xiaoai service cache" "ADMIN"
Add-Item "C:\Windows\Temp" "Windows Temp (contents)" "ADMIN" -ClearContents
Add-Item "C:\Windows\SoftwareDistribution\Download" "Windows Update download cache" "ADMIN"
Add-Item "C:\Windows\Logs\CBS" "CBS logs (contents)" "ADMIN" -ClearContents
Add-Item (Join-Path $env:ProgramData "Microsoft\Windows\WER") "WER reports system (contents)" "ADMIN" -ClearContents
Add-Item "C:\Windows\LastGood.Tmp" "Windows update rollback leftovers" "ADMIN"
# Memory dumps (Minidump / LiveKernelReports / MEMORY.DMP) are intentionally NOT
# in this list: they are the only forensic evidence after a bluescreen/freeze,
# and this machine is in a freeze-investigation period. Clean them manually
# only after the evidence is no longer needed.

# ---------- report ----------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

Write-Output "=========================================="
Write-Output " Windows Cleanup"
Write-Output (" Machine: " + $env:COMPUTERNAME + "   Elevated: " + $isAdmin)
Show-FreeSpace
Write-Output "=========================================="

if ($script:items.Count -eq 0) {
  Write-Output "No junk found. Nothing to do."
} else {
  $script:items | Sort-Object Cat, SizeMB -Descending |
    Format-Table @{n = "Cat"; e = { $_.Cat } }, @{n = "SizeMB"; e = { $_.SizeMB } }, Label, Path -AutoSize |
    Out-String -Width 240 | Write-Output

  foreach ($g in ($script:items | Group-Object Cat)) {
    $total = ($g.Group | Measure-Object SizeMB -Sum).Sum
    Write-Output ("Total " + $g.Name + ": " + [math]::Round($total / 1024, 2) + " GB")
  }
}

# Last-resort remover for trees that rmdir cannot touch: a file whose ACL grants
# no DELETE (apps sometimes install their old versions with Users:(RX) only)
# makes both "rmdir /s /q" and Remove-Item fail with access denied, and the item
# is then reported as "Skipped/locked" forever. Walk bottom-up, clear the
# read-only bit, delete entry by entry. Reparse points are removed as links
# only, so a junction target is never touched.
function Remove-JunkTree([string]$path) {
  $node = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if ($null -eq $node) { return }
  if (($node.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
    [IO.Directory]::Delete($path, $false)
    return
  }
  foreach ($child in @(Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue)) {
    if ($child.PSIsContainer) {
      Remove-JunkTree $child.FullName
    } else {
      try { [IO.File]::SetAttributes($child.FullName, [IO.FileAttributes]::Normal) } catch { }
      Remove-Item -LiteralPath $child.FullName -Force -ErrorAction SilentlyContinue
    }
  }
  try { [IO.Directory]::Delete($path, $false) } catch { }
}

function Remove-JunkItem($it) {
  $before = Get-SizeMB $it.Path
  if ($it.ClearContents) {
    # Windows PowerShell 5.1 Remove-Item -Recurse FOLLOWS directory junctions
    # and would recurse into their targets. Snapshot first, then per child:
    # reparse points are deleted as links only, dirs via rmdir (which also
    # never enters junction targets), plain files directly.
    $children = @(Get-ChildItem -LiteralPath $it.Path -Force -ErrorAction SilentlyContinue)
    foreach ($child in $children) {
      if (($child.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        Remove-Item -LiteralPath $child.FullName -Force -ErrorAction SilentlyContinue
      } elseif ($child.PSIsContainer) {
        cmd /c rmdir /s /q "$($child.FullName)" 2>&1 | Out-Null
        Remove-JunkTree $child.FullName
      } else {
        Remove-Item -LiteralPath $child.FullName -Force -ErrorAction SilentlyContinue
        if ([IO.File]::Exists($child.FullName)) {
          try { [IO.File]::SetAttributes($child.FullName, [IO.FileAttributes]::Normal) } catch { }
          Remove-Item -LiteralPath $child.FullName -Force -ErrorAction SilentlyContinue
        }
      }
    }
  } else {
    # rmdir /s /q removes the directory itself without entering junction
    # targets (PS 5.1 Remove-Item -Recurse would follow them and could wipe
    # user data behind a junction). Anything it leaves behind is handed to
    # Remove-JunkTree (read-only bit / restrictive ACL).
    cmd /c rmdir /s /q "$($it.Path)" 2>&1 | Out-Null
    Remove-JunkTree $it.Path
  }
  $after = Get-SizeMB $it.Path
  return ($before - $after)
}

if ($Clean) {
  Write-Output ""
  Write-Output "=== CLEAN MODE ==="
  $freed = 0
  $targets = @($script:items | Where-Object { $_.Cat -eq "SAFE" })
  if ($Yes) {
    $targets += @($script:items | Where-Object { $_.Cat -eq "ASK" })
  }
  foreach ($it in $targets) {
    if ($it.Action -eq "RecycleBin") {
      if ($Yes) {
        Clear-RecycleBin -Force -ErrorAction SilentlyContinue
        $after = Get-RecycleBinSizeMB
        $f = $it.SizeMB - $after
        if ($f -gt 0) { Write-Output ("Deleted " + $it.Label + " (-" + $f + " MB)") }
        else { Write-Output ("Skipped/locked " + $it.Label) }
        $freed += $f
      }
      continue
    }
    if ($it.Action -eq "CondaClean") {
      $ci = Get-CondaInstall
      if ($ci) {
        & $ci.Exe clean --all -y | Out-Null
        $after = Get-SizeMB $it.Path
        $f = $it.SizeMB - $after
        if ($f -gt 0) { Write-Output ("Deleted " + $it.Label + " (-" + $f + " MB)") }
        else { Write-Output ("Nothing to clean " + $it.Label) }
        $freed += $f
      } else {
        Write-Output "Skipped conda package cache: conda.exe not found (pkgs folder NOT deleted directly)"
      }
      continue
    }
    # WeChat web-runtime items: a running WeChat locks its files, and a
    # partial delete corrupts the embedded browser (blank panels until
    # restart) - skip while any WeChat process is alive.
    if ($it.Action -eq "WeChatClean" -and
        @(Get-Process -Name "Weixin","WeChat","WeChatAppEx","WeChatPlayer","WeChatApp" -ErrorAction SilentlyContinue).Count -gt 0) {
      Write-Output ("Skipped " + $it.Label + " (WeChat is running - quit WeChat and run again)")
      continue
    }
    $f = Remove-JunkItem $it
    if ($f -gt 0) { Write-Output ("Deleted " + $it.Label + " (-" + $f + " MB)") }
    else { Write-Output ("Skipped/locked " + $it.Label) }
    $freed += $f
  }
  if ($isAdmin -and $Yes) {
    foreach ($it in @($script:items | Where-Object { $_.Cat -eq "ADMIN" })) {
      $f = Remove-JunkItem $it
      if ($f -gt 0) { Write-Output ("Deleted " + $it.Label + " (-" + $f + " MB)") }
      else { Write-Output ("Skipped/locked " + $it.Label) }
      $freed += $f
    }
  } elseif ($isAdmin) {
    Write-Output "ADMIN items skipped: add -Yes to clean system caches in an elevated shell."
  } elseif (@($script:items | Where-Object { $_.Cat -eq "ADMIN" }).Count -gt 0) {
    Write-Output ""
    Write-Output "ADMIN items skipped: run this script from an elevated PowerShell to clean system caches."
  }
  Write-Output ""
  Write-Output ("Total freed: " + [math]::Round($freed / 1024, 2) + " GB")
  Write-Output "Free space now:"
  Show-FreeSpace
} else {
  Write-Output ""
  Write-Output "Run with -Clean to delete SAFE items; add -Yes for ASK items; elevate for ADMIN items."
}
