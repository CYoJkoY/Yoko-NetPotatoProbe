param(
    [string]$ReleaseTag,
    [string]$DistPath = (Join-Path $PSScriptRoot '../dist')
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$root = Split-Path $PSScriptRoot -Parent
$manifest = Get-Content -LiteralPath (Join-Path $root 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$modId = "$($manifest.namespace)-$($manifest.name)"
if ($modId -cne 'Yoko-NetPotatoProbe' -or $manifest.version_number -cnotmatch '^[0-9]+\.[0-9]+\.[0-9]+\z' -or
    [string]::IsNullOrWhiteSpace($manifest.description)) {
    throw 'Invalid Mod identity, version or description'
}
$fileName = "$modId-$($manifest.version_number)-test.zip"
if ($PSBoundParameters.ContainsKey('ReleaseTag')) {
    if ($ReleaseTag -cne "v$($manifest.version_number)") {
        throw "Tag must match manifest.json: expected v$($manifest.version_number)"
    }
    $fileName = "$($manifest.name)-$($manifest.version_number)-bundled.zip"
}
$rawImageSidecars = @('ui/icons/signal_states.png.import', 'ui/assets/invite_plus.svg.import', 'verification/artwork/signal_glyphs.png.import')
if (Get-ChildItem -LiteralPath $root -File -Filter '*.import' -Recurse | Where-Object {
    $_.FullName.Substring($root.Length + 1).Replace('\', '/') -cnotin $rawImageSidecars
} | Select-Object -First 1) {
    throw 'This script-only package now requires a Godot resource import step.'
}
$dist = Get-Item -LiteralPath $DistPath
$workerName = 'NetPotato.Battle.exe'
$worker = Join-Path $dist.FullName $workerName
$workerDigest = (Get-FileHash -LiteralPath $worker -Algorithm SHA256).Hash.ToLowerInvariant()
if ((Get-Content -LiteralPath "$worker.sha256" -Raw).Trim() -cne "$workerDigest  $workerName") {
    throw 'Worker checksum mismatch. Build and test the worker before packaging.'
}
$output = Join-Path $dist.FullName $fileName
if ((Test-Path -LiteralPath $output) -or (Test-Path -LiteralPath "$output.sha256")) {
    throw "Use a clean build directory. Refusing to replace $fileName or its checksum."
}
$paths = @('manifest.json', 'mod_main.gd', 'README.md', 'steam_api_inventory.gd',
	'docs/testing.md', 'docs/testing.zh-CN.md', 'docs/multi-link-plan.md',
	'verification/native_motion_interest_tests.gd',
    'verification/private_lobby_spike.gd', 'verification/room_evidence.gd',
    'verification/steam_client_probe.gd', 'verification/steam_tree_smoke.gd',
    'ui/icons/signal_states.png')
foreach ($folder in 'extensions', 'run', 'session', 'ui', 'translations') {
    $paths += Get-ChildItem -LiteralPath (Join-Path $root $folder) -File -Recurse | Where-Object {
        $_.Extension -in '.gd', '.tscn', '.csv', '.translation', '.svg', '.shader' -and $_.Name -notlike '*_tests.gd'
    } | ForEach-Object { $_.FullName.Substring($root.Length + 1).Replace('\', '/') }
}
foreach ($required in 'ui/private_lobby.tscn', 'ui/latency_indicator.gd', 'ui/icons/signal_states.png', 'ui/assets/invite_plus.svg', 'ui/assets/unknown_avatar.svg', 'ui/assets/seat_flow.shader', 'session/private_lobby_session.gd', 'run/live_wave.gd',
    'extensions/progress_data.gd', 'extensions/run_data.gd', 'extensions/challenge_service.gd') {
    if ($required -cnotin $paths) { throw "Missing runtime file: $required" }
}
$sources = @{
    "worker/$workerName" = $worker
    "worker/$workerName.sha256" = "$worker.sha256"
}
foreach ($relative in $paths) {
    $sources[$relative] = Join-Path $root $relative
}
$backend = 'session/battle_backend.gd'
$marker = 'const BUNDLED_SHA256 := ""'
$script = [IO.File]::ReadAllText($sources[$backend])
if ($script.Split($marker, [StringSplitOptions]::None).Length -ne 2) { throw 'Expected a single worker pin marker' }
$pinned = [Text.Encoding]::UTF8.GetBytes($script.Replace($marker, ('const BUNDLED_SHA256 := "{0}"' -f $workerDigest)))
$archive = [IO.Compression.ZipFile]::Open($output, [IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($relative in ($sources.Keys | Sort-Object)) {
        $entry = $archive.CreateEntry("mods-unpacked/$modId/$relative")
        $entry.LastWriteTime = [DateTimeOffset]::Parse('2000-01-01T00:00:00Z')
        $inputStream = if ($relative -eq $backend) { [IO.MemoryStream]::new($pinned) } else { [IO.File]::OpenRead($sources[$relative]) }
        $outputStream = $entry.Open()
        try {
            $inputStream.CopyTo($outputStream)
        } finally {
            $outputStream.Dispose()
            $inputStream.Dispose()
        }
    }
} finally {
    $archive.Dispose()
}
$archive = [IO.Compression.ZipFile]::OpenRead($output)
try {
    if ($archive.Entries.Count -ne $sources.Count) { throw 'Unexpected file count' }
    foreach ($relative in $sources.Keys) {
        $stream = $archive.GetEntry("mods-unpacked/$modId/$relative").Open()
        try {
            $expected = if ($relative -eq $backend) {
                [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($pinned))
            } else { (Get-FileHash -LiteralPath $sources[$relative] -Algorithm SHA256).Hash }
            if ((Get-FileHash -InputStream $stream -Algorithm SHA256).Hash -ne $expected) {
                throw "Content mismatch: $relative"
            }
        } finally {
            $stream.Dispose()
        }
    }
} finally {
    $archive.Dispose()
}
Write-Host "Verified $($sources.Count) files"
$digest = Get-FileHash -LiteralPath $output -Algorithm SHA256
if ($ReleaseTag) {
    [IO.File]::WriteAllText("$output.sha256", "$($digest.Hash.ToLowerInvariant())  $fileName`n", [Text.Encoding]::ASCII)
}
$digest
