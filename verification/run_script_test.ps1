#Requires -Version 7.0
param(
    [Parameter(Mandatory = $true)][string]$ProjectRoot,
    [Parameter(Mandatory = $true)][string]$RuntimeRunner,
    [Parameter(Mandatory = $true)][string]$TestScript,
    [Parameter(Mandatory = $true)][string]$SuccessMarker
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = (Resolve-Path -LiteralPath $ProjectRoot).Path
$RuntimeRunner = (Resolve-Path -LiteralPath $RuntimeRunner).Path

if ($TestScript -notmatch '^[a-zA-Z0-9_-]+\.gd$') {
    throw "Expected a GDScript filename, got '$TestScript'."
}

$output = & node $RuntimeRunner --project $ProjectRoot -- --no-window --audio-driver Dummy --disable-mods --script "res://mods-unpacked/Yoko-NetPotatoProbe/verification/$TestScript" 2>&1
$exitCode = $LASTEXITCODE
$text = $output -join "`n"
$output | Write-Output

if ($exitCode -ne 0) {
    throw "Godot test '$TestScript' exited with code $exitCode."
}
if ($text -match 'SCRIPT ERROR|Assertion failed|Parse Error|FAIL:') {
    throw "Godot test '$TestScript' reported a script or assertion failure."
}
if ($text -notmatch [regex]::Escape($SuccessMarker)) {
    throw "Godot test '$TestScript' did not emit its expected success marker."
}
