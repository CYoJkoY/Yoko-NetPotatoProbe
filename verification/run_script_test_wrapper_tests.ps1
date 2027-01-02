#Requires -Version 7.0
param(
    [Parameter(Mandatory = $true)][string]$ProjectRoot
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = (Resolve-Path -LiteralPath $ProjectRoot).Path
$wrapperPath = Join-Path $PSScriptRoot 'run_script_test.ps1'
$fixturePath = Join-Path $PSScriptRoot 'run_script_test_fixture.js'
$powerShell = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
$runtimeProjectRoot = $ProjectRoot.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
$successMarker = 'NetPotatoProbe: wrapper fixture complete'

function Invoke-WrapperFixture {
    param(
        [Parameter(Mandatory = $true)][string]$Mode,
        [Parameter(Mandatory = $true)][int]$TimeoutSeconds,
        [string]$TestScript = 'private_lobby_session_tests.gd'
    )

    $arguments = @(
        '-NoLogo', '-NoProfile', '-File', $wrapperPath,
        '-ProjectRoot', $runtimeProjectRoot,
        '-RuntimeRunner', $fixturePath,
        '-TestScript', $TestScript,
        '-SuccessMarker', $successMarker,
        '-TimeoutSeconds', $TimeoutSeconds
    )
    $previousMode = $env:NETPOTATO_WRAPPER_FIXTURE_MODE
    try {
        $env:NETPOTATO_WRAPPER_FIXTURE_MODE = $Mode
        $output = & $powerShell @arguments 2>&1
        $exitCode = $LASTEXITCODE
    }
    finally {
        $env:NETPOTATO_WRAPPER_FIXTURE_MODE = $previousMode
    }
    [pscustomobject]@{
        ExitCode = $exitCode
        Text = $output -join "`n"
    }
}

$absent = Invoke-WrapperFixture -Mode 'wrapper_fixture_success' -TimeoutSeconds 10 -TestScript 'wrapper_fixture_absent.gd'
if ($absent.ExitCode -eq 0 -or $absent.Text -notmatch 'absent from the reviewed worktree' -or
    $absent.Text -cmatch ('(?m)^' + [regex]::Escape($successMarker) + '\r?$')) {
    throw "Fixture absent from the reviewed checkout was not rejected before execution: $($absent.Text)"
}

$success = Invoke-WrapperFixture -Mode 'wrapper_fixture_success' -TimeoutSeconds 10
if ($success.ExitCode -ne 0 -or $success.Text -cnotmatch ('(?m)^' + [regex]::Escape($successMarker) + '\r?$')) {
    throw "Successful wrapper fixture was rejected: $($success.Text)"
}

$nonzero = Invoke-WrapperFixture -Mode 'wrapper_fixture_nonzero' -TimeoutSeconds 10
if ($nonzero.ExitCode -eq 0 -or $nonzero.Text -notmatch 'exited with code 7' -or $nonzero.Text -notmatch [regex]::Escape($successMarker)) {
    throw "Nonzero wrapper fixture was not reported with captured output: $($nonzero.Text)"
}

$missing = Invoke-WrapperFixture -Mode 'wrapper_fixture_missing_marker' -TimeoutSeconds 10
if ($missing.ExitCode -eq 0 -or $missing.Text -notmatch 'did not emit its exact, line-anchored success marker') {
    throw "Missing wrapper fixture marker was accepted: $($missing.Text)"
}

$scriptError = Invoke-WrapperFixture -Mode 'wrapper_fixture_script_error' -TimeoutSeconds 10
if ($scriptError.ExitCode -eq 0 -or $scriptError.Text -notmatch 'reported a script or assertion failure') {
    throw "Zero-exit wrapper fixture with an assertion error was accepted: $($scriptError.Text)"
}

$overflow = Invoke-WrapperFixture -Mode 'wrapper_fixture_overflow' -TimeoutSeconds 10
if ($overflow.ExitCode -eq 0 -or $overflow.Text -notmatch 'exceeded its combined output limit' -or $overflow.Text -notmatch [regex]::Escape($successMarker)) {
    throw "Output overflow did not preserve captured diagnostics: $($overflow.Text)"
}

foreach ($mode in @('wrapper_fixture_timeout', 'wrapper_fixture_orphan')) {
    $fixtureTimeoutSeconds = 5
    $timeoutClock = [Diagnostics.Stopwatch]::StartNew()
    $timeout = Invoke-WrapperFixture -Mode $mode -TimeoutSeconds $fixtureTimeoutSeconds
    $timeoutClock.Stop()
    $descendantMatch = [regex]::Match($timeout.Text, 'NetPotatoProbe: wrapper descendant pid (\d+)')
    if (-not $descendantMatch.Success) {
        throw "Timeout fixture did not identify its child process: $($timeout.Text)"
    }
    $descendantId = [int]$descendantMatch.Groups[1].Value
    $descendant = Get-Process -Id $descendantId -ErrorAction SilentlyContinue
    if ($null -ne $descendant -and -not $descendant.HasExited) {
        $descendant.Kill($true)
        [void]$descendant.WaitForExit(5000)
        throw "Timeout fixture leaked child process $descendantId."
    }
    $cleanOrphanExit = $mode -eq 'wrapper_fixture_orphan' -and $timeout.ExitCode -eq 0
    if (-not $cleanOrphanExit -and ($timeout.ExitCode -eq 0 -or $timeout.Text -notmatch "timed out after $fixtureTimeoutSeconds seconds")) {
        throw "Timed-out wrapper fixture was not reported with captured output: $($timeout.Text)"
    }
    if ($timeout.Text -cnotmatch ('(?m)^' + [regex]::Escape($successMarker) + '\r?$')) {
        throw "Descendant fixture lost captured output: $($timeout.Text)"
    }
    if ($timeoutClock.Elapsed.TotalSeconds -ge 10) {
        throw 'Timed-out wrapper fixture exceeded its ten-second end-to-end bound.'
    }
}

Write-Output 'NetPotatoProbe: wrapper process and failure-path tests complete'
