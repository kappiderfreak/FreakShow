param(
  [string]$Zig = $env:FREAKSHOW_ZIG,
  [string]$ObsSource = $env:FREAKSHOW_OBS_SDK,
  [string]$ObsBinaryDirectory = $env:FREAKSHOW_OBS_BIN,
  [string]$BuildDirectory = $env:FREAKSHOW_OBS_BUILD,
  [switch]$RunGpu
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
if ((!$RunGpu -and $env:FREAKSHOW_OBS_GPU -ne '1') -or !$Zig -or !$ObsSource -or !$ObsBinaryDirectory -or !$BuildDirectory) {
  Write-Host 'OBS GPU integration: SKIPPED (explicit -RunGpu or FREAKSHOW_OBS_GPU=1 and native build paths required)'
  exit 0
}
$BuildDirectory = [IO.Path]::GetFullPath($BuildDirectory)
$dataDirectory = (Join-Path (Split-Path (Split-Path $ObsBinaryDirectory -Parent) -Parent) 'data/libobs') + '/'
$graphics = Join-Path $ObsBinaryDirectory 'libobs-d3d11.dll'
if (!(Test-Path $graphics) -or !(Test-Path (Join-Path $dataDirectory 'default.effect'))) {
  throw 'Installed D3D11 runtime or libobs effect files are missing'
}
$def = Join-Path $BuildDirectory 'gpu-test-obs.def'
$lib = Join-Path $BuildDirectory 'libgpu-test-obs.a'
$zdef = Join-Path $BuildDirectory 'gpu-test-zlib.def'
$zlib = Join-Path $BuildDirectory 'libgpu-test-zlib.a'
(Get-Content (Join-Path $BuildDirectory 'obs.def')) + @(
  'obs_startup', 'obs_shutdown', 'obs_add_data_path', 'obs_reset_video', 'base_set_log_handler',
  'gs_get_device_type', 'obs_register_source_s', 'obs_source_create', 'obs_data_get_bool', 'obs_data_set_bool',
  'obs_scene_create', 'obs_scene_get_source', 'obs_scene_release', 'obs_scene_add', 'obs_sceneitem_set_pos',
  'obs_set_output_source', 'obs_get_output_source', 'obs_get_base_effect', 'gs_effect_set_vec4',
  'gs_effect_get_param_by_name', 'gs_effect_loop', 'gs_draw_sprite', 'obs_sceneitem_remove', 'obs_queue_task',
  'obs_source_remove', 'obs_open_module', 'obs_init_module', 'obs_post_load_modules'
  'gs_framebuffer_srgb_enabled', 'gs_enable_framebuffer_srgb'
) | Set-Content -LiteralPath $def -Encoding ASCII
@('LIBRARY zlib.dll', 'EXPORTS', 'uncompress') | Set-Content -LiteralPath $zdef -Encoding ASCII
& $Zig dlltool -m i386:x86-64 -d $def -l $lib
if ($LASTEXITCODE -ne 0) { throw 'GPU test OBS import library failed' }
& $Zig dlltool -m i386:x86-64 -d $zdef -l $zlib
if ($LASTEXITCODE -ne 0) { throw 'GPU test zlib import library failed' }
$isolated = Join-Path $BuildDirectory ('gpu-isolated-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($isolated)
$pipeHeader = Join-Path $isolated 'test-pipe.h'
$uniquePipe = 'FreakShow.OBS.GpuTest.' + [guid]::NewGuid().ToString('N')
$pipeDefine = '#define PIPE_NAME L"\\\\.\\pipe\\' + $uniquePipe + '"'
@($pipeDefine, '#define TEST_PIPE PIPE_NAME') | Set-Content -LiteralPath $pipeHeader -Encoding ASCII
$pluginRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'obs-plugin'
if (-not $env:FREAKSHOW_TURBOJPEG_ROOT) { throw 'Set FREAKSHOW_TURBOJPEG_ROOT for the V2 dependency' }
# Same production sources and imports, only an isolated pipe name. Never installed or packaged.
& $Zig cc -target x86_64-windows-gnu -shared -O2 -Wall -Wextra -Werror `
  -include $pipeHeader -I (Join-Path $ObsSource 'libobs') -I $BuildDirectory `
  -I (Join-Path $pluginRoot 'vendor/libjpeg-turbo') `
  (Join-Path $pluginRoot 'freakshow-obs.c') (Join-Path $pluginRoot 'freakshow-stream.c') (Join-Path $pluginRoot 'freakshow-connection.c') `
  $lib (Join-Path $BuildDirectory 'libzlib.a') (Join-Path $env:FREAKSHOW_TURBOJPEG_ROOT 'lib/libturbojpeg.dll.a') `
  (Join-Path $BuildDirectory 'libobs-frontend-api.a') -ladvapi32 -lws2_32 -liphlpapi -o (Join-Path $isolated 'freakshow-obs.dll')
if ($LASTEXITCODE -ne 0) { throw 'Isolated plugin build failed' }
Copy-Item -LiteralPath (Join-Path $BuildDirectory 'libturbojpeg.dll') -Destination $isolated
$exe = Join-Path $isolated 'obs-plugin-gpu-test.exe'
& $Zig cc -target x86_64-windows-gnu -O2 -Wall -Wextra -Werror `
  -include $pipeHeader -I (Join-Path $ObsSource 'libobs') -I $BuildDirectory `
  (Join-Path $PSScriptRoot 'obs-plugin-gpu.test.c') $lib $zlib -o $exe
if ($LASTEXITCODE -ne 0) { throw 'GPU OBS integration test build failed' }
$previousPath = $env:PATH
try {
  $env:PATH = $ObsBinaryDirectory + [IO.Path]::PathSeparator + $previousPath
  Invoke-CheckedObsTestProcess -FilePath $exe -WorkingDirectory $isolated `
    -Arguments ('"{0}" "{1}"' -f $graphics, $dataDirectory) -TimeoutMilliseconds 30000 `
    -StdoutPath (Join-Path $BuildDirectory 'gpu-test.stdout.txt') `
    -StderrPath (Join-Path $BuildDirectory 'gpu-test.stderr.txt') -FailureLabel 'GPU OBS integration test'
} finally {
  $env:PATH = $previousPath
}
