#Requires -Version 7.0
param(
    [Parameter(Mandatory = $true)][string]$RuntimeRunner,
    [ValidateSet('native', 'native-impaired', 'native-managed', 'native-lan', 'native-lan-handover', 'native-handover', 'shop', 'shop-wait', 'shop-finish', 'lan', 'lan-managed')][string]$Mode = 'native',
    [string]$CheckpointPrefix
)

$ErrorActionPreference = 'Stop'
$modRoot = Split-Path $PSScriptRoot -Parent
$projectRoot = Split-Path (Split-Path $modRoot -Parent) -Parent
$RuntimeRunner = (Resolve-Path -LiteralPath $RuntimeRunner).Path
$runs = @()
$oldKey = $env:NETPOTATO_TEST_KEY
$oldDigest = $env:NETPOTATO_TEST_WORKER_DIGEST

function Start-DuoClient([string]$Role) {
    $info = [Diagnostics.ProcessStartInfo]::new('node')
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.WorkingDirectory = $projectRoot
    $arguments = @($RuntimeRunner, '--project', $projectRoot, '--', '--no-window')
    if (-not $Mode.StartsWith('shop') -and -not $Mode.StartsWith('native-lan') -and $Mode -ne 'native-handover') { $arguments += '--disable-mods' }
    if ($Mode -eq 'native-handover') {
        $arguments += @('-s', 'res://mods-unpacked/Yoko-NetPotatoProbe/verification/native_handover_duo_tests.gd', "--netpotato-loopback-$Role")
    } elseif ($Mode.StartsWith('native-lan')) {
        $arguments += @('-s', 'res://mods-unpacked/Yoko-NetPotatoProbe/verification/native_lan_duo_tests.gd', "--netpotato-loopback-$Role", "--netpotato-test-dir=res://$CheckpointPrefix")
        if ($Mode -eq 'native-lan-handover') { $arguments += '--netpotato-lan-handover' }
    } elseif ($Mode.StartsWith('lan')) {
        $arguments += @('-s', 'res://mods-unpacked/Yoko-NetPotatoProbe/verification/lan_duo_tests.gd', "--netpotato-lan-$Role")
    } else {
        $arguments += @('-s', 'res://mods-unpacked/Yoko-NetPotatoProbe/verification/native_duo_tests.gd', "--netpotato-loopback-$Role")
    }
    if ($Mode.StartsWith('shop')) { $arguments += @('--netpotato-shop-test', "--netpotato-test-dir=$CheckpointPrefix-$Role-checkpoints") }
    if ($Mode -eq 'shop-wait') { $arguments += '--netpotato-long-rewards' }
    if ($Mode -eq 'shop-finish') { $arguments += '--netpotato-delayed-finish' }
    if ($Mode -eq 'native-impaired') { $arguments += '--netpotato-impaired-path' }
    if ($Mode.EndsWith('managed') -and $Role -eq 'host') {
        $arguments += @('--netpotato-managed-battle', "--netpotato-worker-sha256=$env:NETPOTATO_TEST_WORKER_DIGEST")
        if ($Mode -eq 'native-managed') { $arguments += '--netpotato-expect-compressed' }
    }
    foreach ($argument in $arguments) { $info.ArgumentList.Add($argument) }
    $process = [Diagnostics.Process]::Start($info)
    return @{ Role = $Role; Process = $process; Output = $process.StandardOutput.ReadToEndAsync(); Error = $process.StandardError.ReadToEndAsync() }
}

