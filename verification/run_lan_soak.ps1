#Requires -Version 7.2
param(
    [Parameter(Mandatory = $true)][string]$RuntimeRunner,
    [ValidateRange(10, 86400)][int]$Seconds = 120
)

$ErrorActionPreference = 'Stop'
$project = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
$info = [Diagnostics.ProcessStartInfo]::new('node')
$info.WorkingDirectory = $project
$info.UseShellExecute = $false
$info.CreateNoWindow = $true
$info.RedirectStandardOutput = $true
$info.RedirectStandardError = $true
$scriptPath = 'res://mods-unpacked/Yoko-NetPotatoProbe/verification/lan_soak_tests.gd'
foreach ($argument in @((Resolve-Path -LiteralPath $RuntimeRunner).Path, '--project', $project, '--', '--no-window', '--disable-mods', '-s', $scriptPath, "--netpotato-soak-seconds=$Seconds")) {
    $info.ArgumentList.Add($argument)
}
$runner = [Diagnostics.Process]::Start($info)
$engine = $null
try {
    $errors = $runner.StandardError.ReadToEndAsync()
    $deadline = [DateTime]::UtcNow.AddSeconds(90)
    while ($true) {
        $line = $runner.StandardOutput.ReadLineAsync().WaitAsync($deadline - [DateTime]::UtcNow).GetAwaiter().GetResult()
        if ($null -eq $line) { throw "Soak did not start: $($errors.Result)" }
        if ($line -match '^NetPotatoProbe: soak_pid=(\d+)') { break }
    }
    $output = $runner.StandardOutput.ReadToEndAsync()
    $engine = Get-Process -Id ([int]$Matches[1])
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $cpuStart = $engine.TotalProcessorTime.TotalSeconds
    $peakBytes = $engine.WorkingSet64
    $nextReport = 60
    while (-not $runner.WaitForExit(500)) {
        if ($clock.Elapsed.TotalSeconds -gt $Seconds + 30) { throw 'LAN soak timed out.' }
        $engine.Refresh()
        if ($engine.HasExited) { continue }
        $elapsed = $clock.Elapsed.TotalSeconds
        $cpu = $engine.TotalProcessorTime.TotalSeconds - $cpuStart
        $peakBytes = [Math]::Max($peakBytes, $engine.WorkingSet64)
        if ($elapsed -ge $nextReport) {
            Write-Output ('elapsed={0:F1}s CPU={1:F2}s working_set={2} bytes' -f $elapsed, $cpu, $engine.WorkingSet64)
            $nextReport += 60
        }
    }
    $text = $output.Result + $errors.Result
    $text -split "`n" | Where-Object { $_ -match 'NetPotatoProbe:|ERROR:|WARNING:|Assertion' }
    if ($runner.ExitCode -ne 0 -or $text -match 'SCRIPT ERROR|Assertion failed' -or $text -notmatch 'PASS sustained eight-seat' -or $elapsed -lt $Seconds - 2) {
        throw 'LAN soak or process sampling failed.'
    }
    Write-Output ('Sampled {0:F1}s CPU={1:F2}s ({2:F2}% of one core), peak working set={3} bytes' -f $elapsed, $cpu, (100 * $cpu / $elapsed), $peakBytes)
} finally {
    if (-not $runner.HasExited) { $runner.Kill($true); $runner.WaitForExit() }
    $runner.Dispose()
    if ($null -ne $engine) { $engine.Dispose() }
}
