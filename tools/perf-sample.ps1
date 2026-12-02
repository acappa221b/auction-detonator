# CPU, memory and GPU of the game and of the Companion, once a second, into a CSV (17/11/2026).
# Run it, play (open the auction house, scan, close it, open the mail, log out...), then stop it with
# Ctrl+C or let -Seconds run out. With /adeto perf on in the game, tools/perf-report.lua puts both on
# one timeline.
#
#   powershell -ExecutionPolicy Bypass -File tools/perf-sample.ps1 -Seconds 900
#
# Columns: unix time (seconds), process group (game, companion), CPU in % of ONE core (100 = one core
# busy) and in % of the whole PC, working set and private memory (MB), GPU use in % (the busiest
# engine kind of the group: 3D, copy, video...) and dedicated GPU memory (MB). The GPU numbers come from
# Windows' own counters (the same as the Task Manager), read by class name: they work on every Windows
# language.
param(
  [int]$Seconds = 900,
  [double]$Every = 1,
  [string]$Out = "perf-out\samples.csv"
)
$ErrorActionPreference = "Stop"
Set-Location (Split-Path -Parent $PSScriptRoot)
New-Item -ItemType Directory -Force (Split-Path -Parent $Out) | Out-Null

$logical = [Environment]::ProcessorCount
$groups = [ordered]@{
  game = @("Wow", "WowClassic", "WowT", "WowB")
  companion = @("Auction Detonator Companion")
}
"t,group,processes,cpuCore,cpuPc,workingMB,privateMB,gpu,gpuMB" | Set-Content -Encoding utf8 $Out
Write-Host "Writing $Out every $Every s for $Seconds s. Ctrl+C stops it."

$last = @{}
$lastAt = Get-Date
$end = (Get-Date).AddSeconds($Seconds)
while ((Get-Date) -lt $end) {
  $now = Get-Date
  $wall = ($now - $lastAt).TotalSeconds
  $lastAt = $now
  $engines = @()
  $memory = @()
  try { $engines = Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction Stop } catch {}
  try { $memory = Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUProcessMemory -ErrorAction Stop } catch {}
  $unix = [Math]::Round(([DateTimeOffset]$now).ToUnixTimeMilliseconds() / 1000, 2)
  $lines = @()
  foreach ($group in $groups.Keys) {
    $procs = @(Get-Process -Name $groups[$group] -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) { continue }
    $cpu = 0.0; $working = 0.0; $private = 0.0
    $pids = @{}
    foreach ($p in $procs) {
      $pids["pid_$($p.Id)_"] = $true
      $working += $p.WorkingSet64 / 1MB
      $private += $p.PrivateMemorySize64 / 1MB
      $total = $p.TotalProcessorTime.TotalSeconds
      if ($last.ContainsKey($p.Id) -and $wall -gt 0) { $cpu += ($total - $last[$p.Id]) / $wall * 100 }
      $last[$p.Id] = $total
    }
    # The GPU: the sum per engine kind of the group's processes, then the busiest kind (as the Task Manager).
    $byKind = @{}
    foreach ($e in $engines) {
      $prefix = ($e.Name -replace "^(pid_\d+_).*$", '$1')
      if (-not $pids.ContainsKey($prefix)) { continue }
      $kind = ($e.Name -replace "^.*engtype_", "")
      $byKind[$kind] = ($byKind[$kind] + [double]$e.UtilizationPercentage)
    }
    $gpu = 0.0
    foreach ($v in $byKind.Values) { if ($v -gt $gpu) { $gpu = $v } }
    $gpuMB = 0.0
    foreach ($m in $memory) {
      $prefix = ($m.Name -replace "^(pid_\d+_).*$", '$1')
      if ($pids.ContainsKey($prefix)) { $gpuMB += [double]$m.DedicatedUsage / 1MB }
    }
    # Dots for decimals on every Windows language (a comma would break the CSV).
    $lines += [string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0:0.00},{1},{2},{3:0.0},{4:0.00},{5:0},{6:0},{7:0.0},{8:0}",
      $unix, $group, $procs.Count, $cpu, ($cpu / $logical), $working, $private, [Math]::Min(100, $gpu), $gpuMB)
  }
  if ($lines.Count -gt 0) { [System.IO.File]::AppendAllLines((Resolve-Path $Out), [string[]]$lines) }
  $sleep = $Every - ((Get-Date) - $now).TotalSeconds
  if ($sleep -gt 0) { Start-Sleep -Milliseconds ([int]($sleep * 1000)) }
}
Write-Host "Done: $Out"
