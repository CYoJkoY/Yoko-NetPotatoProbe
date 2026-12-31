#Requires -Version 7.2
param(
    [Parameter(Mandatory = $true)][string]$RuntimeRunner,
    [ValidateRange(10, 86400)][int]$Seconds = 120,
    [switch]$FullProject
)

$ErrorActionPreference = 'Stop'
$project = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
$info = [Diagnostics.ProcessStartInfo]::new('node')
$info.WorkingDirectory = $project
$info.UseShellExecute = $false
$info.CreateNoWindow = $true
$info.RedirectStandardOutput = $true
$info.RedirectStandardError = $true
$fixture = if ($FullProject) { 'lan_soak_project' } else { 'lan_soak_tests' }
$scriptPath = "res://mods-unpacked/Yoko-NetPotatoProbe/verification/$fixture.gd"
foreach ($argument in @((Resolve-Path -LiteralPath $RuntimeRunner).Path, '--project', $project, '--', '--no-window', '--disable-mods', '-s', $scriptPath, "--netpotato-soak-seconds=$Seconds")) {
    $info.ArgumentList.Add($argument)
}
$runner = [Diagnostics.Process]::Start($info)
$engine = $null
try {
    $errors = $runner.StandardError.ReadToEndAsync()
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $deadline = 90
    $phase = 'startup'
    $passed = $false
    $failed = $false
    $loadStart = $loadEnd = $null
    $nextReport = 0
    $lineTask = $runner.StandardOutput.ReadLineAsync()
    while ($null -ne $lineTask -or -not $runner.HasExited) {
        if ($clock.Elapsed.TotalSeconds -gt $deadline) { throw "LAN soak timed out during $phase." }
        if ($null -ne $lineTask -and $lineTask.Wait(200)) {
            $line = $lineTask.Result
            if ($null -eq $line) { $lineTask = $null; continue }
            $lineTask = $runner.StandardOutput.ReadLineAsync()
            if ($line -match 'NetPotatoProbe:|ERROR:|WARNING:|Assertion') { Write-Output $line }
            if ($line -match 'SCRIPT ERROR|Assertion failed') { $failed = $true }
            if ($line -match '^NetPotatoProbe: soak_pid=(\d+) executable=(.+)$') {
                $engine = Get-Process -Id ([int]$Matches[1])
                if ($engine.Parent.Id -ne $runner.Id -or $engine.StartTime -lt $runner.StartTime -or
                    $engine.Path -ne [IO.Path]::GetFullPath($Matches[2])) {
                    throw 'Reported engine is not the expected child of the project runner.'
                }
                $deadline = $clock.Elapsed.TotalSeconds + $Seconds + 35
                Write-Output "fixture=$fixture runner=$($runner.Id) engine=$($engine.Id) startup_peak_ws=$($engine.PeakWorkingSet64)"
            } elseif ($line -match '^NetPotatoProbe: phase=(\w+)') {
                $phase = $Matches[1]
                $nextReport = 0
            } elseif ($line -match '^NetPotatoProbe: PASS sustained eight-seat') {
                $passed = $true
                continue
            } else {
                continue
            }
        } elseif ($null -eq $lineTask) {
            [void]$runner.WaitForExit(200)
        }
        if ($null -eq $engine -or $runner.HasExited) { continue }
        $engine.Refresh()
        if ($engine.HasExited) { continue }
        $elapsed = $clock.Elapsed.TotalSeconds
        $ws = $engine.WorkingSet64
        $privateBytes = $engine.PrivateMemorySize64
        $cpu = $engine.TotalProcessorTime.TotalSeconds
        if ($phase -eq 'load') {
            if ($null -eq $loadStart) {
                $loadStart = $elapsed
                $initialWs = $peakWs = $ws
                $initialPrivate = $peakPrivate = $privateBytes
                $initialCpu = $cpu
            }
            $peakWs = [Math]::Max($peakWs, $ws)
            $peakPrivate = [Math]::Max($peakPrivate, $privateBytes)
        } elseif ($phase -eq 'drain' -and $null -eq $loadEnd) {
            $loadEnd = $elapsed
            Write-Output ('load={0:F2}s CPU={1:F2}s ws_delta={2} private_delta={3} sampled_peak_ws={4} sampled_peak_private={5}' -f ($elapsed-$loadStart), ($cpu-$initialCpu), ($ws-$initialWs), ($privateBytes-$initialPrivate), $peakWs, $peakPrivate)
        }
        if ($elapsed -ge $nextReport) {
            Write-Output ('elapsed={0:F1}s phase={1} CPU={2:F2}s working_set={3} private_bytes={4} lifetime_peak_ws={5}' -f $elapsed, $phase, $cpu, $ws, $privateBytes, $engine.PeakWorkingSet64)
            $nextReport = $elapsed + $(if ($phase -eq 'load') { 10 } else { 1 })
        }
    }
    $text = $errors.GetAwaiter().GetResult()
    $text -split "`n" | Where-Object { $_ -match 'NetPotatoProbe:|ERROR:|WARNING:|Assertion' }
    if ($runner.ExitCode -ne 0 -or $failed -or $text -match 'SCRIPT ERROR|Assertion failed' -or -not $passed -or
        $null -eq $loadStart -or $null -eq $loadEnd -or $loadEnd - $loadStart -lt $Seconds - 1 -or $phase -ne 'closed') {
        throw 'LAN soak or process sampling failed.'
    }
} finally {
    if (-not $runner.HasExited) { $runner.Kill($true); $runner.WaitForExit() }
    $runner.Dispose()
    if ($null -ne $engine) { $engine.Dispose() }
}
