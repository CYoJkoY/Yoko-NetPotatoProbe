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

if ([string]::IsNullOrWhiteSpace($SuccessMarker) -or $SuccessMarker.Contains("`n") -or $SuccessMarker.Contains("`r")) {
    throw 'SuccessMarker must be a non-empty, single-line fixture completion message.'
}

if ($TestScript -notmatch '^[a-zA-Z0-9_-]+\.gd$') {
    throw "Expected a GDScript filename, got '$TestScript'."
}

$checkoutRoot = Split-Path -Parent $PSScriptRoot
$loadedRoot = Join-Path $ProjectRoot 'mods-unpacked/Yoko-NetPotatoProbe'
$runtimeFiles = @('manifest.json', 'mod_main.gd', 'steam_api_inventory.gd')
foreach ($directory in @('extensions', 'run', 'session', 'ui', 'translations', 'verification')) {
    $runtimeFiles += Get-ChildItem -LiteralPath (Join-Path $checkoutRoot $directory) -File -Recurse |
        Where-Object { $_.FullName -ne $PSCommandPath } |
        ForEach-Object { [IO.Path]::GetRelativePath($checkoutRoot, $_.FullName) }
}
foreach ($relativePath in $runtimeFiles) {
    $sourceFile = Join-Path $checkoutRoot $relativePath
    $loadedFile = Join-Path $loadedRoot $relativePath
    if (-not (Test-Path -LiteralPath $loadedFile -PathType Leaf) -or
        (Get-FileHash -LiteralPath $sourceFile).Hash -ne (Get-FileHash -LiteralPath $loadedFile).Hash) {
        throw "Project loads a different checkout: '$relativePath'. Stage the reviewed runtime files at '$loadedRoot' before testing."
    }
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
if ($text -notmatch ('(?m)^' + [regex]::Escape($SuccessMarker) + '$')) {
    throw "Godot test '$TestScript' did not emit its exact, line-anchored success marker."
}
