param(
  [Parameter(Mandatory = $true)]
  [ValidatePattern('^\d+\.\d+\.\d+$')]
  [string]$Version,
  [string]$Repository = 'kappiderfreak/FreakShow',
  [string]$OutputDirectory,
  [string]$ObsPluginBuildDirectory,
  [switch]$WriteRepositoryManifest
)

function New-FreakShowObsPackage {
  param([string]$Root,[string]$BuildDirectory,[string]$OutputDirectory,[string]$AppVersion)
  $report = Get-Content -LiteralPath (Join-Path $BuildDirectory 'build-report.json') -Raw | ConvertFrom-Json -ErrorAction Stop
  $source = Join-Path $Root 'obs-plugin'
  $dll = Join-Path $BuildDirectory 'freakshow-obs.dll'
  if ($report.schema -ne 1 -or [string]$report.sdk.version -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid OBS build report' }
  $sourceHash = (Get-FileHash -LiteralPath (Join-Path $source 'freakshow-obs.c') -Algorithm SHA256).Hash
  $dllHash = (Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash
  if ($sourceHash -cne ([string]$report.source.sha256).ToUpperInvariant() -or $dllHash -cne ([string]$report.result.sha256).ToUpperInvariant()) { throw 'OBS build does not match current source and DLL' }
  $pluginVersion = if ($report.pluginVersion) { [string]$report.pluginVersion } else { '1.0.0' }
  if ($pluginVersion -notin @('1.0.0','2.0.0','2.1.0')) { throw 'Unsupported OBS plugin version' }
  $sourceFiles = @('freakshow-obs.c','Build.ps1','Read-PE.ps1','COPYING')
  if ($pluginVersion -in @('2.0.0','2.1.0')) {
    $required = @('freakshow-obs.c','freakshow-stream.c','freakshow-stream.h','Build.ps1','Read-PE.ps1','vendor/obs-websocket-api.h','vendor/libjpeg-turbo/turbojpeg.h','vendor/libjpeg-turbo/LICENSE.md','vendor/libjpeg-turbo/README.ijg')
    if ($pluginVersion -eq '2.1.0') { $required += @('freakshow-connection.c','freakshow-connection.h') }
    foreach ($name in $required) {
      $property = $report.sourceFiles.PSObject.Properties[$name]
      if (-not $property -or (Get-FileHash -LiteralPath (Join-Path $source $name)).Hash -cne ([string]$property.Value).ToUpperInvariant()) { throw ('Stale or missing OBS source: ' + $name) }
    }
    $sourceFiles = @($required) + @('COPYING')
    if ((Get-FileHash -LiteralPath (Join-Path $BuildDirectory 'libturbojpeg.dll')).Hash -cne ([string]$report.turboJpeg.sha256).ToUpperInvariant()) { throw 'Stale OBS JPEG runtime' }
  }
  $output = [IO.Path]::GetFullPath($OutputDirectory).TrimEnd('\','/')
  [void][IO.Directory]::CreateDirectory($output)
  $stage = [IO.Path]::GetFullPath((Join-Path $output ('obs-package-stage-' + [guid]::NewGuid().ToString('N'))))
  if (-not $stage.StartsWith($output + [IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid OBS staging path' }
  $zipName = 'FreakShow-OBS-Plugin-' + $pluginVersion + '-OBS-' + $report.sdk.version + '-windows-x64.zip'
  $zipPath = Join-Path $output $zipName
  $binary = Join-Path $stage 'obs-plugins/64bit'
  $src = Join-Path $stage 'source'
  [void][IO.Directory]::CreateDirectory($binary)
  [void][IO.Directory]::CreateDirectory($src)
  Copy-Item -LiteralPath $dll -Destination (Join-Path $binary 'freakshow-obs.dll')
  if ($pluginVersion -in @('2.0.0','2.1.0')) {
    [void][IO.Directory]::CreateDirectory((Join-Path $stage 'bin/64bit'))
    [void][IO.Directory]::CreateDirectory((Join-Path $stage 'licenses/libjpeg-turbo'))
    Copy-Item -LiteralPath (Join-Path $BuildDirectory 'libturbojpeg.dll') -Destination (Join-Path $stage 'bin/64bit/libturbojpeg.dll')
    foreach ($name in @('LICENSE.md','README.ijg')) { Copy-Item -LiteralPath (Join-Path $source ('vendor/libjpeg-turbo/' + $name)) -Destination (Join-Path $stage ('licenses/libjpeg-turbo/' + $name)) }
  }
  foreach ($name in @('README.txt','COPYING')) { Copy-Item -LiteralPath (Join-Path $source $name) -Destination (Join-Path $stage $name) }
  foreach ($name in $sourceFiles) {
    $destination = Join-Path $src $name
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $destination))
    Copy-Item -LiteralPath (Join-Path $source $name) -Destination $destination
  }
  $safeReport = [ordered]@{pluginVersion=$pluginVersion;freakshowVersion=$AppVersion;obsVersion=$report.sdk.version;sdkCommit=$report.sdk.commit;compilerVersion=$report.compiler.version;sha256=$dllHash.ToLowerInvariant();sourceSha256=$sourceHash.ToLowerInvariant()}
  if ($pluginVersion -in @('2.0.0','2.1.0')) { $safeReport.sourceFiles=$report.sourceFiles; $safeReport.jpegRuntimeSha256=$report.turboJpeg.sha256; $safeReport.jpegVersion=$report.turboJpeg.version }
  [IO.File]::WriteAllText((Join-Path $stage 'BUILD-INFO.json'),($safeReport | ConvertTo-Json),[Text.UTF8Encoding]::new($false))
  $install = "FreakShow OBS Scene Bridge $pluginVersion`r`n`r`n1. OBS schliessen. Die Ordner obs-plugins UND bin in den OBS-Programmordner kopieren.`r`n2. FreakShow $AppVersion separat aus dem passenden Update-/Setup-Paket installieren.`r`n3. OBS starten. FreakShow: Einstellungen / Verbindungen / OBS einrichten.`r`n4. Overlays: + / OBS-Szene hinzufuegen.`r`n`r`nGebaut fuer OBS $($report.sdk.version) Windows x64. Zwei-PC-Anleitung und Testgrenzen: README.txt.`r`nSzenenton bleibt in OBS. Quellcode mit GPL-Lizenz unter source; Bibliothekslizenzen unter licenses.`r`n"
  [IO.File]::WriteAllText((Join-Path $stage 'INSTALLATION.txt'),$install,[Text.UTF8Encoding]::new($false))
  Compress-Archive -LiteralPath (Get-ChildItem -LiteralPath $stage).FullName -DestinationPath $zipPath -CompressionLevel Optimal -Force
  return @{path=$zipPath;name=$zipName;sha256=(Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()}
}

$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath($PSScriptRoot).TrimEnd('\', '/')
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) { $OutputDirectory = Join-Path $root 'release-output' }
$output = [IO.Path]::GetFullPath($OutputDirectory).TrimEnd('\', '/')
if (-not $output.StartsWith($root + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
  throw 'OutputDirectory muss innerhalb des FreakShow-Projektordners liegen.'
}

$versionSource = Get-Content -LiteralPath (Join-Path $root 'VERSION.txt') -Raw
$versionSource = $versionSource.Trim()
if ($versionSource -ne $Version) {
  throw "VERSION.txt ($versionSource) stimmt nicht mit -Version $Version ueberein."
}
$versionInfo = Get-Content -LiteralPath (Join-Path $root 'VersionInfo.cs') -Raw
if ($versionInfo -notmatch ('Current\s*=\s*"' + [regex]::Escape($Version) + '"')) {
  throw "VersionInfo.cs enthaelt nicht die Version $Version."
}
$updaterVersionInfo = Get-Content -LiteralPath (Join-Path $root 'UpdaterVersionInfo.cs') -Raw
if ($updaterVersionInfo -notmatch ('AssemblyInformationalVersion\("' + [regex]::Escape($Version) + '"\)')) {
  throw "UpdaterVersionInfo.cs enthaelt nicht die Version $Version."
}

& (Join-Path $root 'Build.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Build fehlgeschlagen.' }

if (Test-Path -LiteralPath $output) {
  $resolved = (Resolve-Path -LiteralPath $output).Path
  if (-not $resolved.StartsWith($root + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Unsicherer Ausgabeordner.'
  }
  Remove-Item -LiteralPath $resolved -Recurse -Force
}

$stage = Join-Path $output 'FreakShow'
$stageApp = Join-Path $stage 'app'
$stageAutomation = Join-Path $stage 'automation'
New-Item -ItemType Directory -Path $stageApp -Force | Out-Null
New-Item -ItemType Directory -Path $stageAutomation -Force | Out-Null

$rootFiles = @(
  'FreakShow.exe',
  'FreakShow.exe.config',
  'FreakShowUpdater.exe',
  'FreakShowUpdater.exe.config',
  'Microsoft.Web.WebView2.Core.dll',
  'Microsoft.Web.WebView2.WinForms.dll',
  'WebView2Loader.dll',
  'OverlayIcon.ico',
  'LICENSE',
  'CHANGELOG.md',
  'FreakShow-Chat-Sender.sb',
  'FreakShow.sb',
  'STREAMERBOT-IMPORT.md',
  'FreakShow-Process-Event.sb',
  'README-FIRST.txt',
  'README.txt',
  'VERSION.txt'
)
foreach ($name in $rootFiles) {
  $source = Join-Path $root $name
  if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Release-Datei fehlt: $name" }
  Copy-Item -LiteralPath $source -Destination (Join-Path $stage $name) -Force
}
Get-ChildItem -LiteralPath (Join-Path $root 'app') -File | ForEach-Object {
  Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $stageApp $_.Name) -Force
}
Get-ChildItem -LiteralPath (Join-Path $root 'automation') -File | Where-Object { $_.Extension -in @('.ahk', '.ps1') } | ForEach-Object {
  Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $stageAutomation $_.Name) -Force
}
New-Item -ItemType Directory -Path (Join-Path $stage 'docs') -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $root 'docs/STREAMERBOT-INFORMATIONEN.md') -Destination (Join-Path $stage 'docs/STREAMERBOT-INFORMATIONEN.md') -Force

$zipName = "FreakShow-update-$Version.zip"
$zipPath = Join-Path $output $zipName
Compress-Archive -LiteralPath $stage -DestinationPath $zipPath -CompressionLevel Optimal
$sha256 = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()

$fullContainer = Join-Path $output 'full-stage'
$fullStage = Join-Path $fullContainer 'FreakShow'
New-Item -ItemType Directory -Path $fullStage -Force | Out-Null
Get-ChildItem -LiteralPath $stage -Force | ForEach-Object {
  Copy-Item -LiteralPath $_.FullName -Destination $fullStage -Recurse -Force
}
$fullContent = Join-Path $fullStage 'Content'
New-Item -ItemType Directory -Path $fullContent -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $root 'Content\OverlayIcon.png') -Destination (Join-Path $fullContent 'OverlayIcon.png') -Force
Copy-Item -LiteralPath (Join-Path $root 'Content\README-MEDIA.txt') -Destination (Join-Path $fullContent 'README-MEDIA.txt') -Force
$htmlOverlaySource = Join-Path $root 'Content\html-overlays'
$htmlOverlayTarget = Join-Path $fullContent 'html-overlays'
New-Item -ItemType Directory -Path $htmlOverlayTarget -Force | Out-Null
foreach ($name in @('README-FIRST.txt', 'overlay-link-template.txt')) {
  Copy-Item -LiteralPath (Join-Path $htmlOverlaySource $name) -Destination (Join-Path $htmlOverlayTarget $name) -Force
}
$fullZipName = "FreakShow-$Version-windows-x64.zip"
$fullZipPath = Join-Path $output $fullZipName
Compress-Archive -LiteralPath $fullStage -DestinationPath $fullZipPath -CompressionLevel Optimal
$fullSha256 = (Get-FileHash -LiteralPath $fullZipPath -Algorithm SHA256).Hash.ToLowerInvariant()

# The installer embeds exactly the clean full package produced above.
$setupName = "FreakShow-Setup-$Version.exe"
$setupPath = Join-Path $output $setupName
$csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$setupArgs = @(
  '/nologo', '/target:winexe', '/platform:x64', '/optimize+', '/debug-',
  ('/out:' + $setupPath),
  ('/win32icon:' + (Join-Path $root 'OverlayIcon.ico')),
  ('/win32manifest:' + (Join-Path $root 'FreakShow.manifest')),
  ('/resource:' + $fullZipPath + ',FreakShow.Setup.Payload'),
  '/reference:System.dll', '/reference:System.Core.dll', '/reference:System.Drawing.dll',
  '/reference:System.Windows.Forms.dll', '/reference:System.Xml.dll',
  '/reference:System.IO.Compression.dll', '/reference:Microsoft.CSharp.dll',
  (Join-Path $root 'VersionInfo.cs'), (Join-Path $root 'Setup.cs')
)
& $csc $setupArgs
if ($LASTEXITCODE -ne 0) { throw 'Setup-Build fehlgeschlagen.' }
Copy-Item -LiteralPath (Join-Path $root 'App.config') -Destination ($setupPath + '.config') -Force
$setupContainer = Join-Path $output 'setup-stage'
New-Item -ItemType Directory -Path $setupContainer -Force | Out-Null
Copy-Item -LiteralPath $setupPath -Destination $setupContainer
Copy-Item -LiteralPath ($setupPath + '.config') -Destination $setupContainer
Copy-Item -LiteralPath (Join-Path $root 'INSTALLATION.txt') -Destination $setupContainer
$setupZipName = "FreakShow-Setup-$Version-windows-x64.zip"
$setupZipPath = Join-Path $output $setupZipName
Compress-Archive -LiteralPath (Get-ChildItem -LiteralPath $setupContainer -File).FullName -DestinationPath $setupZipPath -CompressionLevel Optimal
$setupSha256 = (Get-FileHash -LiteralPath $setupPath -Algorithm SHA256).Hash.ToLowerInvariant()
$setupZipSha256 = (Get-FileHash -LiteralPath $setupZipPath -Algorithm SHA256).Hash.ToLowerInvariant()

$packageUrl = "https://github.com/$Repository/releases/download/v$Version/$zipName"
$releaseUrl = "https://github.com/$Repository/releases/tag/v$Version"
$manifest = [ordered]@{
  version = $Version
  minimumVersion = '1.0.1'
  packageUrl = $packageUrl
  sha256 = $sha256
  releaseUrl = $releaseUrl
}
$manifestJson = $manifest | ConvertTo-Json
$manifestPath = Join-Path $output 'update-manifest.json'
$utf8NoBom = New-Object Text.UTF8Encoding($false)
[IO.File]::WriteAllText($manifestPath, $manifestJson + [Environment]::NewLine, $utf8NoBom)
@(
  "$fullSha256  $fullZipName"
  "$sha256  $zipName"
  "$setupSha256  $setupName"
  "$setupZipSha256  $setupZipName"
) | Set-Content -LiteralPath (Join-Path $output 'SHA256SUMS.txt') -Encoding ASCII

Remove-Item -LiteralPath $stage -Recurse -Force
Remove-Item -LiteralPath $fullContainer -Recurse -Force
Remove-Item -LiteralPath $setupContainer -Recurse -Force

if ($WriteRepositoryManifest) {
  [IO.File]::WriteAllText((Join-Path $root 'update-manifest.json'), $manifestJson + [Environment]::NewLine, $utf8NoBom)
}

Write-Host "Vollpaket:    $fullZipPath"
Write-Host "SHA-256:      $fullSha256"
Write-Host "Update-Paket: $zipPath"
Write-Host "SHA-256:      $sha256"
Write-Host "Manifest:     $manifestPath"
Write-Host "Admin-Setup:  $setupPath"
Write-Host "Setup-ZIP:    $setupZipPath"
if ($WriteRepositoryManifest) { Write-Host 'Repository-Manifest wurde aktualisiert.' }
if (-not [string]::IsNullOrWhiteSpace($ObsPluginBuildDirectory)) {
  $obsPackage = New-FreakShowObsPackage -Root $root -BuildDirectory $ObsPluginBuildDirectory -OutputDirectory $output -AppVersion $Version
  Add-Content -LiteralPath (Join-Path $output 'SHA256SUMS.txt') -Value ($obsPackage.sha256 + '  ' + $obsPackage.name) -Encoding ASCII
  Write-Host ('OBS-Plugin:   ' + $obsPackage.path)
}
