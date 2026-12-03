param(
  [Parameter(Mandatory = $true)][string]$Zig,
  [Parameter(Mandatory = $true)][string]$ObsSource,
  [Parameter(Mandatory = $true)][string]$ObsBinaryDirectory,
  [Parameter(Mandatory = $true)][string]$OutputDirectory,
  [string]$TurboJpegRoot = $env:FREAKSHOW_TURBOJPEG_ROOT
)

$ErrorActionPreference = 'Stop'
$Zig = (Resolve-Path -LiteralPath $Zig).Path
$ObsSource = (Resolve-Path -LiteralPath $ObsSource).Path
$ObsBinaryDirectory = (Resolve-Path -LiteralPath $ObsBinaryDirectory).Path
. (Join-Path $PSScriptRoot 'Read-PE.ps1')
$configHeader = Join-Path $ObsSource 'libobs/obs-config.h'
$header = Get-Content -LiteralPath $configHeader -Raw
$parts = foreach ($part in @('MAJOR', 'MINOR', 'PATCH')) {
  $match = [regex]::Match($header, "(?m)^#define LIBOBS_API_$($part)_VER\s+(\d+)")
  if (!$match.Success) { throw "Missing OBS API version in $configHeader" }
  $match.Groups[1].Value
}
$sdkVersion = $parts -join '.'
$obsDll = Join-Path $ObsBinaryDirectory 'obs.dll'
$binaryVersion = (Get-Item -LiteralPath $obsDll).VersionInfo.FileVersion
if ($sdkVersion -ne $binaryVersion) {
  throw "OBS version mismatch: SDK $sdkVersion; runtime $binaryVersion"
}
if (-not $TurboJpegRoot) { throw 'Set -TurboJpegRoot to the extracted official libjpeg-turbo 3.2.0 gcc-x64 package.' }
$TurboJpegRoot = (Resolve-Path -LiteralPath $TurboJpegRoot).Path
$jpegLibrary = Join-Path $TurboJpegRoot 'lib/libturbojpeg.dll.a'
$jpegDll = Join-Path $TurboJpegRoot 'bin/libturbojpeg.dll'
if (-not (Test-Path -LiteralPath $jpegLibrary -PathType Leaf) -or -not (Test-Path -LiteralPath $jpegDll -PathType Leaf)) { throw 'Missing x64 libturbojpeg library' }
if ((Get-FileHash (Join-Path $TurboJpegRoot 'include/turbojpeg.h')).Hash -ne (Get-FileHash (Join-Path $PSScriptRoot 'vendor/libjpeg-turbo/turbojpeg.h')).Hash) { throw 'libjpeg-turbo header does not match the reviewed 3.2.0 header' }
$zigVersion = (& $Zig version | Out-String).Trim()
if ($LASTEXITCODE -ne 0) { throw 'Could not identify the Zig compiler' }
$output = [IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Path $output -Force | Out-Null

# OBS generates this header with CMake. These values describe a stable release.
@'
#pragma once
#define OBS_RELEASE_CANDIDATE 0
#define OBS_BETA 0
'@ | Set-Content -LiteralPath (Join-Path $output 'obsconfig.h') -Encoding ASCII

$symbols = @{
  'obs' = @(
    'obs_source_dec_showing', 'obs_source_release', 'obs_source_get_ref', 'obs_source_inc_showing',
    'obs_source_get_width', 'obs_source_get_height', 'gs_texrender_create', 'gs_stagesurface_destroy',
    'gs_stagesurface_create', 'gs_texrender_reset', 'gs_texrender_begin', 'gs_clear',
    'gs_viewport_push', 'gs_projection_push', 'gs_blend_state_push', 'gs_set_viewport', 'gs_ortho',
    'gs_blend_function', 'obs_source_video_render', 'gs_blend_state_pop', 'gs_projection_pop',
    'gs_viewport_pop', 'gs_texrender_end', 'gs_stage_texture', 'gs_texrender_get_texture',
    'obs_get_source_by_uuid', 'obs_source_get_type', 'obs_source_is_group', 'obs_enter_graphics',
    'gs_stagesurface_map', 'obs_leave_graphics', 'gs_stagesurface_unmap',
    'obs_source_get_uuid', 'obs_source_get_name', 'obs_data_create', 'obs_data_set_string',
    'obs_data_array_push_back', 'obs_data_release', 'obs_data_array_create', 'obs_enum_scenes',
    'obs_data_set_array', 'obs_data_get_json', 'obs_data_array_release', 'blog',
    'obs_add_tick_callback', 'obs_remove_tick_callback', 'gs_texrender_destroy',
    'obs_get_proc_handler', 'proc_handler_call', 'calldata_get_data', 'calldata_set_data', 'bfree',
    'obs_data_get_string', 'obs_data_get_int', 'obs_data_get_bool', 'obs_data_set_int', 'obs_data_set_bool',
    'obs_data_first', 'obs_data_item_next', 'obs_data_item_release', 'obs_data_item_get_name',
    'obs_data_item_gettype', 'obs_data_item_numtype', 'obs_data_item_get_string',
    'obs_data_item_get_int', 'obs_data_item_get_bool', 'obs_source_removed',
    'obs_get_locale', 'obs_module_get_config_path', 'os_mkdirs',
    'obs_data_create_from_json_file_safe', 'obs_data_save_json_safe', 'obs_data_set_default_string', 'obs_data_set_default_int',
    'obs_register_source_s', 'obs_source_create_private', 'obs_source_update',
    'obs_properties_create', 'obs_properties_set_flags', 'obs_properties_get', 'obs_properties_add_text',
    'obs_properties_add_int', 'obs_properties_add_list', 'obs_property_list_add_string',
    'obs_property_list_item_disable', 'obs_property_set_modified_callback', 'obs_property_set_visible',
    'obs_property_text_set_info_type', 'obs_property_text_set_info_word_wrap'
  )
  'zlib' = @('compress2', 'crc32')
  'obs-frontend-api' = @('obs_frontend_add_tools_menu_item','obs_frontend_open_source_properties')
}
$runtime = @{}
foreach ($dll in @('obs', 'zlib', 'obs-frontend-api')) {
  $binary = Join-Path $ObsBinaryDirectory "$dll.dll"
  $pe = Get-FreakShowPeExports -Path $binary
  if ($pe.machine -ne 0x8664) { throw "Expected Windows x64 runtime: $binary" }
  foreach ($symbol in $symbols[$dll]) {
    if ($pe.exports -cnotcontains $symbol) { throw "Missing runtime export $symbol in $binary" }
  }
  $runtime[$dll] = @{ path = $binary; sha256 = (Get-FileHash $binary -Algorithm SHA256).Hash }
}
$imports = foreach ($dll in @('obs', 'zlib', 'obs-frontend-api')) {
  $def = Join-Path $output "$dll.def"
  $lib = Join-Path $output "lib$dll.a"
  (@("LIBRARY $dll.dll", 'EXPORTS') + $symbols[$dll]) | Set-Content -LiteralPath $def -Encoding ASCII
  & $Zig dlltool -m i386:x86-64 -d $def -l $lib
  if ($LASTEXITCODE -ne 0) { throw "Import library failed: $dll" }
  $lib
}

$dllPath = Join-Path $output 'freakshow-obs.dll'
$buildArgs = @(
  'cc', '-target', 'x86_64-windows-gnu', '-std=c11', '-shared', '-O2', '-Wall', '-Wextra', '-Werror',
  '-I', (Join-Path $ObsSource 'libobs'), '-I', $output,
  '-I', (Join-Path $PSScriptRoot 'vendor/libjpeg-turbo'),
  (Join-Path $PSScriptRoot 'freakshow-obs.c'), (Join-Path $PSScriptRoot 'freakshow-stream.c'), (Join-Path $PSScriptRoot 'freakshow-connection.c')
) + $imports + @($jpegLibrary, '-ladvapi32', '-lws2_32', '-liphlpapi', '-o', $dllPath)
& $Zig @buildArgs
if ($LASTEXITCODE -ne 0) { throw 'OBS plugin build failed.' }
Copy-Item -LiteralPath $jpegDll -Destination (Join-Path $output 'libturbojpeg.dll') -Force
$built = Get-FreakShowPeExports -Path $dllPath
if ($built.machine -ne 0x8664) { throw 'Built plugin is not Windows x64' }
foreach ($symbol in @('obs_module_load', 'obs_module_unload', 'obs_module_post_load', 'obs_module_ver', 'obs_module_set_pointer')) {
  if ($built.exports -cnotcontains $symbol) { throw "Built plugin is missing $symbol" }
}
$sdkCommit = $null
if ((Test-Path (Join-Path $ObsSource '.git')) -and (Get-Command git -ErrorAction SilentlyContinue)) {
  $sdkCommit = (& git -C $ObsSource rev-parse HEAD | Out-String).Trim()
  if ($LASTEXITCODE -ne 0) { throw 'Could not identify OBS SDK commit' }
}
$report = [ordered]@{
  schema = 1
  pluginVersion = '2.1.0'
  builtAtUtc = [DateTime]::UtcNow.ToString('o')
  compiler = @{ version = $zigVersion; path = $Zig; sha256 = (Get-FileHash $Zig -Algorithm SHA256).Hash }
  sdk = @{ version = $sdkVersion; commit = $sdkCommit; path = $ObsSource; configHeaderSha256 = (Get-FileHash $configHeader -Algorithm SHA256).Hash }
  source = @{ path = (Join-Path $PSScriptRoot 'freakshow-obs.c'); sha256 = (Get-FileHash (Join-Path $PSScriptRoot 'freakshow-obs.c') -Algorithm SHA256).Hash }
  sourceFiles = @{}
  turboJpeg = @{version='3.2.0';linkage='dynamic';sha256=(Get-FileHash $jpegDll).Hash;packageSha256='5a71ea596c573ea3b44c8e7b5e78613d3a28dc9490dc714e7222c9f63f55e454';url='https://github.com/libjpeg-turbo/libjpeg-turbo/releases/download/3.2.0/libjpeg-turbo-3.2.0-gcc-x64.exe'}
  runtime = $runtime
  imports = $symbols
  result = @{ architecture = 'x86_64-windows'; path = $dllPath; sha256 = (Get-FileHash $dllPath -Algorithm SHA256).Hash; exports = $built.exports }
  liveObsApplicationTest = 'Not performed; build and isolated native tests do not install the plugin in OBS.'
}
foreach ($file in @(Get-ChildItem -LiteralPath $PSScriptRoot -File | Where-Object { $_.Extension -in @('.c','.h','.ps1') }) + @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'vendor') -Recurse -File)) {
  $relative = $file.FullName.Substring($PSScriptRoot.Length + 1).Replace('\','/')
  $report.sourceFiles[$relative] = (Get-FileHash $file.FullName).Hash
}
$report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $output 'build-report.json') -Encoding UTF8
Write-Host "OBS plugin built: $dllPath"
Write-Host "Verified OBS $sdkVersion runtime exports; build-report.json written."
