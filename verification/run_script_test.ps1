#Requires -Version 7.0
param(
    [Parameter(Mandatory = $true)][string]$ProjectRoot,
    [Parameter(Mandatory = $true)][string]$RuntimeRunner,
    [Parameter(Mandatory = $true)][string]$TestScript,
    [Parameter(Mandatory = $true)][string]$SuccessMarker,
    [ValidateRange(1, 3600)][int]$TimeoutSeconds = 300
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = (Resolve-Path -LiteralPath $ProjectRoot).Path
$RuntimeRunner = (Resolve-Path -LiteralPath $RuntimeRunner).Path

if ([string]::IsNullOrWhiteSpace($SuccessMarker) -or $SuccessMarker.Contains("`n") -or $SuccessMarker.Contains("`r")) {
    throw 'SuccessMarker must be a non-empty, single-line fixture completion message.'
}

if ($TestScript -notmatch '^[a-zA-Z0-9_-]+\.gd$') {
    throw "Expected a GDScript filename, got '$TestScript'."
}

$checkoutRoot = Split-Path -Parent $PSScriptRoot
$loadedRoot = Join-Path $ProjectRoot 'mods-unpacked/Yoko-NetPotatoProbe'
if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $TestScript) -PathType Leaf)) {
    throw "Requested fixture '$TestScript' is absent from the reviewed worktree."
}
$runnerOnlyFiles = @('verification/run_script_test.ps1', 'verification/run_script_test_fixture.js',
    'verification/run_script_test_wrapper_tests.ps1')