try {
    if (-not (Test-Path -LiteralPath (Join-Path $projectRoot 'project.godot'))) { throw 'Place this checkout under the Brotato project mods-unpacked directory.' }
    if ($Mode -in @('shop-wait', 'shop-finish') -and (-not $env:NETPOTATO_TEST_TEMP_HELPER -or -not $env:NETPOTATO_TEST_TEMP_OWNER)) { throw 'Reward wait and finish delivery modes require the temporary manifest helper and owning session.' }
    if ($Mode.StartsWith('native-lan')) {
        if (-not $env:NETPOTATO_TEST_TEMP_HELPER -or -not $env:NETPOTATO_TEST_TEMP_OWNER) { throw 'Native LAN mode requires the temporary manifest helper and owning session.' }
        if ($CheckpointPrefix -notmatch '^(mods-unpacked/Yoko-NetPotatoProbe/)?\.tmp_[A-Za-z0-9_-]+$' -or (Test-Path -LiteralPath (Join-Path $projectRoot $CheckpointPrefix))) { throw 'Native LAN mode requires a new registered .tmp_ directory prefix under the game project or mod checkout.' }
        New-Item -ItemType Directory -Path (Join-Path $projectRoot $CheckpointPrefix) | Out-Null
    }
    if ($Mode.StartsWith('shop')) {
        if ($CheckpointPrefix -notmatch '^\.tmp_[A-Za-z0-9_-]+$') { throw 'Shop mode needs -CheckpointPrefix with a new .tmp_ filename prefix. Register both checkpoint directories before running.' }
        foreach ($role in @('host', 'guest')) {
            if (Test-Path -LiteralPath (Join-Path $projectRoot "$CheckpointPrefix-$role-checkpoints")) { throw 'Shop checkpoint directories must not already exist.' }
        }
    }
    if ($Mode.StartsWith('lan')) {
        $secret = [byte[]]::new(16)
        [Security.Cryptography.RandomNumberGenerator]::Fill($secret)
        $env:NETPOTATO_TEST_KEY = [Convert]::ToHexString($secret).ToLowerInvariant()
    }
    if ($Mode.EndsWith('managed')) {
        $exe = Join-Path $modRoot 'dist/NetPotato.Battle.exe'
        $env:NETPOTATO_TEST_WORKER_DIGEST = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    $runs += Start-DuoClient 'host'
    Start-Sleep -Seconds 2
    $runs += Start-DuoClient 'guest'
    foreach ($run in $runs) {
        if (-not $run.Process.WaitForExit(90000)) { throw "$Mode $($run.Role) timed out." }
        $text = $run.Output.Result + $run.Error.Result
        $text -split "`n" | Where-Object { $_ -match 'NetPotatoProbe:|SCRIPT ERROR|Assertion|at:.*\.gd:' } | Write-Output
        if ($run.Process.ExitCode -ne 0 -or $text -match 'SCRIPT ERROR|Assertion failed') { throw "$Mode $($run.Role) failed ($($run.Process.ExitCode))." }
        $marker = if ($Mode -eq 'native-handover') { 'PASS independent survivors recovered original Main after authority loss' } elseif ($Mode -eq 'native-lan-handover') { 'PASS native LAN checkpoint recovery after unannounced server loss' } elseif ($Mode -eq 'native-lan') { 'PASS real ENet LAN original Main waves 1-3' } elseif ($Mode.StartsWith('lan')) { "independent LAN $($run.Role) running tick=" } elseif ($Mode.StartsWith('shop')) { "PASS loopback shop $($run.Role)" } else { "PASS loopback $($run.Role)" }
        if (-not $text.Contains($marker)) { throw "$Mode $($run.Role) missing completion marker." }
        if ($Mode -eq 'shop-wait' -and -not $text.Contains('PASS real reward selection exceeded 30 seconds without abort')) { throw "Missing prolonged reward regression for $($run.Role)." }
        if ($Mode -eq 'shop-finish' -and -not $text.Contains('PASS native result delayed over three seconds and lost acknowledgement recovered without duplicate settlement')) { throw "Missing delayed result regression for $($run.Role)." }
        if ($Mode.StartsWith('lan')) {
            $cleanup = if ($run.Role -eq 'host') { 'host membership cleanup and port reuse passed' } else { 'guest exit passed' }
            if (-not $text.Contains($cleanup)) { throw "$Mode $($run.Role) did not clean up." }
        }
    }
    Write-Output "NetPotatoProbe: PASS duo mode=$Mode; local simulation only, not physical LAN or Steam"
} finally {
    foreach ($run in $runs) {
        if (-not $run.Process.HasExited) { $run.Process.Kill($true); $run.Process.WaitForExit() }
        if ($Mode.StartsWith('native-lan')) {
            $text = $run.Output.Result + $run.Error.Result
            $text -split "`n" | Where-Object { $_ -match 'SCRIPT ERROR|Assertion failed|at:.*\.gd:' } | Write-Output
            $text -split "`n" | Where-Object { $_ -match 'NetPotatoProbe:|SCRIPT ERROR|Assertion|at:.*\.gd:' } | Select-Object -Last 30 | Write-Output
            if ($run.Process.ExitCode -ne 0) {
                Write-Output "$Mode $($run.Role) diagnostic errors:"
                $text -split "`n" | Select-Object -Last 55 | Write-Output
            }
        }
        $run.Process.Dispose()
    }
    $env:NETPOTATO_TEST_KEY = $oldKey
    $env:NETPOTATO_TEST_WORKER_DIGEST = $oldDigest
}
