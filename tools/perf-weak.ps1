# The load test of the addon (tools/perf-bench.lua) on this PC and on a "weak PC": the same test with
# the CPU held back by Windows (a job object with a hard CPU cap) to the speed of the slowest
# processor of the game's minimum requirements. 17/11/2026.
#
#   powershell -ExecutionPolicy Bypass -File tools/perf-weak.ps1
#   powershell -ExecutionPolicy Bypass -File tools/perf-weak.ps1 -Saved "<...\SavedVariables\AuctionDetonator.lua>" -Data "<...\AuctionDetonatorData\Data.lua>"
#
# -Saved/-Data: your real account (read only; only times and sizes come out). Without them: a made-up
# big account. The results go to -Out (perf-out\ by default, ignored by git): bench-*.json, then
# luajit tools/perf-report.lua makes the page.
#
# The weak PC: the game's addon code runs on one core, so what counts is the speed of one core.
# Single-thread scores (PassMark CPU Mark, single thread; approximate public numbers):
#   AMD FX-8300 about 1480, Intel Core i5-3450 about 1780 (the minimum requirements of WoW Classic,
#   the same engine as WoW: Forever), Intel Core i9-10900 about 2900.
# -ThisScore is this PC's; -WeakScore the weak one's. The cap gives the test that share of one core.
param(
  [string]$Saved = "",
  [string]$Data = "",
  [int]$Runs = 3,
  [double]$ThisScore = 0,
  [double]$WeakScore = 1480,
  [string]$Out = "perf-out",
  [string]$Locale = "enUS"
)
$ErrorActionPreference = "Stop"
Set-Location (Split-Path -Parent $PSScriptRoot)

if (-not ("AdetoJob" -as [type])) {
  Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class AdetoJob {
  [StructLayout(LayoutKind.Sequential)]
  struct CpuRate { public uint ControlFlags; public uint Rate; }
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  static extern IntPtr CreateJobObject(IntPtr attributes, string name);
  [DllImport("kernel32.dll", SetLastError = true)]
  static extern bool SetInformationJobObject(IntPtr job, int infoClass, ref CpuRate info, int length);
  [DllImport("kernel32.dll", SetLastError = true)]
  static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
  // rate: 1/100 of a percent of ALL the processors of the PC (JOB_OBJECT_CPU_RATE_CONTROL_ENABLE | HARD_CAP).
  public static IntPtr Cap(IntPtr process, uint rate) {
    IntPtr job = CreateJobObject(IntPtr.Zero, null);
    CpuRate info = new CpuRate { ControlFlags = 0x1 | 0x4, Rate = Math.Max(1u, rate) };
    if (!SetInformationJobObject(job, 15, ref info, 8)) throw new Exception("cpu cap: " + Marshal.GetLastWin32Error());
    if (!AssignProcessToJobObject(job, process)) throw new Exception("job: " + Marshal.GetLastWin32Error());
    return job;
  }
}
"@
}

$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$logical = [Environment]::ProcessorCount
if ($ThisScore -le 0) {
  # A few known processors; anything else: give -ThisScore.
  $known = @{ "i9-10900" = 2900; "i7-10700" = 2850; "i5-10400" = 2550; "Ryzen 5 3600" = 2550; "Ryzen 7 5800X" = 3450; "i5-12400" = 3500 }
  foreach ($name in $known.Keys) { if ($cpu.Name -like "*$name*") { $ThisScore = $known[$name] } }
  if ($ThisScore -le 0) { throw "This processor ($($cpu.Name)) is not in the list: give -ThisScore (its PassMark single-thread score)." }
}
$share = [Math]::Min(1.0, $WeakScore / $ThisScore)
$rate = [uint32][Math]::Round($share / $logical * 10000)
New-Item -ItemType Directory -Force $Out | Out-Null
Write-Host ("This PC: {0} ({1} logical processors, score {2}). Weak PC: score {3}, {4:P0} of one core (cap {5})." -f $cpu.Name.Trim(), $logical, $ThisScore, $WeakScore, $share, $rate)

$luajit = (Get-Command luajit).Source
function Invoke-Bench([string]$kind, [int]$run, [uint32]$cap) {
  $json = Join-Path $Out "bench-$kind-$run.json"
  $env:APEDO_BENCH = "1"
  $env:APEDO_QUIET = "1"
  $env:APEDO_BENCH_OUT = $json
  $env:APEDO_BENCH_SAVED = $Saved
  $env:APEDO_BENCH_DATA = $Data
  $log = Join-Path $Out "bench-$kind-$run.txt"
  $p = Start-Process -FilePath $luajit -ArgumentList @("-joff", "tools/fake-client.lua", "AuctionDetonator", $Locale) `
    -NoNewWindow -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
  $handle = $p.Handle # read now: without it Windows PowerShell loses the exit code
  if ($cap -gt 0) { [void][AdetoJob]::Cap($handle, $cap) }
  $p.WaitForExit()
  if ($p.ExitCode -ne 0 -or -not (Test-Path $json)) { throw "the bench failed ($kind $run): see $log.err" }
  Write-Host "  $kind run $run done"
}
foreach ($run in 1..$Runs) { Invoke-Bench "this" $run 0 }
foreach ($run in 1..$Runs) { Invoke-Bench "weak" $run $rate }
@{ cpu = $cpu.Name.Trim(); logical = $logical; thisScore = $ThisScore; weakScore = $WeakScore; share = $share; rate = $rate; runs = $Runs } |
  ConvertTo-Json | Set-Content -Encoding utf8 (Join-Path $Out "bench-machine.json")
Write-Host "Done. Now: luajit tools/perf-report.lua $Out"
