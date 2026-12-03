# Windows Cleanup Helper

> **Language:** English | [简体中文 (Chinese)](README.zh-CN.md)

A safe, generalized PowerShell script that scans and cleans common Windows junk:
browser/Steam caches, temp files, crash dumps, thumbnail caches, WeChat/QQ/CapCut
logs, GPU shader caches, package manager caches (including conda), updater
leftovers, old launcher versions, system logs and memory dumps.

![Scan report](assets/scan-report.png)

To run the tool without typing commands, double-click `一键清理.bat`
(keep it in the same folder as `windows-cleanup.ps1`):

* [1] Scan only - report what can be cleaned, deletes nothing
* [2] Quick clean - SAFE items (100% junk)
* [3] Deep clean - SAFE + ASK items (also regenerable caches)
* [4] Admin deep clean - also ADMIN items (UAC prompt)
* [5] Drive scan - read-only report for any drive (needs Python)
* [6] System tune - TRIM, component-store cleanup, startup audit (UAC)
* [7] Health report - SSD SMART, filter drivers, free space (read-only)
* [0] Exit

![Menu](assets/menu.png)
![Disk before/after](assets/disk-before-after.png)

Everything is split into three categories:

| Category | Meaning | Removed with |
| --- | --- | --- |
| SAFE | 100% junk, regenerated automatically | `-Clean` |
| ASK | Regenerable but possibly useful | `-Clean -Yes` |
| ADMIN | System-level, needs an elevated shell | `-Clean -Yes` in an admin shell |

The default is scan-only. **Nothing is deleted until you pass `-Clean`.**

## Usage

```powershell
# Report what can be cleaned (no changes)
powershell -ExecutionPolicy Bypass -File windows-cleanup.ps1 -Scan

# Delete SAFE items (browser caches, temp, crash dumps, thumbnails, ...)
powershell -ExecutionPolicy Bypass -File windows-cleanup.ps1 -Clean

# Also delete ASK items (package caches, updater leftovers, recycle bin, ...)
powershell -ExecutionPolicy Bypass -File windows-cleanup.ps1 -Clean -Yes
```

For ADMIN items, run the script from an elevated PowerShell
(right-click the PowerShell icon > Run as administrator).

## Finding what to clean on a drive

`windows-cleanup.ps1` only cleans a fixed list of well-known junk paths. To see
what actually occupies a drive first - top-level folder sizes, cache-like
folders, outdated side-by-side versions, loose installers in the drive root,
and what the recycle bin still holds - use the read-only scanner:

```powershell
python scan-drive.py D:
python scan-drive.py D: --min-mb 200   # only list entries of 200 MB or more
python scan-drive.py --self-check      # check the version-sort / parsing logic
```

It walks the drive once and prints candidates for review: top-level sizes,
junk-named folders, side-by-side app versions, large installers/archives
(a 4 GB setup for something installed a year ago is the usual offender), loose
files in the drive root and what the recycle bin still holds. Nothing is
deleted, and directory junctions are never followed. The scanner needs
Python 3.7+; `windows-cleanup.ps1` itself still runs on stock Windows
PowerShell.

## Maintenance and health check (system-tune.ps1)

`system-tune.ps1` is the companion for everything that is not junk:

```powershell
# Read-only health report: SSD SMART, TRIM state, filter drivers, storage
# errors, startup items, free space and memory
powershell -ExecutionPolicy Bypass -File system-tune.ps1 -Report

# Elevated maintenance (menu [6]): junk cleanup, ReTrim both volumes,
# DISM component-store cleanup, disable Fast Startup, right-size the pagefile
powershell -ExecutionPolicy Bypass -File system-tune.ps1 -Apply
```

`-Apply` requires administrator rights and reuses `windows-cleanup.ps1 -Clean -Yes`
instead of duplicating its delete logic. It never touches user data, drivers,
security software, anti-cheat or services. Pagefile changes take effect after
the next reboot.

The report is also the fastest way to answer "why is my disk at 100%": it shows
the drive temperature, wear, the minifilters every I/O must pass through, and
recent `stornvme` / `disk` errors.

## What is cleaned

