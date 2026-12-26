$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$root = Split-Path $PSScriptRoot -Parent
$manifest = Get-Content -LiteralPath (Join-Path $root 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$modId = "$($manifest.namespace)-$($manifest.name)"
if ((Split-Path $root -Leaf) -cne $modId -or $manifest.version_number -notmatch '^\d+\.\d+\.\d+$') {
    throw 'Unexpected Mod folder or version'
}
$dist = [IO.Directory]::CreateDirectory((Join-Path $root 'dist'))
$output = Join-Path $dist.FullName "$modId-$($manifest.version_number)-test.zip"
if (Test-Path -LiteralPath $output) {
    Remove-Item -LiteralPath $output -Force
}
$paths = @('manifest.json', 'mod_main.gd', 'README.md', 'steam_api_inventory.gd',
    'verification/private_lobby_spike.gd', 'verification/room_evidence.gd',
    'verification/steam_client_probe.gd', 'verification/steam_tree_smoke.gd')
foreach ($folder in 'extensions', 'run', 'session', 'ui') {
    $paths += Get-ChildItem -LiteralPath (Join-Path $root $folder) -File | Where-Object {
        $_.Extension -in '.gd', '.tscn' -and $_.Name -notlike '*_tests.gd'
    } | ForEach-Object { "$folder/$($_.Name)" }
}
$archive = [IO.Compression.ZipFile]::Open($output, [IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($relative in ($paths | Sort-Object)) {
        $entry = $archive.CreateEntry("mods-unpacked/$modId/$relative")
        $entry.LastWriteTime = [DateTimeOffset]::Parse('2000-01-01T00:00:00Z')
        $inputStream = [IO.File]::OpenRead((Join-Path $root $relative))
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
    if ($archive.Entries.Count -ne $paths.Count) { throw 'Unexpected file count' }
    foreach ($relative in $paths) {
        $stream = $archive.GetEntry("mods-unpacked/$modId/$relative").Open()
        try {
            $expected = Get-FileHash -LiteralPath (Join-Path $root $relative) -Algorithm SHA256
            if ((Get-FileHash -InputStream $stream -Algorithm SHA256).Hash -ne $expected.Hash) {
                throw "Content mismatch: $relative"
            }
        } finally {
            $stream.Dispose()
        }
    }
} finally {
    $archive.Dispose()
}
Write-Host "Verified $($paths.Count) files"
Get-FileHash -LiteralPath $output -Algorithm SHA256
