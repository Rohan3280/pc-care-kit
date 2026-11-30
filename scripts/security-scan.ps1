<#
  Nurse Hana's full check-up. READ-ONLY: it only looks, never changes anything.
  Run it elevated (through elevate.ps1) so it can see Defender exclusions,
  hidden scheduled tasks and every process.

  Lines starting with [!] are worth a closer look. They are NOT automatically
  bad: many are normal software. The playbook explains how to judge them.
#>
param([string]$Out = "$PSScriptRoot\..\reports\security.txt")
$ErrorActionPreference = 'Continue'

function Get-Signer([string]$path) {
    try {
        $s = Get-AuthenticodeSignature -LiteralPath $path -ErrorAction Stop
        $n = ''
        if ($s.SignerCertificate) { $n = ($s.SignerCertificate.Subject -replace '^CN="?([^,"]+)"?.*$', '$1') }
        [pscustomobject]@{ Status = "$($s.Status)"; Signer = $n }
    } catch { [pscustomobject]@{ Status = 'Error'; Signer = '' } }
}
function Get-ExePath([string]$cmd) {
    if (-not $cmd) { return $null }
    $c = [Environment]::ExpandEnvironmentVariables($cmd.Trim())
    if ($c -match '^"([^"]+)"') { return $matches[1] }
    if ($c -match '^(.+?\.(exe|sys|dll|cmd|bat|vbs|js|ps1))(\s|$)') { return $matches[1] }
    return ($c -split ' ')[0]
}
function Test-IsMicrosoft($sig) { $sig.Status -eq 'Valid' -and $sig.Signer -match '^Microsoft (Windows|Corporation)' }
$suspiciousCmd = 'powershell.*(-enc|-e |encodedcommand|frombase64|downloadstring|iex|invoke-expression|hidden)|mshta|wscript|cscript|regsvr32 .*/i:|rundll32 .*(\\Users\\|\\ProgramData\\|\\Temp\\)|bitsadmin|certutil.*-urlcache|curl .*http|\\AppData\\Local\\Temp\\|\\Users\\Public\\'
$minerWords = 'xmrig|xmr-stak|nbminer|t-rex|lolminer|phoenixminer|gminer|teamredminer|cpuminer|minerd|nanominer|srbminer|ethminer|WinRing0|stratum\+|--donate-level|--coin|moneroocean|nicehash|unmineable'

