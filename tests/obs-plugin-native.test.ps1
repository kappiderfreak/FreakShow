param(
  [string]$Zig = $env:FREAKSHOW_ZIG,
  [string]$ObsSource = $env:FREAKSHOW_OBS_SDK,
  [string]$ObsBinaryDirectory = $env:FREAKSHOW_OBS_BIN,
  [string]$BuildDirectory = $env:FREAKSHOW_OBS_BUILD
)
function Invoke-CheckedObsTestProcess {
  param([string]$FilePath, [string]$Arguments, [string]$WorkingDirectory,
    [int]$TimeoutMilliseconds, [string]$StdoutPath, [string]$StderrPath, [string]$FailureLabel)
  $process = New-Object System.Diagnostics.Process
  $process.StartInfo.FileName = $FilePath
  $process.StartInfo.Arguments = $Arguments
  $process.StartInfo.WorkingDirectory = $WorkingDirectory
  $process.StartInfo.UseShellExecute = $false
  $process.StartInfo.CreateNoWindow = $true
  $process.StartInfo.RedirectStandardOutput = $true
  $process.StartInfo.RedirectStandardError = $true
  try {
    # Own the process handle from Start onward; Windows PowerShell 5.1's
    # Start-Process -PassThru can otherwise lose a fast child's exit code.
    if (!$process.Start()) { throw "$FailureLabel could not start" }
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    if (!$process.WaitForExit($TimeoutMilliseconds)) {
      $process.Kill()
      $process.WaitForExit(5000) | Out-Null
      throw "$FailureLabel exceeded $TimeoutMilliseconds milliseconds"
    }
    $exitCode = $process.ExitCode
    $stdoutText = $stdoutTask.GetAwaiter().GetResult()
    $stderrText = $stderrTask.GetAwaiter().GetResult()
    [IO.File]::WriteAllText($StdoutPath, $stdoutText)
    [IO.File]::WriteAllText($StderrPath, $stderrText)
    Write-Output $stdoutText
    Write-Output $stderrText
    if ($null -eq $exitCode) { throw "$FailureLabel did not provide an exit code" }
    if ($exitCode -ne 0) { throw "$FailureLabel failed: $exitCode" }
  } finally {
    $process.Dispose()
  }
}
$ErrorActionPreference = 'Stop'
if (!$Zig -or !$ObsSource -or !$ObsBinaryDirectory -or !$BuildDirectory) {
  Write-Host 'OBS native integration: SKIPPED (set FREAKSHOW_ZIG, FREAKSHOW_OBS_SDK, FREAKSHOW_OBS_BIN, FREAKSHOW_OBS_BUILD)'
  exit 0
}
$root = Split-Path -Parent $PSScriptRoot
$BuildDirectory = [IO.Path]::GetFullPath($BuildDirectory)
$def = Join-Path $BuildDirectory 'native-test-obs.def'
$lib = Join-Path $BuildDirectory 'libnative-test-obs.a'
$zdef = Join-Path $BuildDirectory 'native-test-zlib.def'
$zlib = Join-Path $BuildDirectory 'libnative-test-zlib.a'
(Get-Content (Join-Path $BuildDirectory 'obs.def')) + @(
  'obs_properties_get_flags','obs_properties_destroy','obs_property_int_min','obs_property_int_max','obs_property_list_item_count','obs_property_list_item_string',
  'obs_startup', 'obs_shutdown', 'obs_scene_create', 'obs_scene_get_source', 'obs_scene_release', 'base_set_log_handler', 'obs_source_remove'
) | Set-Content -LiteralPath $def -Encoding ASCII
@('LIBRARY zlib.dll', 'EXPORTS', 'uncompress') | Set-Content -LiteralPath $zdef -Encoding ASCII
& $Zig dlltool -m i386:x86-64 -d $def -l $lib
if ($LASTEXITCODE -ne 0) { throw 'Native test OBS import library failed' }
& $Zig dlltool -m i386:x86-64 -d $zdef -l $zlib
if ($LASTEXITCODE -ne 0) { throw 'Native test zlib import library failed' }
$exe = Join-Path $BuildDirectory 'obs-plugin-native-test.exe'
& $Zig cc -target x86_64-windows-gnu -O2 -Wall -Wextra -Werror `
  -I (Join-Path $ObsSource 'libobs') -I $BuildDirectory `
  (Join-Path $PSScriptRoot 'obs-plugin-native.test.c') $lib $zlib `
  (Join-Path $root 'obs-plugin/freakshow-stream.c') -I (Join-Path $root 'obs-plugin/vendor/libjpeg-turbo') `
  (Join-Path $env:FREAKSHOW_TURBOJPEG_ROOT 'lib/libturbojpeg.dll.a') `
  (Join-Path $BuildDirectory 'libzlib.a') (Join-Path $BuildDirectory 'libobs-frontend-api.a') -ladvapi32 -lws2_32 -liphlpapi -o $exe
if ($LASTEXITCODE -ne 0) { throw 'Native OBS integration test build failed' }
$previousPath = $env:PATH
try {
  # Windows resolves the real OBS runtime dependencies without copying them.
  $env:PATH = $ObsBinaryDirectory + [IO.Path]::PathSeparator + $previousPath
  Invoke-CheckedObsTestProcess -FilePath $exe -WorkingDirectory $BuildDirectory -Arguments '' `
    -TimeoutMilliseconds 20000 -StdoutPath (Join-Path $BuildDirectory 'native-test.stdout.txt') `
    -StderrPath (Join-Path $BuildDirectory 'native-test.stderr.txt') -FailureLabel 'Native OBS integration test'
} finally {
  $env:PATH = $previousPath
}
