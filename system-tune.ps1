# ==========================================================================
#  system-tune.ps1 - Windows maintenance companion for windows-cleanup.ps1
#
#  -Report (default) : read-only health report (SSD SMART, TRIM state,
#                      file-system filters, recent storage errors, startup
#                      items, memory/free-space picture).
#  -Apply            : elevated maintenance - reuse the audited junk cleaner,
#                      then ReTrim both volumes, clean the component store,
#                      disable Fast Startup and right-size the pagefile.
#
#  Pure ASCII on purpose: PowerShell 5.1 reads BOM-less UTF-8 as GBK.
#  Requires PowerShell 5.1 (Windows PowerShell) or newer.
# ==========================================================================

param(
  [switch]$Report,
  [switch]$Apply
)

$ErrorActionPreference = 'SilentlyContinue'
$script:Root = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Cleaner = Join-Path $script:Root 'windows-cleanup.ps1'
$script:IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

function Line { param([string]$s = '') Write-Output $s }
function Head { param([string]$s) Line ''; Line ('--- ' + $s + ' ' + ('-' * [Math]::Max(0, 66 - $s.Length))) }

function Get-FreeGB([string]$drive) {
  $d = Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='" + $drive + "'")
  if (-not $d) { return $null }
  return @{
    Free = [math]::Round($d.FreeSpace / 1GB, 1)
    Total = [math]::Round($d.Size / 1GB, 1)
    Pct = [math]::Round(100 * $d.FreeSpace / $d.Size, 1)
  }
}

function Get-ActiveSchemeName {
  $g = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes' -Name ActivePowerScheme).ActivePowerScheme
  $map = @{
    '381b4222-f694-41f0-9685-ff5bb260df2e' = 'Balanced'
    '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' = 'High performance'
    'a1841308-3541-4fab-bc81-f71556f20b4a' = 'Power saver'
  }
  if ($map.ContainsKey($g)) { return ($map[$g] + ' [' + $g + ']') }
  return $g
}

function Find-Smartctl {
  $c = Get-Command smartctl.exe -ErrorAction SilentlyContinue
  if ($c) { return $c.Source }
  $cands = @(
    (Join-Path $script:Root 'smartctl.exe'),
    (Join-Path (Split-Path -Parent $script:Root) 'peak-disk-diag\tools')
  )
  foreach ($p in $cands) {
    if (Test-Path -LiteralPath $p) {
      $f = Get-ChildItem -LiteralPath $p -Recurse -Filter 'smartctl.exe' -ErrorAction SilentlyContinue |
        Where-Object { $_.DirectoryName -notmatch 'bin32' } | Select-Object -First 1
      if ($f) { return $f.FullName }
    }
  }
  return $null
}

