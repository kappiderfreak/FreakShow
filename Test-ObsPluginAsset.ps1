param([string]$Root = $PSScriptRoot)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
function StreamHash($stream) {
  $sha = [Security.Cryptography.SHA256]::Create()
  try { return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-','').ToLowerInvariant() }
  finally { $sha.Dispose() }
}
$meta = Get-Content -LiteralPath (Join-Path $Root 'app/obs-plugin-package.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ($meta.schema -ne 1 -or $meta.asset -cne 'obs-plugin-package.zip' -or $meta.architecture -cne 'windows-x64' -or $meta.pluginVersion -notmatch '^\d+\.\d+\.\d+$' -or $meta.obsVersion -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid OBS package manifest' }
if ($meta.filename -cne ('FreakShow-OBS-Plugin-'+$meta.pluginVersion+'-OBS-'+$meta.obsVersion+'-windows-x64.zip')) { throw 'Invalid OBS package filename' }
$file = Get-Item -LiteralPath (Join-Path $Root ('app/'+$meta.asset))
if ($file.Length -ne $meta.size -or $file.Length -lt 1024 -or $file.Length -gt 16777216 -or (Get-FileHash -LiteralPath $file.FullName).Hash.ToLowerInvariant() -cne $meta.sha256) { throw 'OBS package size/hash mismatch' }
$zip = [IO.Compression.ZipFile]::OpenRead($file.FullName)
try {
  $entries = @{}
  foreach ($entry in $zip.Entries) {
    $name = $entry.FullName.Replace('\','/')
    if ($entries.ContainsKey($name) -or $name -match '(^/|:|(^|/)\.\.(/|$))' -or $name -notmatch '^(source/|licenses/|bin/64bit/libturbojpeg\.dll$|obs-plugins/64bit/freakshow-obs\.dll$|BUILD-INFO\.json$|README\.txt$|INSTALLATION\.txt$|COPYING$)') { throw ('Unexpected OBS package entry: '+$name) }
    $entries[$name] = $entry
  }
  $reader = [IO.StreamReader]::new($entries['BUILD-INFO.json'].Open())
  try { $info = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
  if ($info.pluginVersion -cne $meta.pluginVersion -or $info.obsVersion -cne $meta.obsVersion) { throw 'OBS package version mismatch' }
  foreach ($pair in @(@('obs-plugins/64bit/freakshow-obs.dll',$info.sha256),@('bin/64bit/libturbojpeg.dll',$info.jpegRuntimeSha256))) {
    $stream = $entries[$pair[0]].Open()
    try { if ((StreamHash $stream) -cne ([string]$pair[1]).ToLowerInvariant()) { throw ('OBS binary mismatch: '+$pair[0]) } } finally { $stream.Dispose() }
  }
  if (-not $info.sourceFiles.'freakshow-connection.c') { throw 'Missing OBS source provenance' }
  foreach ($property in $info.sourceFiles.PSObject.Properties) {
    $name = $property.Name
    if ($name -match '(^/|:|(^|/)\.\.(/|$))') { throw 'Invalid source path' }
    $expected = ([string]$property.Value).ToLowerInvariant()
    if ((Get-FileHash -LiteralPath (Join-Path $Root ('obs-plugin/'+$name))).Hash.ToLowerInvariant() -cne $expected) { throw ('Stale OBS package source: '+$name) }
    $stream = $entries['source/'+$name].Open()
    try { if ((StreamHash $stream) -cne $expected) { throw ('OBS packed source mismatch: '+$name) } } finally { $stream.Dispose() }
  }
} finally { $zip.Dispose() }
Write-Host ('OBS plugin asset verified: '+$meta.pluginVersion+' / OBS '+$meta.obsVersion)
