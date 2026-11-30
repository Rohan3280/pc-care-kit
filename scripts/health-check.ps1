<#
  Nurse Hana's vitals. READ-ONLY. Run elevated (through elevate.ps1) for full
  disk-health and event-log details.
  Covers: battery wear, disk health, temperatures and throttling, memory,
  crashes and unexpected shutdowns, hardware errors, broken drivers, updates.
#>
param([string]$Out = "$PSScriptRoot\..\reports\health.txt")
$ErrorActionPreference = 'Continue'
$work = Join-Path $env:TEMP ('pccare_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $work | Out-Null

$report = & {
    "######## NURSE HANA'S VITALS ########"
    "Run at: $(Get-Date)"
    $cs = Get-CimInstance Win32_ComputerSystem
    $os = Get-CimInstance Win32_OperatingSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    "Machine: $($cs.Manufacturer) $($cs.Model)"
    "CPU: $($cpu.Name.Trim())  ($($cpu.NumberOfCores) cores / $($cpu.NumberOfLogicalProcessors) threads)"
    "RAM: $([math]::Round($cs.TotalPhysicalMemory/1GB,1)) GB   free now: $([math]::Round($os.FreePhysicalMemory/1MB,1)) GB"
    "OS: $($os.Caption) build $($os.BuildNumber)   uptime: $([math]::Round(((Get-Date) - $os.LastBootUpTime).TotalHours,1)) h"

    "`n==== 1. BATTERY ===="
    $bat = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue
    if (-not $bat) { "  No battery (desktop PC)" } else {
        "  Charge now: $($bat.EstimatedChargeRemaining) %"
        $xml = Join-Path $work 'battery.xml'
        powercfg /batteryreport /xml /output "$xml" 2>$null | Out-Null
        if (Test-Path $xml) {
            [xml]$b = Get-Content $xml
            $ns = New-Object Xml.XmlNamespaceManager($b.NameTable); $ns.AddNamespace('b', 'http://schemas.microsoft.com/battery/2012')
            foreach ($node in $b.SelectNodes('//b:Batteries/b:Battery', $ns)) {
                $design = [double]$node.DesignCapacity; $full = [double]$node.FullChargeCapacity
                $health = if ($design -gt 0) { [math]::Round($full / $design * 100, 1) } else { 0 }
                "  Battery: $($node.Manufacturer) $($node.Id)"
                "  Design capacity: $design mWh   Full charge now: $full mWh   => health $health %"
                "  Charge cycles: $($node.CycleCount)"
                if ($health -lt 60) { "[!] Battery has lost over 40 % of its capacity. Consider replacing it" }
                elseif ($health -lt 80) { "[!] Battery is worn (below 80 %). Normal for an older laptop" }
            }
        } else { "  Battery report unavailable" }
    }

    "`n==== 2. DISKS ===="
    Get-PhysicalDisk | ForEach-Object {
        $d = $_
        "  $($d.FriendlyName)  [$($d.MediaType), $($d.BusType)]  $([math]::Round($d.Size/1GB)) GB  health=$($d.HealthStatus)  status=$($d.OperationalStatus)"
        if ($d.HealthStatus -ne 'Healthy') { "[!] Disk reports $($d.HealthStatus). Back up important files now" }
        try {
            $r = $d | Get-StorageReliabilityCounter -ErrorAction Stop
            "     wear=$($r.Wear)%  temp=$($r.Temperature)C (max $($r.TemperatureMax)C)  power-on=$($r.PowerOnHours)h  read-errors=$($r.ReadErrorsUncorrected)  write-errors=$($r.WriteErrorsUncorrected)"
            if ($r.Wear -ge 80) { "[!] SSD wear is $($r.Wear) %. It is near the end of its rated life" }
            if ($r.ReadErrorsUncorrected -gt 0 -or $r.WriteErrorsUncorrected -gt 0) { "[!] Uncorrected disk errors recorded" }
        } catch { "     (reliability counters need admin or are not supported)" }
    }
    "--- free space ---"
    Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.Size -gt 0 } | ForEach-Object {
        $pct = [math]::Round($_.SizeRemaining / $_.Size * 100, 1)
        "  $($_.DriveLetter): $([math]::Round($_.SizeRemaining/1GB,1)) GB free of $([math]::Round($_.Size/1GB,1)) GB ($pct %)"
        if ($pct -lt 10) { "[!] Drive $($_.DriveLetter): is under 10 % free. Windows slows down and updates can fail" }
    }

    "`n==== 3. TEMPERATURE AND THROTTLING ===="
    try {
        $tz = Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop
        foreach ($z in $tz) { "  $($z.InstanceName): $([math]::Round($z.CurrentTemperature / 10 - 273.15, 1)) C" }
    } catch { "  Windows doesn't expose CPU temperature on this machine. Use the maker's app (e.g. Armoury Crate, Vantage, PredatorSense) or HWiNFO to see it" }
    try {
        $pi = Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -Filter "Name='_Total'" -ErrorAction Stop
        "  CPU speed right now: $($pi.PercentProcessorPerformance) % of base   load: $($pi.PercentProcessorTime) %"
        "  Hitting a power/thermal limit: $($pi.PercentofMaximumFrequency) % of max frequency allowed"
        if ($pi.PercentofMaximumFrequency -lt 80) { "[!] CPU is being held below 80 % of its max speed (heat, power plan or battery saver)" }
    } catch { "  Processor performance counters unavailable" }
    "  Power plan: " + ((powercfg /getactivescheme) -replace '^.*\((.*)\).*$', '$1')
    "--- thermal events in the last 30 days ---"
    try {
        $th = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Processor-Power'; Id = 37; StartTime = (Get-Date).AddDays(-30) } -ErrorAction Stop
        $flag = if ($th.Count -gt 50) { '[!]' } else { '  ' }
        "$flag Firmware limited the CPU speed $($th.Count) times (heat, dust, or power limits; some is normal on laptops, especially on battery). Last: $($th[0].TimeCreated)"
    } catch { "  none" }

    "`n==== 4. CRASHES, FREEZES AND HARDWARE ERRORS (last 60 days) ===="
    $since = (Get-Date).AddDays(-60)
    $checks = @(
        @{ n = 'Blue screens (BugCheck 1001)'; f = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $since } },
        @{ n = 'Lost power / hard reset (Kernel-Power 41)'; f = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since } },
        @{ n = 'Unexpected shutdowns (6008)'; f = @{ LogName = 'System'; Id = 6008; StartTime = $since } },
        @{ n = 'Hardware errors (WHEA)'; f = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $since } },
        @{ n = 'Disk errors (disk/ntfs/storport)'; f = @{ LogName = 'System'; ProviderName = 'disk', 'Ntfs', 'storahci', 'stornvme', 'storport'; Level = 1, 2; StartTime = $since } },
        @{ n = 'App crashes (1000)'; f = @{ LogName = 'Application'; Id = 1000; StartTime = $since } }
    )
    foreach ($c in $checks) {
        try {
            $e = Get-WinEvent -FilterHashtable $c.f -ErrorAction Stop
            "[!] $($c.n): $($e.Count)  (latest $($e[0].TimeCreated))"
            if ($c.n -like 'App crashes*') {
                $e | ForEach-Object { [regex]::Match($_.Message, 'Faulting application name: ([^,]+)').Groups[1].Value } |
                    Where-Object { $_ } | Group-Object | Sort-Object Count -Descending | Select-Object -First 5 | ForEach-Object { "     $($_.Count) x $($_.Name)" }
            }
        } catch { "  $($c.n): 0" }
    }
    $mem = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-MemoryDiagnostics-Results' } -MaxEvents 1 -ErrorAction SilentlyContinue
    if ($mem) { "  Last memory test: $($mem.TimeCreated): $(($mem.Message -split "`n")[0])" }

    "`n==== 5. DRIVERS AND DEVICES ===="
    $bad = Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -ne 0 -and $_.ConfigManagerErrorCode -ne 22 }
    if ($bad) { $bad | ForEach-Object { "[!] $($_.Name)  (error code $($_.ConfigManagerErrorCode))" } } else { "  All devices working" }
    $gpu = Get-CimInstance Win32_VideoController
    foreach ($g in $gpu) { "  GPU: $($g.Name)  driver $($g.DriverVersion) from $(if ($g.DriverDate) { $g.DriverDate.ToString('yyyy-MM-dd') })" ; if ($g.DriverDate -and $g.DriverDate -lt (Get-Date).AddYears(-1)) { "[!] Graphics driver is over a year old" } }

    "`n==== 6. WINDOWS UPDATE ===="
    $hf = Get-HotFix -ErrorAction SilentlyContinue | Where-Object InstalledOn | Sort-Object InstalledOn -Descending | Select-Object -First 1
    if ($hf) { "  Last update installed: $($hf.HotFixID) on $($hf.InstalledOn.ToString('yyyy-MM-dd'))"; if ($hf.InstalledOn -lt (Get-Date).AddDays(-45)) { "[!] No Windows update in over 45 days" } }
    $pending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
    "  Restart pending for updates: $pending"
    if ($pending) { "[!] Restart the PC to finish installing updates" }
    $wu = Get-Service wuauserv -ErrorAction SilentlyContinue
    "  Windows Update service start type: $($wu.StartType)"
    if ($wu.StartType -eq 'Disabled') { "[!] Windows Update is disabled (common after cracked software or 'debloat' tools)" }

    "`n==== 7. STARTUP LOAD ===="
    try {
        $boot = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 5 -ErrorAction Stop
        $boot | ForEach-Object { "  Boot on $($_.TimeCreated.ToString('yyyy-MM-dd')): $([math]::Round(([xml]$_.ToXml()).Event.EventData.Data[1].'#text' / 1000)) s" }
    } catch { "  Boot timing log unavailable" }

    "`n######## END OF VITALS ########"
}

Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Out) | Out-Null
$report | Out-File -FilePath $Out -Encoding utf8 -Width 400
