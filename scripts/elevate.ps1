<#
  Runs one of the kit's read-only scan scripts as administrator.
  The user sees a single UAC prompt; the script runs hidden and writes its
  report to -Out. Nothing here changes the system by itself.

  Usage:
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\elevate.ps1 `
      -Script scripts\security-scan.ps1 -Out reports\security.txt
#>
param(
    [Parameter(Mandatory)] [string]$Script,
    [Parameter(Mandatory)] [string]$Out,
    [int]$TimeoutMinutes = 30
)

$Script = (Resolve-Path -LiteralPath $Script).Path
$outDir = Split-Path -Parent ([IO.Path]::GetFullPath($Out))
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$Out = [IO.Path]::GetFullPath($Out)
if (Test-Path -LiteralPath $Out) { Remove-Item -LiteralPath $Out -Force }

try {
    $p = Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -PassThru -ErrorAction Stop `
        -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$Script`" -Out `"$Out`""
} catch {
    Write-Output "ELEVATION DECLINED OR FAILED: $($_.Exception.Message)"
    exit 1
}

if (-not $p.WaitForExit($TimeoutMinutes * 60 * 1000)) {
    Write-Output "STILL RUNNING after $TimeoutMinutes min. Report will appear at: $Out"
    exit 2
}

if (Test-Path -LiteralPath $Out) {
    Write-Output "DONE. Report: $Out ($([math]::Round((Get-Item -LiteralPath $Out).Length / 1KB)) KB)"
} else {
    Write-Output "FINISHED but no report was written to $Out"
    exit 3
}