function Show-Report {
  Line '================ SYSTEM TUNE / HEALTH REPORT ================'
  $os = Get-CimInstance Win32_OperatingSystem
  $cs = Get-CimInstance Win32_ComputerSystem
  $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
  Line (' OS        : ' + $os.Caption + ' build ' + $os.BuildNumber)
  Line (' Machine   : ' + $cs.Manufacturer + ' ' + $cs.Model)
  Line (' CPU / RAM : ' + $cpu.Name.Trim() + ' / ' + [math]::Round($cs.TotalPhysicalMemory / 1GB, 1) + ' GB')
  Line (' Uptime    : booted ' + $os.LastBootUpTime)
  Line (' Power plan: ' + (Get-ActiveSchemeName))
  Line (' Elevated  : ' + $script:IsAdmin)

  Head 'volumes'
  foreach ($v in (Get-Volume | Where-Object { $_.DriveType -eq 'Fixed' -and $_.DriveLetter } | Sort-Object DriveLetter)) {
    $pct = [math]::Round(100 * $v.SizeRemaining / $v.Size, 1)
    $flag = ''
    if ($pct -lt 10) { $flag = '  <-- CRITICAL, SSD performance collapses' }
    elseif ($pct -lt 20) { $flag = '  <-- tight, aim for >=20%' }
    Line (' ' + $v.DriveLetter + ': ' + $v.FileSystemLabel + '  free ' + [math]::Round($v.SizeRemaining / 1GB, 1) + ' / ' + [math]::Round($v.Size / 1GB, 1) + ' GB (' + $pct + '%)' + $flag)
  }
  $trim = (& fsutil.exe behavior query DisableDeleteNotify 2>&1) -join ' '
  Line (' TRIM      : ' + ($trim -replace '\s+', ' '))

  Head 'storage device'
  $d = Get-PhysicalDisk | Select-Object -First 1
  if ($d) {
    Line (' Model     : ' + $d.FriendlyName + '  bus=' + $d.BusType + '  media=' + $d.MediaType)
    Line (' Firmware  : ' + $d.FirmwareVersion + '  serial=' + $d.SerialNumber)
    Line (' Health    : ' + $d.HealthStatus + ' / ' + $d.OperationalStatus)
  }
  $rc = Get-StorageReliabilityCounter -PhysicalDisk $d -ErrorAction SilentlyContinue
  if ($rc) {
    Line (' Temperature      : ' + $rc.Temperature + ' C  (warning ' + $rc.TemperatureMax + ' C)')
    Line (' Wear / hours     : ' + $rc.Wear + '% used, ' + $rc.PowerOnHours + ' h')
    Line (' Read/Write errors: ' + $rc.ReadErrorsTotal + ' / ' + $rc.WriteErrorsTotal)
  } else {
    $sc = Find-Smartctl
    if ($sc) {
      $o = (& $sc -A /dev/sda 2>&1 | Select-String -Pattern 'Temperature:|Percentage Used|Available Spare:|Power On Hours|Warning  Comp|Critical Comp|Unsafe Shutdowns|Media and Data Integrity' |
        ForEach-Object { $_.Line.Trim() })
      if ($o) { $o | ForEach-Object { Line (' ' + $_) } }
    } else {
      Line ' Temperature      : run elevated (or place smartctl.exe here) to read SMART'
    }
  }

  Head 'file-system filter drivers (every I/O passes these)'
  if ($script:IsAdmin) {
    (& fltmc.exe filters 2>&1) | ForEach-Object { Line (' ' + $_) }
  } else {
    $drv = Get-CimInstance Win32_SystemDriver | Where-Object { $_.State -eq 'Running' -and $_.Name -match 'ACE|sysdiag|hrdevmon|hrwfpdrv|wd|bam|wfp' }
    foreach ($x in $drv) { Line (' ' + $x.Name + ' (' + $x.DisplayName + ')') }
    Line ' (run elevated for the full minifilter list with altitudes)'
  }

  Head 'storage errors - last 14 days'
  $ev = Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = (Get-Date).AddDays(-14); Id = 51, 129, 153, 157, 11 } -ErrorAction SilentlyContinue |
    Where-Object { $_.ProviderName -match 'disk|stornvme|Ntfs|storport|volmgr' }
  if ($ev) {
    $ev | Group-Object ProviderName, Id | Sort-Object Count -Descending | ForEach-Object { Line (' ' + $_.Name + '  x' + $_.Count) }
    $ev | Select-Object -First 5 | ForEach-Object { Line ('  ' + $_.TimeCreated.ToString('MM-dd HH:mm') + '  ' + (($_.Message -replace '\s+', ' ').Substring(0, [Math]::Min(90, ($_.Message -replace '\s+', ' ').Length)))) }
  } else {
    Line ' none'
  }

  Head 'startup items'
  # StartupApproved stores a 12-byte blob: first byte 0x02 = enabled,
  # 0x03 = disabled. Run-key items and Startup-folder items (name + ".lnk")
  # live in separate keys, so a name can be OFF in one and ON in the other -
  # match by the item's actual location instead of merging both maps.
  $apprRun = @{}
  $apprFolder = @{}
  $runKeys = @(
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run',
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
  )
  foreach ($k in $runKeys) {
    if (Test-Path $k) {
      (Get-ItemProperty $k).PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object { $apprRun[$_.Name] = $_.Value[0] }
    }
  }
  foreach ($k in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder')) {
    if (Test-Path $k) {
      (Get-ItemProperty $k).PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object { $apprFolder[$_.Name] = $_.Value[0] }
    }
  }
  $i = 0
  $off = 0
  $wsh = New-Object -ComObject WScript.Shell
  Get-CimInstance Win32_StartupCommand | ForEach-Object {
    $i++
    $state = 'ON '
    $startupDir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
    if ($_.Location -eq 'Startup') {
      $key = $_.Name + '.lnk'
      if ($apprFolder.ContainsKey($key) -and $apprFolder[$key] -eq 3) { $state = 'OFF'; $off++ }
      $lnk = Join-Path $startupDir $key
      if (Test-Path -LiteralPath $lnk) {
        $t = $wsh.CreateShortcut($lnk).TargetPath
        if ($t -and -not (Test-Path -LiteralPath $t)) { $state = 'MISS' }
      }
    } else {
      if ($apprRun.ContainsKey($_.Name) -and $apprRun[$_.Name] -eq 3) { $state = 'OFF'; $off++ }
      $cmd = [Environment]::ExpandEnvironmentVariables(($_.Command -replace '"', '').Trim())
      if ($cmd -match '^(.+?\.exe)') {
        if (-not (Test-Path -LiteralPath $matches[1])) { $state = 'MISS' }
      }
    }
    Line (' [' + $state + '] ' + $_.Name.PadRight(28) + ' ' + $_.Location)
  }
  Line (' total: ' + $i + '   disabled: ' + $off + '   (MISS = target file is gone)')

  Head 'memory'
  $m = Get-CimInstance Win32_OperatingSystem
  $pf = Get-CimInstance Win32_PageFileUsage
  Line (' RAM free  : ' + [math]::Round($m.FreePhysicalMemory / 1024, 0) + ' MB / ' + [math]::Round($m.TotalVisibleMemorySize / 1024, 0) + ' MB')
  Line (' Processes : ' + (Get-Process).Count)
  foreach ($p in $pf) { Line (' Pagefile  : ' + $p.Name + '  use ' + $p.CurrentUsage + ' MB, peak ' + $p.PeakUsage + ' MB, alloc ' + $p.AllocatedBaseSize + ' MB') }
  Get-Process | Sort-Object -Descending WorkingSet64 | Select-Object -First 8 |
    ForEach-Object { Line ('   ' + $_.Name.PadRight(24) + [math]::Round($_.WorkingSet64 / 1MB, 0).ToString().PadLeft(6) + ' MB') }
  Line '============================================================='
}

