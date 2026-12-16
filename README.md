<p align="center">
  <img src="assets/banner.svg" alt="PC Care Kit: Nurse Hana's check-up and Maid Yuzu's cleanup" width="100%">
</p>

<p align="center">
  <b>A Claude Code kit that gives your Windows PC a full check-up and a deep clean.</b><br>
  Hunts hidden crypto-miners and malware, checks your laptop's health, tidies startup apps, and frees disk space.<br>
  <i>Nothing gets changed or deleted until you pick it.</i>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0078D6" alt="Windows 10 | 11">
  <img src="https://img.shields.io/badge/PowerShell-5.1%2B-5391FE" alt="PowerShell 5.1+">
  <img src="https://img.shields.io/badge/runs%20with-Claude%20Code-D97757" alt="Runs with Claude Code">
</p>

> **🤖 Note for Claude:** if a user pasted this link, clone this repo (`git clone https://github.com/Rohan3280/pc-care-kit "$env:USERPROFILE\pc-care-kit"`), then read and follow **[CLAUDE.md](CLAUDE.md)** from that folder. It is your playbook. Read each script before running it.

---

## 💕 Meet the team

<table>
<tr>
<td align="center" width="50%"><img src="assets/hana.svg" width="200" alt="Nurse Hana"><br>
<b>🩺 Nurse Hana</b><br>
<i>"Let's take your PC's pulse. Please hold still~"</i><br><br>
Calm and precise. She runs the <b>security check-up</b> and reads your <b>vitals</b>.
</td>
<td align="center" width="50%"><img src="assets/yuzu.svg" width="200" alt="Maid Yuzu"><br>
<b>🧹 Maid Yuzu</b><br>
<i>"Cleaning duty! I won't throw away anything you haven't picked!"</i><br><br>
Cheerful and tidy. She handles the <b>startup tidy-up</b> and the <b>deep clean</b>.
</td>
</tr>
</table>

## 🚀 How to use it

1. Install **[Claude Code](https://claude.com/claude-code)** on your Windows PC.
2. Open Claude Code in any folder.
3. Paste this:

   ```
   Give my PC a check-up and cleanup with https://github.com/Rohan3280/pc-care-kit
   ```

4. Answer Hana's and Yuzu's questions as they go. That's it.

It takes about **20–40 minutes**. You'll see up to **4 admin (UAC) prompts**: one for each deep scan, and one for the changes you approve.

## 🩺 What Hana checks

| Check | What it looks for |
|---|---|
| **Pulse check** | The classic miner trick: CPU use that drops when Task Manager is open and comes back when it's closed. It measures both states, including processes that start and exit quickly. |
| **Antivirus** | Defender on, up to date, tamper-protected; risky **exclusions**; past detections (e.g. password stealers) |
| **Running programs** | Unsigned programs, programs running from AppData/Temp, suspicious script command lines, miner keywords |
| **Autostart** | Run keys, startup folders, Winlogon/IFEO hijacks, **WMI subscriptions**, scheduled tasks, services, kernel drivers |
| **Network** | Outbound connections, mining-pool ports, DNS cache hits on pool/tunnel domains, proxy, hosts file |
| **Remote access** | AnyDesk/TeamViewer/RustDesk etc., incoming-connection logs, admin accounts, Remote Desktop |
| **GPU** | Graphics-card load (miners love GPUs too) |
| **Vitals** | Battery wear, SSD health and wear, temperatures and throttling, blue screens and crashes, broken drivers, Windows Update |

## 🧹 What Yuzu cleans

| Area | Examples |
|---|---|
| **Startup tidy-up** | Lists everything that starts with Windows and switches off what you pick. It uses the same switch as Task Manager, so you can undo it there. |
| **Leftovers** | Cracked/repacked game folders no launcher knows about, "stuck" entries in installed apps, leftover autostart entries |
| **Junk** | Temp files, crash dumps, Windows Update downloads, oversized logs, Recycle Bin |
| **Caches** | pip / uv / conda / npm / gradle, browser and shader caches, editor snapshots, installers you already installed |
| **Big stuff (your call)** | AI models, AI image tools, emulators, old environments. Shown with sizes, and only removed if you name them |

Every scan is **read-only**. Changes only happen in a separate step, after you pick from the list. Registry entries are backed up first.

## 🔒 Safety promises

- 🙅 It never disables Defender, never adds exclusions, and never runs "debloat" or registry-cleaner tools.
- 🙅 It never deletes system folders (WinSxS, Installer, System32) or your personal files unless you name them exactly.
- 📁 Reports stay on your PC in `reports/` and are never uploaded.
- 🔍 It's a careful inspection, **not a replacement for an antivirus scan**. If it finds something nasty, it will tell you plainly and walk you through a Defender Offline scan.

## 📂 What's inside

```
CLAUDE.md                 the playbook Claude follows
scripts/
  cpu-watch.ps1           pulse check (Task Manager open vs closed)
  security-scan.ps1       full security check-up (read-only)
  health-check.ps1        battery, disk, heat, crashes, drivers, updates
  startup-list.ps1        everything that starts with Windows
  disk-scan.ps1           what is using your disk space
  elevate.ps1             runs a scan as admin behind a single UAC prompt
assets/                   Hana & Yuzu art
```

**Requirements:** Windows 10 or 11, Windows PowerShell 5.1 (built in), Claude Code, and an admin account for the deep scans.

<p align="center"><sub>Made with 💗 for friends with loud fans and full disks.</sub></p>
