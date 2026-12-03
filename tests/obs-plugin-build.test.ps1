param(
  [string]$Zig = $env:FREAKSHOW_ZIG,
  [string]$ObsSource = $env:FREAKSHOW_OBS_SDK,
  [string]$ObsBinaryDirectory = $env:FREAKSHOW_OBS_BIN,
  [string]$BuildDirectory = $env:FREAKSHOW_OBS_BUILD
)
$ErrorActionPreference = 'Stop'
if (!$Zig -or !$ObsSource -or !$ObsBinaryDirectory -or !$BuildDirectory) {
  Write-Host 'OBS build validation: SKIPPED (set FREAKSHOW_ZIG, FREAKSHOW_OBS_SDK, FREAKSHOW_OBS_BIN, FREAKSHOW_OBS_BUILD)'
  exit 0
}
$root = Split-Path -Parent $PSScriptRoot
$build = Join-Path $root 'obs-plugin/Build.ps1'
$fixture = Join-Path $BuildDirectory 'wrong-sdk'
New-Item (Join-Path $fixture 'libobs') -ItemType Directory -Force | Out-Null
@'
#define LIBOBS_API_MAJOR_VER 32
#define LIBOBS_API_MINOR_VER 0
#define LIBOBS_API_PATCH_VER 0
'@ | Set-Content (Join-Path $fixture 'libobs/obs-config.h') -Encoding ASCII
$rejected = $false
try {
  & $build -Zig $Zig -ObsSource $fixture -ObsBinaryDirectory $ObsBinaryDirectory -OutputDirectory $BuildDirectory
} catch {
  if ($_.Exception.Message -notlike '*OBS version mismatch*') { throw }
  $rejected = $true
}
if (!$rejected) { throw 'Build accepted headers for a different OBS version' }
& $build -Zig $Zig -ObsSource $ObsSource -ObsBinaryDirectory $ObsBinaryDirectory -OutputDirectory $BuildDirectory
$report = Get-Content (Join-Path $BuildDirectory 'build-report.json') -Raw | ConvertFrom-Json
if ($report.sdk.version -ne (Get-Item (Join-Path $ObsBinaryDirectory 'obs.dll')).VersionInfo.FileVersion) {
  throw 'Build report does not match the installed OBS version'
}
if ($report.result.sha256 -ne (Get-FileHash $report.result.path -Algorithm SHA256).Hash) {
  throw 'Build report does not identify the generated DLL'
}
if ($report.imports.obs.Count -lt 40 -or $report.imports.zlib.Count -ne 2) {
  throw 'Build did not verify the required runtime imports'
}
Write-Host 'OBS build: mismatched SDK rejected; matching SDK, runtime imports, x64 DLL and artifact hash verified'
