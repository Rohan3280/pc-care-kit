<#
  Nurse Hana's pulse check. READ-ONLY.

  Measures where CPU time really goes over a window, including processes that
  start and exit inside it. Run it once with Task Manager CLOSED and once with
  it OPEN. Hidden miners often pause while Task Manager is open, so the thing
  to look for is "System busy" being much higher than "Accounted for" only
  while Task Manager is closed.

  Usage:
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\cpu-watch.ps1 -Seconds 40 -Label closed
#>
param(
    [int]$Seconds = 40,
    [string]$Label = 'measure',
    [string]$Out
)

$cores = (Get-CimInstance Win32_ComputerSystem).NumberOfLogicalProcessors

function Get-Key($id, [datetime]$start) { "$id|$($start.ToString('yyyyMMddHHmmss'))" }

function Get-WmiSnap {
    $h = @{}
    foreach ($p in Get-CimInstance Win32_Process) {
        $start = if ($p.CreationDate) { $p.CreationDate } else { [datetime]::MinValue }
        $h[(Get-Key $p.ProcessId $start)] = [pscustomobject]@{
            Id = [int]$p.ProcessId; Name = $p.Name; Cpu = ($p.KernelModeTime + $p.UserModeTime) / 1e7
        }
    }
    $h
}

$report = & {
    $tmOpen = [bool](Get-Process Taskmgr -ErrorAction SilentlyContinue)
    "=== CPU WATCH: $Label ==="
    "Task Manager open during this run: $tmOpen"
    "Logical cores: $cores   Window: $Seconds s   Started: $(Get-Date)"

    $w0 = Get-WmiSnap
    $t0 = Get-Date
    $seen = @{}
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $Seconds) {
        foreach ($p in [Diagnostics.Process]::GetProcesses()) {
            try {
                $st = $p.StartTime
                $seen[(Get-Key $p.Id $st)] = [pscustomobject]@{ Id = $p.Id; Name = "$($p.ProcessName).exe"; Start = $st; Cpu = $p.TotalProcessorTime.TotalSeconds }
            } catch { }
            $p.Dispose()
        }
        Start-Sleep -Milliseconds 150
    }
    $w1 = Get-WmiSnap
    $el = ((Get-Date) - $t0).TotalSeconds

    $idle0 = ($w0.Values | Where-Object Id -eq 0 | Select-Object -First 1).Cpu
    $idle1 = ($w1.Values | Where-Object Id -eq 0 | Select-Object -First 1).Cpu
    $busy = 100 - (($idle1 - $idle0) / $el / $cores * 100)

    $long = @{}; $longSum = 0.0; $perPid = @()
    foreach ($k in $w1.Keys) {
        if ($w1[$k].Id -eq 0 -or -not $w0.ContainsKey($k)) { continue }
        $d = [math]::Max(0, $w1[$k].Cpu - $w0[$k].Cpu)
        $longSum += $d
        $n = $w1[$k].Name; $long[$n] = $long[$n] + $d
        $perPid += [pscustomobject]@{ Id = $w1[$k].Id; Sec = $d }
    }

    $short = @{}; $shortCount = @{}; $shortSum = 0.0
    foreach ($k in $seen.Keys) {
        if ($w0.ContainsKey($k) -and $w1.ContainsKey($k)) { continue }
        $s = $seen[$k]
        if ($w0.ContainsKey($k)) { $d = [math]::Max(0, $s.Cpu - $w0[$k].Cpu) }   # exited during window
        elseif ($s.Start -ge $t0.AddSeconds(-1)) { $d = $s.Cpu }               # born during window
        else { continue }
        $shortSum += $d
        $short[$s.Name] = $short[$s.Name] + $d
        $shortCount[$s.Name] = $shortCount[$s.Name] + 1
    }

    $pct = { param($sec) [math]::Round($sec / $el / $cores * 100, 2) }
    $longPct = & $pct $longSum
    $shortPct = & $pct $shortSum
    "System busy (100 - idle):           $([math]::Round($busy, 2)) %"
    "Long-running processes:             $longPct %"
    "Short-lived processes (start/exit): $shortPct %"
    "UNACCOUNTED (busy - both above):    $([math]::Round($busy - $longPct - $shortPct, 2)) %"
    "  (under ~5 % is normal measurement noise and interrupts)"
    ""
    "--- top long-running (% of whole CPU) ---"
    $long.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Name = $_.Key; Pct = & $pct $_.Value } } |
        Sort-Object Pct -Descending | Select-Object -First 15 | Format-Table -AutoSize | Out-String
    "--- short-lived (started or exited during the window) ---"
    $short.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Name = $_.Key; Instances = $shortCount[$_.Key]; Pct = & $pct $_.Value } } |
        Sort-Object Pct -Descending | Select-Object -First 10 | Format-Table -AutoSize | Out-String
    "--- the 5 busiest individual processes and their command lines ---"
    foreach ($t in ($perPid | Sort-Object Sec -Descending | Select-Object -First 5)) {
        $p = Get-CimInstance Win32_Process -Filter "ProcessId=$($t.Id)" -ErrorAction SilentlyContinue
        if (-not $p) { continue }
        $c = "$($p.CommandLine)"; if ($c.Length -gt 250) { $c = $c.Substring(0, 250) + '...' }
        "[$($p.ProcessId)] $($p.Name)  $(& $pct $t.Sec) %  path=$($p.ExecutablePath)"
        if ($c) { "      $c" }
    }
}

if ($Out) { $report | Out-File -FilePath $Out -Encoding utf8; "Report: $Out" } else { $report }
