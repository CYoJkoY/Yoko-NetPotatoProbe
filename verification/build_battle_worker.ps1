$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$compiler = Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
$dist = [IO.Directory]::CreateDirectory((Join-Path $root 'dist'))
$output = Join-Path $dist.FullName 'NetPotato.Battle.exe'
if ((Test-Path -LiteralPath $output) -or (Test-Path -LiteralPath "$output.sha256")) {
    throw 'Move the previous worker and checksum out of dist before building.'
}
& $compiler /nologo /target:winexe /optimize+ /warnaserror+ "/out:$output" (Join-Path $root 'managed/BattleWorker.cs.txt')
if ($LASTEXITCODE -ne 0) { throw 'Battle worker compilation failed' }
$hash = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText("$output.sha256", "$hash  NetPotato.Battle.exe`n", [Text.Encoding]::ASCII)
Write-Host "$hash  NetPotato.Battle.exe"
