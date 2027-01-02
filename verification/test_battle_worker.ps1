param([string]$DistPath = (Join-Path $PSScriptRoot '../dist'))

$ErrorActionPreference = 'Stop'
$dist = [IO.Path]::GetFullPath($DistPath)
$exe = Join-Path $dist 'NetPotato.Battle.exe'
$expected = (Get-Content -LiteralPath "$exe.sha256" -Raw).Trim()
if ($expected -ne "$((Get-FileHash $exe -Algorithm SHA256).Hash)  NetPotato.Battle.exe") {
    throw 'Worker checksum mismatch'
}
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
$worker = $null
$client = $null
try {
    $listener.Start()
    $nonce = [guid]::NewGuid().ToString('N')
    $worker = Start-Process -FilePath $exe -ArgumentList $listener.LocalEndpoint.Port,$nonce -PassThru -WindowStyle Hidden
    $connection = $listener.AcceptTcpClientAsync()
    if (!$connection.Wait(5000)) { throw 'Worker connection timed out' }
    $client = $connection.Result
    $client.ReceiveTimeout = 3000
    $stream = $client.GetStream()
    $reader = [IO.BinaryReader]::new($stream)
    $writer = [IO.BinaryWriter]::new($stream)
    if ([Text.Encoding]::ASCII.GetString($reader.ReadBytes(32)) -cne $nonce) { throw 'Worker handshake failed' }
    foreach ($size in 1, 319, 320, 4096, 262144) {
        $frame = [Text.Encoding]::ASCII.GetBytes('x' * $size)
        $writer.Write([int]$size)
        $writer.Write($frame)
        $length = $reader.ReadInt32()
        if ($size -lt 320 -and $length -eq 0) { continue }
        if ($length -le 0 -or $length + 4 -gt $size - [Math]::Max(64, [Math]::Ceiling($size / 10.0))) { throw 'Invalid compressed length or insufficient savings' }
        $bytes = $reader.ReadBytes($length)
        $inputStream = [IO.MemoryStream]::new($bytes)
        $decoder = [IO.Compression.GZipStream]::new($inputStream, [IO.Compression.CompressionMode]::Decompress)
        $result = [IO.MemoryStream]::new()
        $decoder.CopyTo($result)
        $decoder.Dispose()
        if (![Linq.Enumerable]::SequenceEqual($frame, $result.ToArray())) { throw 'Frame round trip failed' }
        $result.Dispose()
    }
    $random = [Random]::new(1947)
    $frame = [byte[]]::new(262144)
    $random.NextBytes($frame)
    $writer.Write([int]$frame.Length)
    $writer.Write($frame)
    if ($reader.ReadInt32() -ne 0) { throw 'Incompressible payload should use raw fallback' }
    $writer.Write([int]4096)
    $writer.Write([Text.Encoding]::ASCII.GetBytes('x' * 4096))
    $length = $reader.ReadInt32()
    if ($length -le 0 -or $reader.ReadBytes($length).Length -ne $length) { throw 'Worker failed after raw fallback' }
    $client.Close()
    if (!$worker.WaitForExit(3000) -or $worker.ExitCode -ne 0) { throw 'Worker did not exit cleanly' }
    Write-Host 'PASS: checksum, handshake, raw fallback, gzip round trip, socket shutdown'
} finally {
    if ($client) { $client.Dispose() }
    $listener.Stop()
    if ($worker) {
        if (!$worker.HasExited) { $worker.Kill(); $worker.WaitForExit() }
        $worker.Dispose()
    }
}