$report = & {
    "######## NURSE HANA'S CHECK-UP ########"
    "Computer: $env:COMPUTERNAME   Run at: $(Get-Date)"
    "Elevated: " + ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $os = Get-CimInstance Win32_OperatingSystem
    "OS: $($os.Caption) $($os.Version)   Last boot: $($os.LastBootUpTime)"

    # ---------------------------------------------------------------- Defender
    "`n==== 1. ANTIVIRUS (Defender) ===="
    try {
        $st = Get-MpComputerStatus -ErrorAction Stop
        $st | Select-Object AMServiceEnabled, AntivirusEnabled, RealTimeProtectionEnabled, BehaviorMonitorEnabled, IoavProtectionEnabled, IsTamperProtected, AntivirusSignatureLastUpdated, QuickScanEndTime, FullScanEndTime | Format-List | Out-String
        if (-not $st.RealTimeProtectionEnabled) { "[!] Real-time protection is OFF" }
        if (-not $st.IsTamperProtected) { "[!] Tamper protection is OFF" }
        if ($st.AntivirusSignatureLastUpdated -lt (Get-Date).AddDays(-7)) { "[!] Virus definitions are older than 7 days" }
    } catch { "Defender status unavailable: $($_.Exception.Message)" }
    "--- other antivirus registered ---"
    Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue | ForEach-Object { "  $($_.displayName)" }
    "--- exclusions (folders/files/processes Defender will NOT scan) ---"
    try {
        $p = Get-MpPreference -ErrorAction Stop
        foreach ($kind in 'ExclusionPath', 'ExclusionProcess', 'ExclusionExtension', 'ExclusionIpAddress') {
            foreach ($e in @($p.$kind)) {
                if ($e -and $e -notmatch '^N/A') {
                    $exists = if ($kind -eq 'ExclusionPath') { " (exists: $(Test-Path -LiteralPath $e))" } else { '' }
                    "[!] $kind : $e$exists"
                }
            }
        }
        "DisableRealtimeMonitoring=$($p.DisableRealtimeMonitoring)  PUAProtection=$($p.PUAProtection)"
    } catch { "Exclusions unreadable: $($_.Exception.Message)" }
    "--- detection history (last 2 years) ---"
    try {
        Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 1116, 1117, 1118, 1119; StartTime = (Get-Date).AddYears(-2) } -ErrorAction Stop |
            ForEach-Object {
                $m = $_.Message
                $name = [regex]::Match($m, 'Name:\s*(.+)').Groups[1].Value.Trim()
                $path = [regex]::Match($m, 'Path:\s*(.+)').Groups[1].Value.Trim()
                $sev = [regex]::Match($m, 'Severity:\s*(.+)').Groups[1].Value.Trim()
                [pscustomobject]@{ Time = $_.TimeCreated; Id = $_.Id; Name = $name; Severity = $sev; Path = $path }
            } | Sort-Object Time -Descending | Group-Object Name, Path | ForEach-Object {
                $l = $_.Group | Select-Object -First 1
                "[!] $($l.Time.ToString('yyyy-MM-dd')) $($l.Name) [$($l.Severity)] x$($_.Count)  $($l.Path)"
            }
    } catch { "  none recorded" }
    "--- real-time protection switched off (event 5001) / exclusions changed (5007) ---"
    try {
        Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 5001 } -MaxEvents 20 -ErrorAction Stop | ForEach-Object { "  RTP off at $($_.TimeCreated)" }
    } catch { "  none recorded" }
    try {
        Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 5007 } -MaxEvents 500 -ErrorAction Stop |
            Where-Object { $_.Message -match 'Exclusions' } | Select-Object -First 20 |
            ForEach-Object { "  $($_.TimeCreated): " + (($_.Message -split "`n" | Where-Object { $_ -match 'New value' }) -join ' ').Trim() }
    } catch { }

    # ---------------------------------------------------------------- Processes
    "`n==== 2. RUNNING PROGRAMS ===="
    $procs = Get-CimInstance Win32_Process
    "Total processes: $($procs.Count)"
    "--- executables that are NOT validly signed ---"
    $procs | Where-Object ExecutablePath | Select-Object -ExpandProperty ExecutablePath | Sort-Object -Unique | ForEach-Object {
        $s = Get-Signer $_
        if ($s.Status -ne 'Valid') { "[!] $($s.Status): $_" }
    }
    "--- running from user-writable places (AppData, Temp, ProgramData, Public, Downloads) ---"
    $procs | Where-Object { $_.ExecutablePath -match '\\AppData\\|\\Temp\\|\\ProgramData\\|\\Users\\Public\\|\\Downloads\\' } |
        Select-Object -ExpandProperty ExecutablePath | Sort-Object -Unique | ForEach-Object {
            $s = Get-Signer $_; "  [$($s.Status) $($s.Signer)] $_"
        }
    "--- script hosts and their command lines ---"
    $procs | Where-Object { $_.Name -match '^(powershell|pwsh|cmd|wscript|cscript|mshta|rundll32|regsvr32|msbuild|installutil|regasm)\.exe$' -and "$($_.CommandLine)" -notmatch 'CLAUDE_CODE_SHELL|pc-care-kit\\scripts' } | ForEach-Object {
        $c = "$($_.CommandLine)"; if ($c.Length -gt 300) { $c = $c.Substring(0, 300) + '...' }
        $flag = if ($c -match $suspiciousCmd) { '[!]' } else { '   ' }
        "$flag [$($_.ProcessId) parent $($_.ParentProcessId)] $($_.Name): $c"
    }
    "--- miner keywords in any command line ---"
    $hit = $procs | Where-Object { "$($_.Name) $($_.CommandLine)" -match $minerWords }
    if ($hit) { $hit | ForEach-Object { "[!] MINER-LIKE: [$($_.ProcessId)] $($_.Name) $($_.CommandLine)" } } else { "  none" }

    # ---------------------------------------------------------------- Autostart
    "`n==== 3. THINGS THAT START AUTOMATICALLY ===="
    "--- Run / RunOnce registry keys ---"
    foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce') {
        if (Test-Path $k) {
            (Get-ItemProperty $k).PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object {
                $exe = Get-ExePath $_.Value
                $sig = if ($exe -and (Test-Path -LiteralPath $exe)) { Get-Signer $exe } else { [pscustomobject]@{ Status = 'MISSING'; Signer = '' } }
                $flag = if ($sig.Status -ne 'Valid' -or "$($_.Value)" -match $suspiciousCmd) { '[!]' } else { '   ' }
                "$flag $($k -replace 'SOFTWARE\\(WOW6432Node\\)?Microsoft\\Windows\\CurrentVersion\\','') | $($_.Name) = $($_.Value)  [$($sig.Status) $($sig.Signer)]"
            }
        }
    }
    "--- startup folders ---"
    $sh = New-Object -ComObject WScript.Shell
    foreach ($f in "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup", "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Startup") {
        Get-ChildItem $f -Force -ErrorAction SilentlyContinue | Where-Object Name -ne 'desktop.ini' | ForEach-Object {
            $t = ''
            if ($_.Extension -eq '.lnk') { $l = $sh.CreateShortcut($_.FullName); $t = "-> $($l.TargetPath) $($l.Arguments)" }
            $flag = if ($_.Extension -notin '.lnk' -or $t -match $suspiciousCmd) { '[!]' } else { '   ' }
            "$flag $($_.FullName) $t"
        }
    }
    "--- Winlogon / IFEO / AppInit hijack points ---"
    $wl = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    "  Shell=$($wl.Shell)   Userinit=$($wl.Userinit)"
    if ($wl.Shell -ne 'explorer.exe' -or $wl.Userinit -notmatch '^C:\\Windows\\system32\\userinit\.exe,?$') { "[!] Winlogon Shell/Userinit is not the Windows default" }
    Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options' -ErrorAction SilentlyContinue | ForEach-Object {
        $d = (Get-ItemProperty -Path $_.PSPath -Name Debugger -ErrorAction SilentlyContinue).Debugger
        if ($d) { "[!] IFEO debugger: $($_.PSChildName) -> $d" }
    }
    $ai = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Windows').AppInit_DLLs
    if ($ai) { "[!] AppInit_DLLs = $ai" } else { "  AppInit_DLLs empty (good)" }
    "--- WMI event subscriptions (a favourite hiding place for miners) ---"
    try {
        $cons = Get-CimInstance -Namespace root/subscription -ClassName __EventConsumer -ErrorAction Stop
        foreach ($c in $cons) {
            $flag = if ($c.Name -eq 'SCM Event Log Consumer') { '   ' } else { '[!]' }
            "$flag consumer: $($c.Name)  $($c.CommandLineTemplate) $($c.ScriptText)"
        }
        if (-not $cons) { "  none" }
    } catch { "  unreadable: $($_.Exception.Message)" }

    "`n==== 4. SCHEDULED TASKS ===="
    $tasks = Get-ScheduledTask
    "Total tasks: $($tasks.Count)"
    "--- non-Microsoft tasks ---"
    $tasks | Where-Object { $_.TaskPath -notlike '\Microsoft\*' } | ForEach-Object {
        $act = (($_.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)".Trim() }) -join ' || ')
        $exe = Get-ExePath (($_.Actions | Select-Object -First 1).Execute)
        $sig = if ($exe -and (Test-Path -LiteralPath $exe)) { Get-Signer $exe } elseif ($exe) { [pscustomobject]@{ Status = 'MISSING'; Signer = '' } } else { [pscustomobject]@{ Status = 'COM'; Signer = '' } }
        $flag = if ($sig.Status -notin 'Valid', 'COM' -or $act -match $suspiciousCmd) { '[!]' } else { '   ' }
        "$flag $($_.TaskPath)$($_.TaskName) [$($_.State), runs as $($_.Principal.UserId)] -> $act  [$($sig.Status) $($sig.Signer)]"
    }
    "--- tasks hiding under \Microsoft\ that run scripts or user-folder programs ---"
    $tasks | Where-Object { $_.TaskPath -like '\Microsoft\*' } | ForEach-Object {
        $act = (($_.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)".Trim() }) -join ' || ')
        if ($act -match $suspiciousCmd -or $act -match '\\Users\\|\\ProgramData\\(?!Microsoft\\Windows Defender)') { "[!] $($_.TaskPath)$($_.TaskName) -> $act" }
    }

    "`n==== 5. SERVICES AND DRIVERS ===="
    "--- running or auto-start services not signed by Microsoft ---"
    Get-CimInstance Win32_Service | Where-Object { $_.State -eq 'Running' -or $_.StartMode -eq 'Auto' } | ForEach-Object {
        $exe = Get-ExePath $_.PathName
        if ($exe -and $exe -notmatch '\\svchost\.exe$') {
            $sig = if (Test-Path -LiteralPath $exe) { Get-Signer $exe } else { [pscustomobject]@{ Status = 'MISSING'; Signer = '' } }
            if (-not (Test-IsMicrosoft $sig)) {
                $flag = if ($sig.Status -ne 'Valid' -or $exe -match '\\AppData\\|\\Temp\\|\\Users\\Public\\') { '[!]' } else { '   ' }
                "$flag $($_.Name) ($($_.DisplayName)) [$($_.State)/$($_.StartMode)] [$($sig.Status) $($sig.Signer)] $exe"
            }
        }
    }
    "--- svchost services whose DLL lives outside System32 ---"
    Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services' | ForEach-Object {
        $dll = (Get-ItemProperty -Path (Join-Path $_.PSPath 'Parameters') -Name ServiceDll -ErrorAction SilentlyContinue).ServiceDll
        if ($dll) {
            $d = [Environment]::ExpandEnvironmentVariables($dll)
            if ($d -notmatch '^[A-Za-z]:\\Windows\\(System32|SysWOW64)\\') { $s = Get-Signer $d; "[!] $($_.PSChildName) -> $d [$($s.Status) $($s.Signer)]" }
        }
    }
    "--- running kernel drivers not signed by Microsoft Windows ---"
    Get-CimInstance Win32_SystemDriver | Where-Object State -eq 'Running' | ForEach-Object {
        $exe = $_.PathName -replace '^\\\?\?\\', ''
        if ($exe) {
            $sig = if (Test-Path -LiteralPath $exe) { Get-Signer $exe } else { [pscustomobject]@{ Status = 'MISSING'; Signer = '' } }
            if ($sig.Signer -notmatch '^Microsoft Windows') {
                $flag = if ($sig.Status -ne 'Valid' -or $_.Name -match 'WinRing0') { '[!]' } else { '   ' }
                "$flag $($_.Name) [$($sig.Status) $($sig.Signer)] $exe"
            }
        }
    }

    "`n==== 6. NETWORK ===="
    $pmap = @{}; Get-Process | ForEach-Object { $pmap[[int]$_.Id] = $_ }
    "--- established outbound connections by program ---"
    Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue |
        Where-Object { $_.RemoteAddress -notmatch '^(127\.|::1$|0\.0\.0\.0|::$)' } | ForEach-Object {
            $p = $pmap[[int]$_.OwningProcess]
            $flag = if ($_.RemotePort -in 3333, 4444, 5555, 7777, 8888, 9999, 14444, 14433, 45700, 10128, 10343) { '[!] (common mining-pool port)' } else { '' }
            [pscustomobject]@{ Program = $p.Name; PID = $_.OwningProcess; Remote = "$($_.RemoteAddress):$($_.RemotePort)"; Note = $flag; Path = $p.Path }
        } | Sort-Object Program, Remote -Unique | Format-Table -AutoSize -Wrap | Out-String -Width 250
    "--- listening on all interfaces (reachable from the network) ---"
    Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object { $_.LocalAddress -in '0.0.0.0', '::' } | ForEach-Object {
        "  port $($_.LocalPort)  $($pmap[[int]$_.OwningProcess].Name)"
    } | Sort-Object -Unique
    "--- proxy settings ---"
    $is = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    "  ProxyEnable=$($is.ProxyEnable) ProxyServer=$($is.ProxyServer) AutoConfigURL=$($is.AutoConfigURL)"
    if ($is.ProxyEnable -eq 1 -or $is.AutoConfigURL) { "[!] A proxy is configured. Make sure the user set it on purpose" }
    "  WinHTTP: " + ((netsh winhttp show proxy) -join ' ').Trim()
    "--- hosts file entries ---"
    $hosts = Get-Content "$env:SystemRoot\System32\drivers\etc\hosts" -ErrorAction SilentlyContinue | Where-Object { $_ -and $_ -notmatch '^\s*#' }
    if ($hosts) { $hosts | ForEach-Object { if ($_ -match 'microsoft|windowsupdate|defender|avast|kaspersky|eset|malwarebytes|bitdefender|norton|mcafee|virustotal') { "[!] $_  (blocks a security/update site)" } else { "  $_" } } } else { "  (no entries)" }
    "--- DNS cache: mining pools / tunnels ---"
    $dns = Get-DnsClientCache -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Entry -Unique
    $dh = $dns | Where-Object { $_ -match 'xmr|monero|nanopool|2miners|f2pool|hashvault|supportxmr|moneroocean|unmineable|herominers|kryptex|nicehash|ethermine|flypool|minergate|c3pool|zpool|prohashing|coinhive|\.onion|ngrok|duckdns|no-ip\.|portmap|pastebin|transfer\.sh' }
    if ($dh) { $dh | ForEach-Object { "[!] $_" } } else { "  no matches ($(@($dns).Count) cached names checked)" }

    "`n==== 7. REMOTE ACCESS AND ACCOUNTS ===="
    $ra = 'AnyDesk|TeamViewer|RustDesk|UltraViewer|Splashtop|ScreenConnect|ConnectWise|LogMeIn|RemotePC|Ammyy|RemoteUtilities|Radmin|NetSupport|Atera|DWAgent|Supremo|TightVNC|UltraVNC|RealVNC|winvnc|AeroAdmin|Parsec|chrome remote desktop|remoting_host'
    "--- remote-access apps installed or running ---"
    $found = @()
    $procs | Where-Object { $_.Name -match $ra -or $_.ExecutablePath -match $ra } | ForEach-Object { $found += "running: $($_.Name) $($_.ExecutablePath)" }
    Get-CimInstance Win32_Service | Where-Object { $_.Name -match $ra -or $_.PathName -match $ra } | ForEach-Object { $found += "service: $($_.Name) [$($_.State)/$($_.StartMode)] $($_.PathName)" }
    foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall') {
        Get-ChildItem $k -ErrorAction SilentlyContinue | ForEach-Object { $n = (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).DisplayName; if ($n -match $ra) { $found += "installed: $n" } }
    }
    if ($found) { $found | Sort-Object -Unique | ForEach-Object { "[!] $_" } } else { "  none found" }
    foreach ($t in "$env:ProgramData\AnyDesk\connection_trace.txt", "$env:APPDATA\AnyDesk\connection_trace.txt") {
        if (Test-Path $t) { "--- AnyDesk connection log $t (last 15; 'Incoming' = someone connected IN) ---"; Get-Content $t -Tail 15 -Encoding Unicode -ErrorAction SilentlyContinue | Where-Object { $_.Trim() } | ForEach-Object { "  $($_ -replace '\s{2,}', '  ')" } }
    }
    "--- local accounts ---"
    Get-LocalUser | Select-Object Name, Enabled, LastLogon | Format-Table -AutoSize | Out-String
    "Administrators group: " + ((Get-LocalGroupMember Administrators -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name) -join ', ')
    $rdp = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -ErrorAction SilentlyContinue).fDenyTSConnections
    "Remote Desktop: " + $(if ($rdp -eq 0) { '[!] ENABLED' } else { 'disabled' })

    "`n==== 8. FILES IN HIDING SPOTS ===="
    $roots = @(@{ p = $env:APPDATA; d = 2 }, @{ p = $env:LOCALAPPDATA; d = 1 }, @{ p = $env:TEMP; d = 1 }, @{ p = $env:ProgramData; d = 2 }, @{ p = "$env:SystemDrive\Users\Public"; d = 3 }, @{ p = $env:USERPROFILE; d = 0 }, @{ p = "$env:SystemRoot\Temp"; d = 1 })
    "--- known miner file names ---"
    $mf = foreach ($r in $roots) { Get-ChildItem -LiteralPath $r.p -Recurse -Depth ($r.d + 1) -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $minerWords } }
    if ($mf) { $mf | ForEach-Object { "[!] $($_.FullName)  $($_.Length) bytes  $($_.CreationTime)" } } else { "  none" }
    "--- unsigned .exe/.scr created in the last 120 days ---"
    $cut = (Get-Date).AddDays(-120)
    foreach ($r in $roots) {
        Get-ChildItem -LiteralPath $r.p -Recurse -Depth $r.d -File -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -in '.exe', '.scr', '.com' -and $_.CreationTime -gt $cut -and $_.FullName -notmatch '\\WindowsApps\\|\\Package Cache\\' } | ForEach-Object {
                $s = Get-Signer $_.FullName
                if ($s.Status -ne 'Valid') { "  [$($s.Status)] $($_.CreationTime.ToString('yyyy-MM-dd'))  $([math]::Round($_.Length/1MB,1)) MB  $($_.FullName)" }
            }
    }

    "`n==== 9. GPU (miners also use the graphics card) ===="
    if (Get-Command nvidia-smi -ErrorAction SilentlyContinue) {
        nvidia-smi --query-gpu=name,utilization.gpu,memory.used,temperature.gpu --format=csv
        nvidia-smi --query-compute-apps=pid,process_name,used_memory --format=csv
    } else {
        try {
            $g = Get-Counter '\GPU Engine(*engtype_3D)\Utilization Percentage' -ErrorAction Stop
            "3D engine use right now: $([math]::Round(($g.CounterSamples | Measure-Object CookedValue -Sum).Sum,1)) %"
        } catch { "  GPU usage counter unavailable" }
    }

    "`n######## END OF CHECK-UP ########"
}

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Out) | Out-Null
$report | Out-File -FilePath $Out -Encoding utf8 -Width 400