* SAFE: user temp files, Squirrel/Electron installer temp (the leftover
  `.nupkg` + `app.7z` of an update that already finished), browser caches
  (Edge / Chrome / Brave / Firefox), Steam's embedded browser cache, crash
  dumps, thumbnail caches, WebCache, old MATLAB ServiceHost versions,
  WeChat/QQ logs and crash info, CapCut runtime caches, NVIDIA / DirectX
  shader caches, user-level Windows Error Reporting, plus QQ Guild, NetEase
  live-stream companion (logs, web cache, media-SDK logs), Soda Music, Riot
  Client, CNKI E-Study, Epic Games Launcher and WeChat webview profile caches.
* ASK: uv / npm / pip / Unity / cargo / Gradle caches, Hugging Face and Ollama
  model weights, WPS document recovery points, conda package cache (runs
  `conda clean --all` automatically), game scratch caches, WeChat
  embedded-browser cache and mini-program plugin packages (skipped
  automatically while WeChat is running), WPS addons, browser Service
  Worker data, updater leftover installers (including Douyin
  app_shell_cache), old launcher versions, old QQ bundled-Chromium runtimes,
  Quark Cloud Drive updater leftovers, Recycle Bin.
* ADMIN: Windows Temp, Windows Update download cache, CBS logs, system error
  reports (WER), Visual Studio installer cache, system Package Cache,
  Logitech G HUB cache, Timi game update leftovers, Xiaomi Xiaoai service
  cache, Windows update rollback leftovers (LastGood.Tmp). Kernel/memory dumps
  (Minidump / MEMORY.DMP) are deliberately NOT cleaned: they are the only
  forensic evidence after a bluescreen or freeze.

## Safety mechanisms

* Browser and Steam caches are matched by exact folder names (Cache,
  Code Cache, GPUCache, ...); bookmarks, passwords, cookies, browsing history
  and local storage are never touched.
* Chat data is off limits: WeChat/QQ only expose their log, crash info and
  cache folders; chat history folders (FileStorage, xwechat_files, ...) are
  not in scope.
* The WeChat embedded-browser runtime is cleaned down to its HTTP cache and
  mini-program plugin packages only; radium users/web/mmkv/locales (engine
  and session data) are never touched, and WeChat-related items are skipped
  automatically while any WeChat process is running - deleting them under a
  running WeChat blanks the emoji search / built-in browser / mini-program
  panels until restart.
* Temp folders and system logs (Temp, CBS, WER, Minidump, ...) are emptied in
  place - the folders themselves are kept.
* The conda package cache is cleaned via `conda clean --all`; if conda cannot
  be found, the item is skipped and the folder is never deleted directly.
* Locked files (app currently running) are skipped and reported; close the app
  and run the script again.
* If a folder refuses to delete (read-only files, or an ACL that grants no
  DELETE - some apps install their old versions that way), the script retries
  entry by entry, clearing the read-only bit, and still never descends into a
  junction.

## What is deliberately left alone

These look like junk in a size report but are functional data, so they are
never in the delete list - clean them by hand only if you know the tradeoff:

* `C:\Windows\WinSxS` (component store) - DISM territory; cleaning it removes
  the rollback data of installed updates.
* Application content libraries - Autodesk Revit/CAD templates and family
  libraries, Adobe Camera Raw profiles, NVIDIA NGX (DLSS models). Deleting them
  breaks features until the app or driver is reinstalled.
* Driver backups and driver installers kept by vendor tools - needed to roll a
  driver back.
* Kernel/memory dumps (Minidump, LiveKernelReports, MEMORY.DMP) - the only
  forensic evidence after a bluescreen or freeze.
* `pagefile.sys` / `swapfile.sys`, chat history and received files, project
  folders, game installs and source code.
* Conda packages that `conda clean` reports as in use: they are hard-linked
  into environments, so deleting the folder breaks the environments.
* Items skipped because the owning app is running (WeChat, Steam, browsers).

## Notes

* Works on Windows 10/11 with Windows PowerShell 5.1 or PowerShell 7+.
* Uses only environment variables and contains no hardcoded usernames, so it
  adapts to any user profile.
* Deleted items are NOT sent to the Recycle Bin (except the Recycle Bin itself).
* After GPU shader caches (NVIDIA DXCache/GLCache, D3DSCache) are deleted, the
  first game launch recompiles shaders and starts slightly slower.
* Deleting the system Package Cache / VS installer cache means some programs
  will re-download installers for repair or uninstall.
* Deleting ASK model weights (Hugging Face, Ollama) or WPS recovery points is
  irreversible: models need a new download, WPS loses unsaved-work recovery.

## License

This project is licensed under the [MIT License](LICENSE).
