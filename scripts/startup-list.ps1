<#
  Maid Yuzu's list of everything that starts with Windows. READ-ONLY.
  Each item gets an ID so the user can say which ones to switch off.
  "Enabled" uses the same switch as Task Manager > Startup apps.
#>
param([string]$Out)

function Get-State([string]$approvedKey, [string]$name) {
    $v = (Get-ItemProperty -Path $approvedKey -Name $name -ErrorAction SilentlyContinue).$name
    if (-not $v) { return 'Enabled' }
    if ($v[0] % 2 -eq 1 -and $v[0] -ne 1) { 'Disabled' } else { 'Enabled' }   # 02/06 = on, 03/07 = off, 01 = on
}

$items = [Collections.Generic.List[object]]::new()
$runs = @(
    @{ k = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; a = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; s = 'Run key (this user)' },
    @{ k = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; a = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; s = 'Run key (all users)' },
    @{ k = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; a = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32'; s = 'Run key (all users, 32-bit)' }
)
foreach ($r in $runs) {
    if (-not (Test-Path $r.k)) { continue }
    (Get-ItemProperty $r.k).PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object {
        $items.Add([pscustomobject]@{ Type = 'App'; Name = $_.Name; State = (Get-State $r.a $_.Name); Where = $r.s; Command = "$($_.Value)"; ToggleKey = $r.a })
    }
}
$sh = New-Object -ComObject WScript.Shell
foreach ($f in @(
        @{ p = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup"; a = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'; s = 'Startup folder (this user)' },
        @{ p = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Startup"; a = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'; s = 'Startup folder (all users)' })) {
    Get-ChildItem $f.p -Force -ErrorAction SilentlyContinue | Where-Object Name -ne 'desktop.ini' | ForEach-Object {
        $cmd = $_.FullName
        if ($_.Extension -eq '.lnk') { $l = $sh.CreateShortcut($_.FullName); $cmd = "$($l.TargetPath) $($l.Arguments)".Trim() }
        $items.Add([pscustomobject]@{ Type = 'App'; Name = $_.Name; State = (Get-State $f.a $_.Name); Where = $f.s; Command = $cmd; ToggleKey = $f.a })
    }
}
Get-CimInstance Win32_Service | Where-Object { $_.StartMode -eq 'Auto' -and $_.PathName -and $_.PathName -notmatch '\\Windows\\(System32|SysWOW64)\\|\\Windows Defender\\|\\Microsoft\\' } | ForEach-Object {
    $items.Add([pscustomobject]@{ Type = 'Service'; Name = $_.Name; State = "Auto ($($_.State))"; Where = $_.DisplayName; Command = $_.PathName; ToggleKey = '' })
}
Get-ScheduledTask | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.State -ne 'Disabled' -and ($_.Triggers | Where-Object { $_.CimClass.CimClassName -match 'Logon|Boot' }) } | ForEach-Object {
    $act = (($_.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)".Trim() }) -join ' || ')
    $items.Add([pscustomobject]@{ Type = 'Task'; Name = "$($_.TaskPath)$($_.TaskName)"; State = "$($_.State)"; Where = 'Scheduled task (at logon/boot)'; Command = $act; ToggleKey = '' })
}

$i = 0
$rows = $items | ForEach-Object { $i++; $_ | Add-Member -NotePropertyName ID -NotePropertyValue $i -PassThru }
$text = & {
    "######## MAID YUZU'S STARTUP LIST ########"
    "Run at: $(Get-Date)   Items: $($rows.Count)"
    $rows | Select-Object ID, Type, State, Name, Where, Command | Format-Table -AutoSize -Wrap | Out-String -Width 300
    "ToggleKey per App item (for switching it off like Task Manager does):"
    $rows | Where-Object ToggleKey | ForEach-Object { "  #$($_.ID) $($_.Name) -> $($_.ToggleKey)" }
}
if ($Out) { New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Out) | Out-Null; $text | Out-File -FilePath $Out -Encoding utf8 -Width 400; "Report: $Out" } else { $text }
