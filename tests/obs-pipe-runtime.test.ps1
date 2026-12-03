$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$windowsPowerShell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$tokens = $null
$errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'EmbeddedBridge.ps1'), [ref]$tokens, [ref]$errors)
$productionFunction = $ast.Find({
  param($node)
  $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Read-ObsPluginPayload'
}, $true)
if ($null -eq $productionFunction) { throw 'Cannot locate Read-ObsPluginPayload.' }

function Invoke-ObsPipeCase {
  param([ValidateSet('stalled-header', 'stalled-body', 'healthy')][string]$Mode)
  $pipeName = 'FreakShow.RuntimeTest.' + [Guid]::NewGuid().ToString('N')
  $server = [IO.Pipes.NamedPipeServerStream]::new($pipeName, [IO.Pipes.PipeDirection]::InOut, 1, [IO.Pipes.PipeTransmissionMode]::Byte, [IO.Pipes.PipeOptions]::Asynchronous)
  $child = $null
  try {
    # Only the pipe-name literal changes. In particular, the production timeout,
    # command encoding, read loops and cancellation behavior remain unchanged.
    $worker = $productionFunction.Extent.Text.Replace('FreakShow.OBS.v1', $pipeName) + @'

$payload = Read-ObsPluginPayload -Command LIST -MaxLength 1024
if ($null -eq $payload) { [Console]::Write('EMPTY') }
else { [Console]::Write([Convert]::ToBase64String([byte[]]$payload)) }
'@
    $arguments = '-NoProfile -NonInteractive -EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($worker))
    $start = [Diagnostics.ProcessStartInfo]::new($windowsPowerShell, $arguments)
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $accept = $server.BeginWaitForConnection($null, $null)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $child = [Diagnostics.Process]::Start($start)
    if (-not $accept.AsyncWaitHandle.WaitOne([int][Math]::Max(1, 2000 - $watch.ElapsedMilliseconds))) {
      throw 'Isolated worker did not connect.'
    }
    $server.EndWaitForConnection($accept)
    $command = [byte[]]::new(4)
    $read = $server.ReadAsync($command, 0, $command.Length)
    if (-not $read.Wait([int][Math]::Max(1, 2000 - $watch.ElapsedMilliseconds))) { throw 'Worker did not send its command.' }
    if ($read.GetAwaiter().GetResult() -ne 4 -or [Text.Encoding]::ASCII.GetString($command) -ne 'LIST') { throw 'Unexpected pipe command.' }

    $payload = [Text.Encoding]::UTF8.GetBytes('{"scenes":[{"id":"test","name":"Isolated scene"}]}')
    if ($Mode -eq 'stalled-body' -or $Mode -eq 'healthy') {
      $length = [BitConverter]::GetBytes([int]$payload.Length)
      $server.Write($length, 0, 2)
      $server.Write($length, 2, 2)
      if ($Mode -eq 'stalled-body') { $server.Write($payload, 0, 3) }
      else { $server.Write($payload, 0, $payload.Length) }
      $server.Flush()
    }
    # The peer stays connected and sends no more bytes. A controller-side bound
    # can kill only this test's own worker even when the baseline read hangs.
    if (-not $child.WaitForExit([int][Math]::Max(1, 2000 - $watch.ElapsedMilliseconds))) {
      throw 'Production pipe read stayed pending beyond its 750ms deadline (worker bound: 2000ms).'
    }
    $output = $child.StandardOutput.ReadToEnd().Trim()
    $stderr = $child.StandardError.ReadToEnd()
    if ($child.ExitCode -ne 0) { throw ('Isolated worker failed: ' + $stderr) }
    $expected = if ($Mode -eq 'healthy') { [Convert]::ToBase64String($payload) } else { 'EMPTY' }
    if ($output -ne $expected) { throw ('Unexpected payload result: ' + $output) }
  } finally {
    if ($child -and -not $child.HasExited) { $child.Kill(); $child.WaitForExit() }
    if ($child) { $child.Dispose() }
    $server.Dispose()
  }
}

$failures = @()
foreach ($mode in @('stalled-header', 'stalled-body', 'healthy')) {
  try { Invoke-ObsPipeCase $mode; Write-Host ('PASS OBS pipe ' + $mode) }
  catch { $failures += $mode; Write-Host ('FAIL OBS pipe ' + $mode + ': ' + $_.Exception.Message) }
}
if ($failures.Count -gt 0) { throw ('OBS pipe runtime tests failed: ' + ($failures -join ', ')) }
