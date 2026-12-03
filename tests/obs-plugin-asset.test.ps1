$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
& (Join-Path $root 'Test-ObsPluginAsset.ps1') -Root $root
# The validator must fail before packaging if the downloadable asset is absent.
$temp = Join-Path ([IO.Path]::GetTempPath()) ('freakshow-asset-test-'+[guid]::NewGuid().ToString('N'))
try {
  [void][IO.Directory]::CreateDirectory((Join-Path $temp 'app'))
  Copy-Item -LiteralPath (Join-Path $root 'app/obs-plugin-package.json') -Destination (Join-Path $temp 'app')
  $failed = $false
  try { & (Join-Path $root 'Test-ObsPluginAsset.ps1') -Root $temp } catch { $failed = $true }
  if (-not $failed) { throw 'Missing plugin asset was accepted' }
} finally {
  if ($temp.StartsWith([IO.Path]::GetTempPath(),[StringComparison]::OrdinalIgnoreCase)) { Remove-Item -LiteralPath $temp -Recurse -Force }
}
Write-Host 'OBS plugin asset: source provenance, binaries and missing package guard passed'