function Get-CheckedRuntimeFiles {
    param([Parameter(Mandatory = $true)][string]$Root)

    @('manifest.json', 'mod_main.gd', 'steam_api_inventory.gd')
    foreach ($directory in @('extensions', 'run', 'session', 'ui', 'translations', 'verification')) {
        Get-ChildItem -LiteralPath (Join-Path $Root $directory) -File -Recurse |
            Where-Object { $_.Extension -ne '.import' } |
            ForEach-Object { [IO.Path]::GetRelativePath($Root, $_.FullName).Replace('\', '/') } |
            Where-Object { $_ -notin $runnerOnlyFiles }
    }
}

$runtimeFiles = @(Get-CheckedRuntimeFiles -Root $checkoutRoot)
$loadedFiles = @(Get-CheckedRuntimeFiles -Root $loadedRoot)
if (Compare-Object -ReferenceObject $runtimeFiles -DifferenceObject $loadedFiles) {
    throw 'Project loads a different checkout: runtime file inventories differ.'
}
foreach ($relativePath in $runtimeFiles) {
    $sourceFile = Join-Path $checkoutRoot $relativePath
    $loadedFile = Join-Path $loadedRoot $relativePath
    if (-not (Test-Path -LiteralPath $loadedFile -PathType Leaf) -or
        (Get-FileHash -LiteralPath $sourceFile).Hash -ne (Get-FileHash -LiteralPath $loadedFile).Hash) {
        throw "Project loads a different checkout: '$relativePath'. Stage the reviewed runtime files at '$loadedRoot' before testing."
    }
}

if (-not $IsWindows) {
    throw 'This test wrapper requires Windows job objects for descendant cleanup.'
}

if ($null -eq ('NetPotatoTestJob' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

public sealed class NetPotatoTestJob : IDisposable
{
    [StructLayout(LayoutKind.Sequential)]
    private struct BasicLimits
    {
        public long ProcessTime, JobTime;
        public uint Flags;
        public UIntPtr MinimumWorkingSet, MaximumWorkingSet;
        public uint ActiveProcesses;
        public UIntPtr Affinity;
        public uint Priority, Scheduling;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct IoCounters
    {
        public ulong ReadOperations, WriteOperations, OtherOperations;
        public ulong ReadBytes, WriteBytes, OtherBytes;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ExtendedLimits
    {
        public BasicLimits Basic;
        public IoCounters Io;
        public UIntPtr ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateJobObjectW(IntPtr attributes, string name);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetInformationJobObject(SafeFileHandle job, int kind, ref ExtendedLimits limits, uint length);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool AssignProcessToJobObject(SafeFileHandle job, IntPtr process);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool TerminateJobObject(SafeFileHandle job, uint exitCode);

    private readonly SafeFileHandle job;

    public NetPotatoTestJob()
    {
        job = CreateJobObjectW(IntPtr.Zero, null);
        if (job.IsInvalid)
            throw new Win32Exception(Marshal.GetLastWin32Error());
        var limits = new ExtendedLimits { Basic = new BasicLimits { Flags = 0x2000 } };
        if (!SetInformationJobObject(job, 9, ref limits, (uint)Marshal.SizeOf<ExtendedLimits>()))
        {
            int error = Marshal.GetLastWin32Error();
            job.Dispose();
            throw new Win32Exception(error);
        }
    }

    public void Assign(IntPtr process)
    {
        if (!AssignProcessToJobObject(job, process))
            throw new Win32Exception(Marshal.GetLastWin32Error());
    }

    public void Terminate()
    {
        if (!TerminateJobObject(job, 1))
            throw new Win32Exception(Marshal.GetLastWin32Error());
    }

    public void Dispose() { job.Dispose(); }
}
'@
}

$nodeCommand = Get-Command node -CommandType Application -ErrorAction Stop | Select-Object -First 1
$nodePath = $nodeCommand.Source
$bootstrap = "process.stdin.once('data', () => { process.stdin.pause(); import(require('node:url').pathToFileURL(process.argv[1]).href).catch(error => { console.error(error); process.exitCode = 1; }); });"
$arguments = @('-e', $bootstrap, $RuntimeRunner, '--project', $ProjectRoot, '--', '--no-window', '--audio-driver', 'Dummy', '--disable-mods', '--script', "res://mods-unpacked/Yoko-NetPotatoProbe/verification/$TestScript")
$maximumOutputCharacters = 262144
$process = [System.Diagnostics.Process]::new()
$process.StartInfo.FileName = $nodePath
$process.StartInfo.UseShellExecute = $false
$process.StartInfo.RedirectStandardOutput = $true
$process.StartInfo.RedirectStandardError = $true
$process.StartInfo.RedirectStandardInput = $true
foreach ($argument in $arguments) {
    $process.StartInfo.ArgumentList.Add($argument)
}

$stdoutBuffer = [char[]]::new(4096)
$stderrBuffer = [char[]]::new(4096)
$stdoutText = [System.Text.StringBuilder]::new()
$stderrText = [System.Text.StringBuilder]::new()
$stdoutClosed = $false
$stderrClosed = $false
$stdoutReadTask = $null
$stderrReadTask = $null
$timedOut = $false
$outputLimitExceeded = $false
$terminationRequested = $false
$processStarted = $false
$job = $null

function Stop-TestProcessTree {
    $job.Terminate()
}

try {
    $job = [NetPotatoTestJob]::new()
    if (-not $process.Start()) {
        throw 'Could not start the configured Godot project runner.'
    }
    $processStarted = $true
    $job.Assign($process.Handle)
    $process.StandardInput.WriteLine('start')
    $process.StandardInput.Close()
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    $stdoutReadTask = $process.StandardOutput.ReadAsync($stdoutBuffer, 0, $stdoutBuffer.Length)
    $stderrReadTask = $process.StandardError.ReadAsync($stderrBuffer, 0, $stderrBuffer.Length)
    while (-not ($process.HasExited -and $stdoutClosed -and $stderrClosed)) {
        if (-not $terminationRequested -and [DateTime]::UtcNow -ge $deadline) {
            $timedOut = $true
            $terminationRequested = $true
            $killDeadline = [DateTime]::UtcNow.AddSeconds(5)
            Stop-TestProcessTree
        }
        if (-not $terminationRequested -and $stdoutReadTask.IsCompleted) {
            $charactersRead = $stdoutReadTask.Result
            if ($charactersRead -eq 0) {
                $stdoutClosed = $true
            }
            else {
                $remainingCharacters = [Math]::Max(0, $maximumOutputCharacters - $stdoutText.Length - $stderrText.Length)
                $capturedCharacters = [Math]::Min($remainingCharacters, $charactersRead)
                if ($capturedCharacters -gt 0) {
                    [void]$stdoutText.Append($stdoutBuffer, 0, $capturedCharacters)
                }
                if ($capturedCharacters -lt $charactersRead) {
                    $outputLimitExceeded = $true
                }
                $stdoutReadTask = $process.StandardOutput.ReadAsync($stdoutBuffer, 0, $stdoutBuffer.Length)
            }
        }
        elseif ($terminationRequested -and $stdoutReadTask.IsCompleted) {
            if ($stdoutReadTask.Result -eq 0) {
                $stdoutClosed = $true
            }
            else {
                $stdoutReadTask = $process.StandardOutput.ReadAsync($stdoutBuffer, 0, $stdoutBuffer.Length)
            }
        }
        if (-not $terminationRequested -and $stderrReadTask.IsCompleted) {
            $charactersRead = $stderrReadTask.Result
            if ($charactersRead -eq 0) {
                $stderrClosed = $true
            }
            else {
                $remainingCharacters = [Math]::Max(0, $maximumOutputCharacters - $stdoutText.Length - $stderrText.Length)
                $capturedCharacters = [Math]::Min($remainingCharacters, $charactersRead)
                if ($capturedCharacters -gt 0) {
                    [void]$stderrText.Append($stderrBuffer, 0, $capturedCharacters)
                }
                if ($capturedCharacters -lt $charactersRead) {
                    $outputLimitExceeded = $true
                }
                $stderrReadTask = $process.StandardError.ReadAsync($stderrBuffer, 0, $stderrBuffer.Length)
            }
        }
        elseif ($terminationRequested -and $stderrReadTask.IsCompleted) {
            if ($stderrReadTask.Result -eq 0) {
                $stderrClosed = $true
            }
            else {
                $stderrReadTask = $process.StandardError.ReadAsync($stderrBuffer, 0, $stderrBuffer.Length)
            }
        }
        if (-not $terminationRequested -and $outputLimitExceeded) {
            $terminationRequested = $true
            $killDeadline = [DateTime]::UtcNow.AddSeconds(5)
            Stop-TestProcessTree
        }
        if ($terminationRequested -and [DateTime]::UtcNow -ge $killDeadline -and
            -not ($process.HasExited -and $stdoutClosed -and $stderrClosed)) {
            $text = $stdoutText.ToString() + "`n" + $stderrText.ToString()
            $text | Write-Output
            throw "Godot test '$TestScript' did not stop after process-tree termination was requested."
        }
        Start-Sleep -Milliseconds 10
    }
    $process.WaitForExit()
    $exitCode = $process.ExitCode

    $text = $stdoutText.ToString() + "`n" + $stderrText.ToString()
    $text | Write-Output
    if ($timedOut) {
        throw "Godot test '$TestScript' timed out after $TimeoutSeconds seconds."
    }
    if ($outputLimitExceeded) {
        throw "Godot test '$TestScript' exceeded its combined output limit."
    }

    if ($exitCode -ne 0) {
        throw "Godot test '$TestScript' exited with code $exitCode."
    }
    if ($text -match 'SCRIPT ERROR|Assertion failed|Parse Error|FAIL:') {
        throw "Godot test '$TestScript' reported a script or assertion failure."
    }
    if ($text -cnotmatch ('(?m)^' + [regex]::Escape($SuccessMarker) + '\r?$')) {
        throw "Godot test '$TestScript' did not emit its exact, line-anchored success marker."
    }
}
finally {
    if ($null -ne $job) {
        $job.Dispose()
    }
    if ($processStarted -and -not $process.HasExited) {
        $process.Kill($true)
        [void]$process.WaitForExit(5000)
    }
    $process.Dispose()
}