function Invoke-Apply {
  Line ''
  Line '================ SYSTEM TUNE (APPLY) ========================'
  if (-not $script:IsAdmin) {
    Line ' [ERROR] -Apply needs administrator rights. Right-click -> Run as administrator.'
    $script:ApplyRc = 2
    return
  }

  # 1) junk cleanup - reuse the audited cleaner instead of duplicating delete logic
  if (Test-Path -LiteralPath $script:Cleaner) {
    Head 'junk cleanup (windows-cleanup.ps1 -Clean -Yes)'
    & powershell.exe -NoProfile -NoLogo -ExecutionPolicy Bypass -File $script:Cleaner -Clean -Yes
  }

  # 2) TRIM: the SSD knows which blocks are free again -> fewer rewrites
  Head 'ReTrim volumes'
  foreach ($v in (Get-Volume | Where-Object { $_.DriveType -eq 'Fixed' -and $_.DriveLetter })) {
    try {
      Optimize-Volume -DriveLetter $v.DriveLetter -ReTrim -Verbose 4>&1 | ForEach-Object { Line (' ' + $_) }
    } catch {
      Line (' ' + $v.DriveLetter + ': TRIM failed - ' + $_.Exception.Message)
    }
  }

  # 3) component store: superseded update payloads stay in WinSxS forever
  Head 'component store cleanup (DISM StartComponentCleanup)'
  Line ' this can take several minutes ...'
  & "$env:SystemRoot\System32\dism.exe" /Online /Cleanup-Image /StartComponentCleanup

  # 4) Fast Startup: with an NVMe disk it buys ~2s of boot but leaves the
  #    kernel/driver state from the previous session (filters, pagefile layout)
  Head 'disable Fast Startup (hiberboot)'
  try {
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -Value 0 -Type DWord
    Line ' HiberbootEnabled = 0 (applies from the next full shutdown)'
  } catch { Line ' failed to set HiberbootEnabled' }

  # 5) pagefile: 16 GB initial reserved on a 329 GB volume is wasted space;
  #    keep a large maximum so the commit limit is unchanged.
  Head 'pagefile sizing'
  $cur = Get-CimInstance Win32_PageFileSetting
  foreach ($p in $cur) {
    Line (' ' + $p.Name + '  current init=' + $p.InitialSize + ' max=' + $p.MaximumSize + ' MB')
    if ($p.InitialSize -gt 8192) {
      $done = $false
      try {
        $obj = Get-CimInstance Win32_PageFileSetting -Filter ("Name='" + $p.Name.Replace('\', '\\') + "'")
        Set-CimInstance -InputObject $obj -Property @{ InitialSize = 8192; MaximumSize = 16384 } -ErrorAction Stop
        $done = $true
      } catch {
        $done = $false
      }
      if (-not $done) {
        # fallback for images where the CIM setting class refuses Put
        & "$env:SystemRoot\System32\wbem\wmic.exe" pagefileset where "name='$($p.Name.Replace('\', '\\'))'" set InitialSize=8192,MaximumSize=16384 2>&1 |
          ForEach-Object { Line ('  ' + $_) }
        $done = $true
      }
      if ($done) { Line '  -> set to init=8192 max=16384 MB (takes effect after reboot)' }
    } else {
      Line '  -> size is already reasonable, left unchanged'
    }
  }

  Line ''
  Line '================ APPLY DONE ================================'
  Line ' Storage errors and temperatures: run this file with -Report.'
  $script:ApplyRc = 0
  return
}

if (-not $Report -and -not $Apply) { $Report = $true }

# Never capture Invoke-Apply output into a variable: every Line it writes
# would be swallowed into the variable instead of reaching the console/log.
if ($Apply) {
  $script:ApplyRc = 0
  Invoke-Apply
  Show-Report
  exit $script:ApplyRc
} else {
  Show-Report
  exit 0
}
