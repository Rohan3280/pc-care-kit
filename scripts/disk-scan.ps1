<#
  Maid Yuzu's room inspection. READ-ONLY: it measures, it never deletes.
  Run elevated (through elevate.ps1) so protected folders are counted too.
  Can take 5-20 minutes on a big, full drive.

  Finds: biggest folders, biggest single files, leftover game folders and
  "stuck" uninstall entries, caches that are safe to clear, pirated-game
  leftovers, and system space (hibernation, page file, Windows.old).
#>
param(
    [string]$Out = "$PSScriptRoot\..\reports\disk.txt",
    [string]$Drive = $env:SystemDrive,
    [int]$Depth = 6,
    [long]$BigFileGB = 2
)
$ErrorActionPreference = 'Continue'

Add-Type -TypeDefinition @'
using System; using System.IO; using System.Collections.Generic;
public static class YuzuWalker {
    public static Dictionary<string,long> Sizes = new Dictionary<string,long>(StringComparer.OrdinalIgnoreCase);
    public static List<KeyValuePair<string,long>> BigFiles = new List<KeyValuePair<string,long>>();
    public static int MaxDepth = 6; public static long BigFile = 2L << 30;
    public static long Walk(string path, int depth) {
        long total = 0; FileSystemInfo[] es;
        try { es = new DirectoryInfo(path).GetFileSystemInfos(); } catch { es = new FileSystemInfo[0]; }
        foreach (FileSystemInfo e in es) {
            try {
                if ((e.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                if ((e.Attributes & FileAttributes.Directory) != 0) total += Walk(e.FullName, depth + 1);
                else { long l = ((FileInfo)e).Length; total += l; if (l >= BigFile) BigFiles.Add(new KeyValuePair<string,long>(e.FullName, l)); }
            } catch { }
        }
        if (depth <= MaxDepth) Sizes[path.TrimEnd('\\')] = total;
        return total;
    }
}
'@

function GB($b) { '{0,7:N1} GB' -f ($b / 1GB) }
function Get-Size([string]$p) {
    $k = $p.TrimEnd('\')
    if ([YuzuWalker]::Sizes.ContainsKey($k)) { return [YuzuWalker]::Sizes[$k] }
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    $s = (Get-ChildItem -LiteralPath $p -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    if ($null -eq $s) { 0 } else { $s }
}
function Show-Children([string]$parent, [long]$min, [int]$top = 15) {
    $pk = $parent.TrimEnd('\'); $pd = ($pk -split '\\').Count
    [YuzuWalker]::Sizes.GetEnumerator() | Where-Object { $_.Key -like "$pk\*" -and ($_.Key -split '\\').Count -eq $pd + 1 -and $_.Value -ge $min } |
        Sort-Object Value -Descending | Select-Object -First $top | ForEach-Object { "  $(GB $_.Value)  $($_.Key)" }
}

[YuzuWalker]::MaxDepth = $Depth
[YuzuWalker]::BigFile = $BigFileGB * 1GB
$t0 = Get-Date
$root = "$($Drive.TrimEnd('\'))\"
[void][YuzuWalker]::Walk($root, 0)
$UP = $env:USERPROFILE; $LA = $env:LOCALAPPDATA; $RA = $env:APPDATA

$report = & {
    "######## MAID YUZU'S ROOM INSPECTION ########"
    $v = Get-Volume -DriveLetter $Drive.TrimEnd(':\')
    "Drive $Drive  size $(GB $v.Size)  used $(GB ($v.Size - $v.SizeRemaining))  free $(GB $v.SizeRemaining)"
    "Scan took $([math]::Round(((Get-Date) - $t0).TotalMinutes,1)) min   Run at: $(Get-Date)"

    "`n==== 1. BIGGEST FOLDERS ===="
    "--- top level ---"; Show-Children $root 1GB 25
    foreach ($d in @($UP, "$UP\AppData", $LA, $RA, "$UP\Downloads", "$UP\Documents", "$UP\Desktop", "$UP\Videos", "$UP\Pictures", "$UP\OneDrive", 'C:\Program Files', 'C:\Program Files (x86)', 'C:\ProgramData', 'C:\Games', "$LA\Packages")) {
        $s = Get-Size $d
        if ($s -ge 3GB) { "--- $d ($((GB $s).Trim())) ---"; Show-Children $d 1GB 12 }
    }

    "`n==== 2. BIGGEST SINGLE FILES (>= $BigFileGB GB) ===="
    [YuzuWalker]::BigFiles | Sort-Object Value -Descending | Select-Object -First 40 | ForEach-Object {
        $f = Get-Item -LiteralPath $_.Key -Force -ErrorAction SilentlyContinue
        "  $(GB $_.Value)  $(if ($f) { $f.LastWriteTime.ToString('yyyy-MM-dd') })  $($_.Key)"
    }

    "`n==== 3. LEFTOVERS: stuck uninstall entries (files gone, entry still listed) ===="
    $n = 0
    foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall') {
        Get-ChildItem $k -ErrorAction SilentlyContinue | ForEach-Object {
            $p = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
            if (-not $p.DisplayName -or $p.SystemComponent) { return }
            $loc = "$($p.InstallLocation)".Trim('"')
            $ux = "$($p.UninstallString)"
            $uxe = if ($ux -match '^"([^"]+)"') { $matches[1] } elseif ($ux -match '^(.+?\.exe)') { $matches[1] } else { '' }
            $locGone = $loc -and -not (Test-Path -LiteralPath $loc)
            $uxGone = $uxe -and $uxe -notmatch 'msiexec' -and -not (Test-Path -LiteralPath $uxe)
            if ($locGone -or $uxGone) {
                $n++
                "[!] $($p.DisplayName)  (listed size $([math]::Round([double]$p.EstimatedSize/1MB,1)) GB, takes NO real space)"
                "     folder: $loc (gone: $locGone)   uninstaller: $uxe (gone: $uxGone)"
                "     registry: $($_.Name)"
            }
        }
    }
    if ($n -eq 0) { "  none" }

    "`n==== 4. LEFTOVERS: game folders no launcher knows about ===="
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    if (-not $steam) { $steam = 'C:\Program Files (x86)\Steam' }
    $libs = @($steam -replace '/', '\')
    $vdf = Join-Path $libs[0] 'steamapps\libraryfolders.vdf'
    if (Test-Path $vdf) { $libs += (Select-String -Path $vdf -Pattern '"path"\s+"([^"]+)"' | ForEach-Object { $_.Matches[0].Groups[1].Value -replace '\\\\', '\' }) }
    foreach ($lib in ($libs | Sort-Object -Unique)) {
        $sa = Join-Path $lib 'steamapps'; if (-not (Test-Path $sa)) { continue }
        $known = Get-ChildItem $sa -Filter 'appmanifest_*.acf' -ErrorAction SilentlyContinue | ForEach-Object { [regex]::Match((Get-Content $_.FullName -Raw), '"installdir"\s+"([^"]+)"').Groups[1].Value }
        "--- Steam library $lib ---"
        Get-ChildItem (Join-Path $sa 'common') -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            $s = Get-Size $_.FullName
            if ($known -notcontains $_.Name) { "[!] NOT A STEAM INSTALL: $(GB $s)  $($_.FullName)  (created $($_.CreationTime.ToString('yyyy-MM-dd')))" }
            else { "      steam game: $(GB $s)  $($_.Name)" }
        }
    }
    "--- pirated/cracked-game markers (steam_emu, fitgirl, dodi, online-fix, codex...) ---"
    $searchRoots = @('C:\Games', "$UP\Downloads", "$UP\Desktop", "$UP\Documents", 'C:\Program Files (x86)\Steam\steamapps\common', 'C:\Program Files', 'C:\Program Files (x86)', 'D:\', 'E:\') | Where-Object { Test-Path $_ }
    $marks = foreach ($r in $searchRoots) {
        Get-ChildItem -LiteralPath $r -Recurse -Depth 3 -Force -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^(steam_emu\.ini|steam_api(64)?\.(rne|cdx)|fitgirl.*\.md5|dodi.*|OnlineFix.*\.(ini|dll)|codex\.ini|ColdClientLoader\.ini|EMPRESS.*|cream_api\.ini|SmartSteamEmu\.ini|3dmgame\.dll)$' } |
            ForEach-Object { $_.DirectoryName }
    }
    if ($marks) {
        $marks | ForEach-Object { $d = $_; while ((Split-Path $d -Parent) -and (Split-Path (Split-Path $d -Parent) -Leaf) -notmatch '^(common|Games|Downloads|Desktop|Documents|Program Files.*)$' -and (Split-Path $d -Parent).Length -gt 3) { $d = Split-Path $d -Parent }; $d } |
            Sort-Object -Unique | ForEach-Object { "[!] $(GB (Get-Size $_))  $_" }
    } else { "  none" }
    "--- repack / installer folders in Downloads ---"
    Get-ChildItem "$UP\Downloads" -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'repack|fitgirl|dodi|elamigos|kaos|crack|setup|installer' } | ForEach-Object { "  $(GB (Get-Size $_.FullName))  $($_.FullName)" }

    "`n==== 5. CACHES (safe to clear; tools re-download what they need) ===="
    $caches = @(
        @{ n = 'Windows Temp (this user)'; p = $env:TEMP; how = 'delete contents (skip files in use)' },
        @{ n = 'Windows Temp (system)'; p = "$env:SystemRoot\Temp"; how = 'delete contents (skip files in use)' },
        @{ n = 'Windows Update downloads'; p = "$env:SystemRoot\SoftwareDistribution\Download"; how = 'stop wuauserv, delete contents, start wuauserv' },
        @{ n = 'Delivery Optimization cache'; p = "$env:SystemRoot\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache"; how = 'Delete-DeliveryOptimizationCache -Force' },
        @{ n = 'Crash dumps'; p = "$LA\CrashDumps"; how = 'delete contents' },
        @{ n = 'Windows error reports'; p = "$env:ProgramData\Microsoft\Windows\WER"; how = 'delete ReportArchive/ReportQueue contents' },
        @{ n = 'Memory dump'; p = "$env:SystemRoot\MEMORY.DMP"; how = 'delete file' },
        @{ n = 'Minidumps'; p = "$env:SystemRoot\Minidump"; how = 'delete contents' },
        @{ n = 'OneDrive logs'; p = "$LA\Microsoft\OneDrive\logs"; how = 'delete contents' },
        @{ n = 'pip cache'; p = "$LA\pip\cache"; how = 'pip cache purge' },
        @{ n = 'uv cache'; p = "$LA\uv\cache"; how = 'uv cache clean' },
        @{ n = 'conda pkgs (user)'; p = "$UP\.conda\pkgs"; how = 'conda clean --all -y' },
        @{ n = 'miniconda pkgs'; p = "$UP\miniconda3\pkgs"; how = 'conda clean --all -y' },
        @{ n = 'anaconda pkgs'; p = "$UP\anaconda3\pkgs"; how = 'conda clean --all -y' },
        @{ n = 'npm cache'; p = "$LA\npm-cache"; how = 'npm cache clean --force' },
        @{ n = 'yarn cache'; p = "$LA\Yarn\Cache"; how = 'yarn cache clean' },
        @{ n = 'pnpm store'; p = "$LA\pnpm\store"; how = 'pnpm store prune' },
        @{ n = 'Gradle caches'; p = "$UP\.gradle\caches"; how = 'gradle --stop, then delete folder (next Android build re-downloads)' },
        @{ n = 'Maven repository'; p = "$UP\.m2\repository"; how = 'delete folder (re-downloads)' },
        @{ n = 'NuGet packages'; p = "$UP\.nuget\packages"; how = 'dotnet nuget locals all --clear' },
        @{ n = 'Go module cache'; p = "$UP\go\pkg\mod"; how = 'go clean -modcache' },
        @{ n = 'Cargo registry'; p = "$UP\.cargo\registry"; how = 'delete folder (re-downloads)' },
        @{ n = 'Chrome caches (all profiles)'; p = "$LA\Google\Chrome\User Data"; how = 'close Chrome, delete each profile''s Cache, Code Cache, GPUCache (NOT the profile)'; sub = 'Cache|Code Cache|GPUCache|Service Worker\\CacheStorage' },
        @{ n = 'Edge caches (all profiles)'; p = "$LA\Microsoft\Edge\User Data"; how = 'close Edge, delete each profile''s Cache, Code Cache, GPUCache'; sub = 'Cache|Code Cache|GPUCache|Service Worker\\CacheStorage' },
        @{ n = 'Discord cache'; p = "$RA\discord\Cache"; how = 'close Discord, delete contents' },
        @{ n = 'Spotify cache'; p = "$LA\Spotify\Storage"; how = 'delete contents' },
        @{ n = 'Steam shader cache'; p = 'C:\Program Files (x86)\Steam\steamapps\shadercache'; how = 'delete contents (games rebuild shaders)' },
        @{ n = 'NVIDIA shader cache'; p = "$LA\NVIDIA\DXCache"; how = 'delete contents' },
        @{ n = 'DirectX shader cache'; p = "$LA\D3DSCache"; how = 'delete contents' },
        @{ n = 'VS Code cached installers'; p = "$RA\Code\CachedExtensionVSIXs"; how = 'delete contents' },
        @{ n = 'Cursor snapshots'; p = "$RA\Cursor\snapshots"; how = 'close Cursor, delete folder' },
        @{ n = 'Unity Hub downloads'; p = "$LA\Packages\UnityTechnologies.UnityHub_2vrhnee42bhxm\LocalCache\Roaming\UnityHub\downloads"; how = 'delete installers already installed' },
        @{ n = 'Unity Hub downloads (classic)'; p = "$RA\UnityHub\downloads"; how = 'delete installers already installed' },
        @{ n = 'Package Cache (installer copies)'; p = "$env:ProgramData\Package Cache"; how = 'DO NOT delete by hand (breaks uninstall/repair). Mention only' }
    )
    foreach ($c in $caches) {
        if (-not (Test-Path -LiteralPath $c.p -ErrorAction SilentlyContinue)) { continue }
        if ($c.sub) {
            $s = 0; Get-ChildItem -LiteralPath $c.p -Directory -Recurse -Depth 2 -Force -ErrorAction SilentlyContinue | Where-Object { $_.FullName -match "\\($($c.sub))$" } | ForEach-Object { $s += (Get-Size $_.FullName) }
        } else { $s = Get-Size $c.p }
        if ($s -ge 200MB) { "  $(GB $s)  $($c.n)  [$($c.p)]  how: $($c.how)" }
    }
    $rb = 0; Get-ChildItem "$Drive\`$Recycle.Bin" -Force -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $rb += $_.Length }
    "  $(GB $rb)  Recycle Bin  how: Clear-RecycleBin -Force"

    "`n==== 6. BIG DATA THE USER MUST DECIDE ON (never auto-delete) ===="
    $data = @(
        @{ n = 'Ollama AI models'; p = "$UP\.ollama\models" }, @{ n = 'Hugging Face models'; p = "$UP\.cache\huggingface" },
        @{ n = 'LM Studio models'; p = "$UP\.lmstudio\models" }, @{ n = 'LM Studio models (old path)'; p = "$UP\.cache\lm-studio" },
        @{ n = 'ComfyUI'; p = "$UP\Documents\ComfyUI" }, @{ n = 'Stable Diffusion WebUI'; p = "$UP\stable-diffusion-webui" },
        @{ n = 'Conda environments'; p = "$UP\.conda\envs" }, @{ n = 'Miniconda envs'; p = "$UP\miniconda3\envs" }, @{ n = 'Anaconda envs'; p = "$UP\anaconda3\envs" },
        @{ n = 'Android emulators (AVD)'; p = "$UP\.android\avd" }, @{ n = 'Android SDK'; p = "$LA\Android\Sdk" },
        @{ n = 'Docker Desktop data'; p = "$LA\Docker\wsl" }, @{ n = 'WSL distros'; p = "$LA\Packages" ; only = 'ext4.vhdx' },
        @{ n = 'BlueStacks'; p = 'C:\ProgramData\BlueStacks_nxt' }, @{ n = 'Videos'; p = "$UP\Videos" }, @{ n = 'Downloads'; p = "$UP\Downloads" }
    )
    foreach ($d in $data) {
        if (-not (Test-Path -LiteralPath $d.p -ErrorAction SilentlyContinue)) { continue }
        if ($d.only) {
            Get-ChildItem -LiteralPath $d.p -Recurse -Depth 4 -Force -Filter $d.only -ErrorAction SilentlyContinue | ForEach-Object { "  $(GB $_.Length)  WSL disk  $($_.FullName)" }
        } else { $s = Get-Size $d.p; if ($s -ge 1GB) { "  $(GB $s)  $($d.n)  [$($d.p)]" } }
    }
    "--- folders with StabilityMatrix / Automatic1111 / Fooocus / InvokeAI anywhere at top of the user folder or Downloads ---"
    Get-ChildItem $UP, "$UP\Downloads", "$UP\Documents", "$UP\Desktop" -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'StabilityMatrix|stable-diffusion|Fooocus|InvokeAI|ComfyUI|text-generation-webui|koboldcpp|webui-forge' } | ForEach-Object { "  $(GB (Get-Size $_.FullName))  $($_.FullName)" }
    "--- extracted benchmarks / installers in AppData ---"
    foreach ($p in "$RA\Maxon", "$LA\Temp\Cinebench*", "$LA\Downloaded Installations") { Get-Item $p -ErrorAction SilentlyContinue | ForEach-Object { "  $(GB (Get-Size $_.FullName))  $($_.FullName)" } }

    "`n==== 7. SYSTEM SPACE ===="
    foreach ($f in "$Drive\hiberfil.sys", "$Drive\pagefile.sys", "$Drive\swapfile.sys") {
        $i = Get-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
        if ($i) { "  $(GB $i.Length)  $f" }
    }
    "    hiberfil.sys: 'powercfg /h off' frees it (Sleep still works; Hibernate + Fast Startup stop)"
    "    pagefile.sys: managed by Windows, leave it alone"
    foreach ($p in "$Drive\Windows.old", "$Drive\`$Windows.~BT", "$Drive\`$Windows.~WS", "$Drive\ESD") {
        if (Test-Path -LiteralPath $p) { "[!] $(GB (Get-Size $p))  $p  (old Windows / upgrade files; remove with Disk Cleanup > 'Previous Windows installations')" }
    }
    "  $(GB (Get-Size "$env:SystemRoot\WinSxS"))  WinSxS (looks bigger than it is; only 'DISM /Online /Cleanup-Image /StartComponentCleanup' may shrink it)"
    "  $(GB (Get-Size "$env:SystemRoot\Installer"))  Windows\Installer (DO NOT delete by hand)"
    $sp = (vssadmin list shadowstorage 2>$null | Select-String 'Used Shadow Copy Storage space') -join ' '
    if ($sp) { "  System Restore points: $sp" }

    "`n######## END OF INSPECTION ########"
}

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Out) | Out-Null
$report | Out-File -FilePath $Out -Encoding utf8 -Width 400
