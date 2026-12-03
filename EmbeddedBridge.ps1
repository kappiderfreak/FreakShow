param(
  [int]$Port = 18081,
  [string]$SettingsPath = (Join-Path $PSScriptRoot 'data\config\emote-rain-settings.json'),
  [string]$PositionPreviewPath = (Join-Path $PSScriptRoot 'data\state\overlay-position-preview.json'),
  [string]$ExternalLinksPath = (Join-Path $PSScriptRoot 'data\config\external-overlay-links.json'),
  [string]$VideoOverlaysPath = (Join-Path $PSScriptRoot 'data\config\video-overlay-settings.json'),
  [string]$VideoPausePath = (Join-Path $PSScriptRoot 'data\state\video-pause.json'),
  [string]$EmoteRainUsersPath = (Join-Path $PSScriptRoot 'data\config\emote-rain-users.json'),
  [string]$OverlayLayersPath = (Join-Path $PSScriptRoot 'data\config\overlay-layers.json'),
  [string]$ImageOverlaysPath = (Join-Path $PSScriptRoot 'data\config\image-overlays.json'),
  [string]$ExcludedAppsPath = (Join-Path $PSScriptRoot 'data\config\excluded-apps.json'),
  [string]$OverlayOutputPath = (Join-Path $PSScriptRoot 'data\state\overlay-output.json'),
  [string]$CheatsheetPath = (Join-Path $PSScriptRoot 'data\config\cheatsheet.json'),
  [string]$OverlayMonitorPath = (Join-Path $PSScriptRoot 'data\config\overlay-monitor.json'),
  [string]$PauseHotkeyPath = (Join-Path $PSScriptRoot 'data\config\pause-hotkey.json'),
  [string]$UiStatePath = (Join-Path $PSScriptRoot 'data\config\ui-state.json'),
  [string]$PrivateUiStatePath = (Join-Path $PSScriptRoot 'data\config\ui-private-state.dat'),
  [string]$GameControlsPath = (Join-Path $PSScriptRoot 'data\config\game-controls.json'),
  [string]$GameAutomationRoot = (Join-Path $PSScriptRoot 'automation'),
  [string]$AutoHotkeyRuntimeRoot = (Join-Path $PSScriptRoot 'runtime\AutoHotkey'),
  [string]$AllowedIpsPath = (Join-Path $PSScriptRoot 'data\config\allowed-ips.json'),
  [string]$WebSocketConfigPath = (Join-Path $PSScriptRoot 'data\config\websocket-config.json'),
  [string]$AppRoot = (Join-Path $PSScriptRoot 'app'),
  [string]$ContentRoot = (Join-Path $PSScriptRoot 'Content'),
  [int]$WsProxyPort = 18082,
  [string]$OverlayExePath = (Join-Path $PSScriptRoot 'HtmlWindowsOverlayModern.exe'),
  [string]$SettingsPagePath = (Join-Path $PSScriptRoot 'app\websocket-diagnose.html'),
  [string]$ChatImportCode = '',
  [string]$OutputImportCode = '',
  [string]$ProcessEventImportCode = '',
  [switch]$EmbeddedHost,
  [switch]$AutostartLaunch,
  [string]$ProgramVersion = '',
  [object]$ObsConnection
)

$ErrorActionPreference = 'Stop'

# Program preferences contain only public, portable values. Kept in this resource
# so the compiled host and standalone bridge use exactly the same implementation.
function Get-ProgramSettingsPath { return (Join-Path (Split-Path -Parent $UiStatePath) 'program-settings.json') }
function Assert-ProgramObject {
  param($Value,[string[]]$Keys)
  if ($null -eq $Value) { return }
  if ($Value -isnot [System.Collections.IDictionary] -and $Value -isnot [pscustomobject]) { throw 'JSON object required' }
  $names=if ($Value -is [System.Collections.IDictionary]) { @($Value.Keys) } else { @($Value.PSObject.Properties.Name) }
  foreach($name in $names) { if($null -eq $name){continue};if($Keys -notcontains [string]$name) { throw ('Unsupported property: '+$name) } }
}
function ConvertTo-ProgramNumber {
  param($Value,[double]$Default,[double]$Min,[double]$Max)
  if ($null -eq $Value) { return $Default }
  if ($Value -is [bool] -or $Value -is [string]) { throw 'Number required' }
  $number=[double]$Value
  if ([double]::IsNaN($number) -or [double]::IsInfinity($number) -or $number -lt $Min -or $number -gt $Max) { throw 'Number outside allowed range' }
  return $number
}
function ConvertTo-ProgramBoolean {
  param($Value,[bool]$Default=$true)
  if ($null -eq $Value) { return $Default }
  if ($Value -isnot [bool]) { throw 'Boolean required' }
  return $Value
}
function Normalize-ProgramSettings {
  param($Value)
  Assert-ProgramObject $Value @('startup','audio','defaults')
  Assert-ProgramObject $Value.startup @('outputMode','delaySeconds')
  Assert-ProgramObject $Value.audio @('volume','muted')
  Assert-ProgramObject $Value.defaults @('video','image')
  $mode=if ($null -ne $Value.startup.outputMode) { [string]$Value.startup.outputMode } else { 'last' }
  if (@('last','on','off') -notcontains $mode) { throw 'Unknown output mode' }
  $delay=ConvertTo-ProgramNumber $Value.startup.delaySeconds 0 0 300
  if($delay -ne [Math]::Floor($delay)) { throw 'Delay must be whole seconds' }
  $defaults=[ordered]@{}
  foreach($kind in @('video','image')) {
    $item=$Value.defaults.$kind
    $keys=@('duration','width','height','showOnLocal','showOnObs');if($kind -eq 'video'){$keys+='volume'}
    Assert-ProgramObject $item $keys
    $durationDefault=if($kind -eq 'image'){0}else{5}
    $normalized=[ordered]@{ duration=(ConvertTo-ProgramNumber $item.duration $durationDefault 0 86400); width=(ConvertTo-ProgramNumber $item.width 0 0 20000); height=(ConvertTo-ProgramNumber $item.height 0 0 20000); showOnLocal=(ConvertTo-ProgramBoolean $item.showOnLocal); showOnObs=(ConvertTo-ProgramBoolean $item.showOnObs) }
    if($kind -eq 'video'){$normalized.volume=ConvertTo-ProgramNumber $item.volume 100 0 100}
    $defaults[$kind]=$normalized
  }
  return [ordered]@{ startup=[ordered]@{outputMode=$mode;delaySeconds=[int]$delay}; audio=[ordered]@{volume=(ConvertTo-ProgramNumber $Value.audio.volume 100 0 100);muted=(ConvertTo-ProgramBoolean $Value.audio.muted $false)}; defaults=$defaults }
}
function Read-ProgramSettings {
  try { if([IO.File]::Exists((Get-ProgramSettingsPath))) { return (Normalize-ProgramSettings ([IO.File]::ReadAllText((Get-ProgramSettingsPath)) | ConvertFrom-Json -ErrorAction Stop)) } } catch {}
  return (Normalize-ProgramSettings $null)
}
function Get-ProgramInstallationRoot {
  $exe=Get-Variable -Name OverlayExePath -ValueOnly -ErrorAction SilentlyContinue
  if($exe){return [IO.Path]::GetFullPath((Split-Path -Parent $exe)).TrimEnd('\','/')}
  # Standalone/test fallback uses the fixed data/config location, never a request value.
  return [IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $UiStatePath) '../..')).TrimEnd('\','/')
}
function Assert-ProgramWritePath {
  param([string]$Path)
  $trusted=Get-ProgramInstallationRoot
  $full=[IO.Path]::GetFullPath($Path)
  $prefix=$trusted+[IO.Path]::DirectorySeparatorChar
  if(-not $full.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)){throw 'Configuration path is outside the installation'}
  $probe=[IO.DirectoryInfo](Split-Path -Parent $full)
  while($null -ne $probe -and -not [string]::Equals($probe.FullName.TrimEnd('\','/'),$trusted,[StringComparison]::OrdinalIgnoreCase)) {
    if($probe.Exists -and ($probe.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'Redirected configuration path is unsupported'}
    $probe=$probe.Parent
  }
  if($null -eq $probe){throw 'Configuration path is outside the installation'}
  if([IO.File]::Exists($full) -and (([IO.File]::GetAttributes($full) -band [IO.FileAttributes]::ReparsePoint) -ne 0)){throw 'Redirected configuration file is unsupported'}
}
function Assert-ProgramMediaDirectory {
  param([string]$Path)
  $trusted=Get-ProgramInstallationRoot
  $within=$Path.StartsWith($trusted+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)
  $probe=[IO.DirectoryInfo]$Path
  while($null -ne $probe){
    if($within -and [string]::Equals($probe.FullName.TrimEnd('\','/'),$trusted,[StringComparison]::OrdinalIgnoreCase)){break}
    if(($probe.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'Linked media folders outside the trusted installation are unsupported'}
    $probe=$probe.Parent
  }
}
function Write-ProgramFilesTransaction {
  param([System.Collections.IDictionary]$Files)
  $staged=@();$committed=@();$rollbackFailed=$false
  try {
    foreach($path in $Files.Keys) {
      Assert-ProgramWritePath $path
      [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
      $temp=$path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
      $entry=@{path=[string]$path;temp=$temp;existed=[IO.File]::Exists($path);old=$null}
      if($entry.existed){$entry.old=[IO.File]::ReadAllBytes($path)}
      $staged+=,$entry
      [IO.File]::WriteAllText($temp,[string]$Files[$path],[Text.UTF8Encoding]::new($false))
    }
    foreach($entry in $staged) {
      if([IO.File]::Exists($entry.path)){[IO.File]::Replace($entry.temp,$entry.path,($entry.temp+'.bak'))}else{[IO.File]::Move($entry.temp,$entry.path)}
      $committed+=,$entry
    }
  } catch {
    $failure=$_
    $rollbackErrors=@()
    for($i=$committed.Count-1;$i -ge 0;$i--) {
      $entry=$committed[$i]
      try { if(-not $entry.existed){[IO.File]::Delete($entry.path)}else{[IO.File]::WriteAllBytes($entry.temp,$entry.old);[IO.File]::Replace($entry.temp,$entry.path,($entry.temp+'.rollback'))} } catch { $rollbackErrors+=$entry.path }
    }
    if($rollbackErrors.Count){$rollbackFailed=$true;throw ('Restore failed; retained .tmp.bak files require manual recovery: '+($rollbackErrors -join ', '))}
    throw $failure
  } finally { if(-not $rollbackFailed){foreach($entry in $staged){foreach($scratch in @($entry.temp,($entry.temp+'.bak'),($entry.temp+'.rollback'))){if([IO.File]::Exists($scratch)){[IO.File]::Delete($scratch)}}}} }
}
function Save-ProgramSettings {
  param($Value)
  [void](Normalize-ProgramSettings $Value)
  $settings=Read-ProgramSettings
  foreach($section in @('startup','audio')) {
    if($null -ne $Value.$section){foreach($p in $Value.$section.PSObject.Properties){$settings[$section][$p.Name]=$p.Value}}
  }
  foreach($kind in @('video','image')){if($null -ne $Value.defaults.$kind){foreach($p in $Value.defaults.$kind.PSObject.Properties){$settings.defaults[$kind][$p.Name]=$p.Value}}}
  $settings=Normalize-ProgramSettings $settings
  $files=[ordered]@{};$files[(Get-ProgramSettingsPath)]=$settings | ConvertTo-Json -Depth 10 -Compress
  Write-ProgramFilesTransaction $files
  return $settings
}
function Save-ProgramAudioSettings {
  param($Value)
  if ($null -eq $Value -or $Value -is [array]) { throw 'Audio settings object required' }
  Assert-ProgramObject $Value @('volume','muted')
  if ($null -eq $Value.volume -or $null -eq $Value.muted) { throw 'Volume and mute values required' }
  # Only playback controls are available over LAN; administrative sections stay local.
  $saved = Save-ProgramSettings ([pscustomobject]@{audio=$Value})
  return $saved.audio
}
function Test-ProgramLocalRequest {
  param([hashtable]$Headers,[string]$RemoteIp,[string]$Token)
  $ip=$RemoteIp -replace '^::ffff:',''
  if($ip -ne '127.0.0.1' -and $ip -ne '::1'){return $false}
  if(-not $Headers.ContainsKey('x-kappi-token') -or $Headers['x-kappi-token'] -cne $Token){return $false}
  $expectedPort=18081
  $configuredPort=Get-Variable -Name Port -ValueOnly -ErrorAction SilentlyContinue
  if($null -ne $configuredPort -and [int]$configuredPort -ge 1 -and [int]$configuredPort -le 65535){$expectedPort=[int]$configuredPort}
  $originPattern='^http://(127\.0\.0\.1|localhost|\[::1\]):'+$expectedPort+'$'
  $hostPattern='^(127\.0\.0\.1|localhost|\[::1\]):'+$expectedPort+'$'
  if(-not $Headers.ContainsKey('host') -or [string]$Headers['host'] -notmatch $hostPattern){return $false}
  if($Headers.ContainsKey('origin') -and [string]$Headers['origin'] -notmatch $originPattern){return $false}
  return $true
}
function Get-PendingContentRoot {
  try { return [string](([IO.File]::ReadAllText((Join-Path (Split-Path -Parent $UiStatePath) 'content-root.json')) | ConvertFrom-Json -ErrorAction Stop).path) } catch {return ''}
}
function Test-ProgramContentRootChanged {
  param([string]$PendingRoot,[string]$ActiveRoot)
  if ([string]::IsNullOrWhiteSpace($PendingRoot)) { return $false }
  if ([string]::IsNullOrWhiteSpace($ActiveRoot)) { return $true }
  $pending = [IO.Path]::GetFullPath($PendingRoot).TrimEnd('\','/')
  $active = [IO.Path]::GetFullPath($ActiveRoot).TrimEnd('\','/')
  return -not [string]::Equals($pending,$active,[StringComparison]::OrdinalIgnoreCase)
}
function Set-ProgramContentRoot {
  param([string]$Path)
  if($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.IndexOfAny([IO.Path]::GetInvalidPathChars()) -ge 0 -or $Path -match '[*?]'){throw 'Choose an existing absolute local folder'}
  $full=[IO.Path]::GetFullPath($Path)
  if($full.TrimEnd('\','/') -eq [IO.Path]::GetPathRoot($full).TrimEnd('\','/')){throw 'Choose a dedicated media folder, not a drive root'}
  $privatePaths=@((Split-Path -Parent $UiStatePath))
  if($OverlayExePath){$programRoot=[IO.Path]::GetFullPath((Split-Path -Parent $OverlayExePath));foreach($name in @('data','Logs','Updates','WebView2UserData')){$privatePaths+=Join-Path $programRoot $name}}
  $prefix=$full.TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
  foreach($privatePath in $privatePaths){$private=[IO.Path]::GetFullPath($privatePath).TrimEnd('\','/');$privatePrefix=$private+[IO.Path]::DirectorySeparatorChar;if($full.TrimEnd('\','/') -eq $private -or $private.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -or $full.StartsWith($privatePrefix,[StringComparison]::OrdinalIgnoreCase)){throw 'Media folder must not expose private program data'}}
  if(-not [IO.Directory]::Exists($full)){throw 'Folder does not exist'}
  Assert-ProgramMediaDirectory $full
  $drive=[IO.DriveInfo]::new([IO.Path]::GetPathRoot($full));if($drive.DriveType -ne [IO.DriveType]::Fixed){throw 'Choose a local fixed drive'}
  # Writability check creates only our own short-lived file. No media are moved.
  $test=Join-Path $full ('.freakshow-write-'+[guid]::NewGuid().ToString('N'))
  try{$handle=[IO.File]::Open($test,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None);$handle.Dispose()}finally{if([IO.File]::Exists($test)){[IO.File]::Delete($test)}}
  $files=[ordered]@{};$files[(Join-Path (Split-Path -Parent $UiStatePath) 'content-root.json')]=@{path=$full}|ConvertTo-Json -Compress
  Write-ProgramFilesTransaction $files
  return @{ok=$true;requiresRestart=(Test-ProgramContentRootChanged $full $ContentRoot);path=$full}
}
function Initialize-ProgramOutput {
  $settings=Read-ProgramSettings
  if($settings.startup.outputMode -ne 'last'){Write-OverlayOutputEnabled ($settings.startup.outputMode -eq 'on')}
  $script:ProgramOutputUntil=if($AutostartLaunch){(Get-NowMilliseconds)+1000*$settings.startup.delaySeconds}else{0}
  $script:ProgramOutputInitialFileTime=if([IO.File]::Exists($OverlayOutputPath)){[IO.File]::GetLastWriteTimeUtc($OverlayOutputPath).Ticks}else{0}
}
function Update-ProgramConnectionStatus {
  param([bool]$Connected,[int64]$At)
  if($Connected){$script:OverlaySbLastConnectedAt=[DateTimeOffset]::FromUnixTimeMilliseconds($At).UtcDateTime.ToString('o')}
  elseif($script:OverlaySbConnected){$script:OverlaySbLastError='Streamer.bot connection lost'}
  $script:OverlaySbConnected=$Connected;$script:OverlaySbAt=$At
}
function Normalize-ProgramBackupFiles {
  param($Files,[switch]$Export,[Collections.Generic.List[string]]$Warnings)
  $allowed=@('program-settings.json','overlay-layers.json','output-areas.json','emote-rain-settings.json','ui-preferences.json','video-overlay-settings.json','image-overlays.json')
  Assert-ProgramObject $Files $allowed
  if($null -eq $Files.'program-settings.json'){throw 'Missing program settings'}
  $result=[ordered]@{'program-settings.json'=(Normalize-ProgramSettings $Files.'program-settings.json')}
  if($null -ne $Files.'overlay-layers.json') {
    Assert-ProgramObject $Files.'overlay-layers.json' @('order','ok')
    $order=@($Files.'overlay-layers.json'.order)
    foreach($key in $order){if($OverlayLayerKeys -notcontains [string]$key){throw 'Unknown overlay layer'}}
    $result['overlay-layers.json']=@{order=$order}
  }
  if($null -ne $Files.'output-areas.json') {
    Assert-ProgramObject $Files.'output-areas.json' @('areas','ok','updatedAt')
    Assert-ProgramObject $Files.'output-areas.json'.areas $script:OutputAreaNames
    $areas=[ordered]@{}
    foreach($name in $script:OutputAreaNames){$entry=$Files.'output-areas.json'.areas.$name;Assert-ProgramObject $entry @('local','output');$areas[$name]=@{local=(ConvertTo-ProgramBoolean $entry.local);output=(ConvertTo-ProgramBoolean $entry.output)}}
    $result['output-areas.json']=@{areas=$areas}
  }
  if($null -ne $Files.'emote-rain-settings.json') {
    $entry=$Files.'emote-rain-settings.json';Assert-ProgramObject $entry @('enabled','sizeLevel','speedLevel','version','updatedAt')
    $result['emote-rain-settings.json']=@{enabled=(ConvertTo-ProgramBoolean $entry.enabled);sizeLevel=(ConvertTo-ProgramNumber $entry.sizeLevel 6 1 10);speedLevel=(ConvertTo-ProgramNumber $entry.speedLevel 5 1 10);version=3}
  }
  if($null -ne $Files.'ui-preferences.json') {
    $ui=$Files.'ui-preferences.json';$keys=@('kappi.ui.theme','kappi.ui.lang','kappi.ui.font','kappi.video.groups','kappi.image.groups','kappi.image.itemGroups','kappi.emoterain.groups','kappi.emoterain.itemGroups')
    Assert-ProgramObject $ui $keys
    $safe=[ordered]@{}
    foreach($key in $keys){if($null -ne $ui.$key){if($ui.$key -isnot [string] -or $ui.$key.Length -gt 100000){throw 'Invalid UI preference'};$safe[$key]=$ui.$key}}
    $result['ui-preferences.json']=$safe
  }
  foreach($name in @('video-overlay-settings.json','image-overlays.json')) {
    $entry=$Files.$name;if($null -eq $entry){continue}
    $listKey=if($name -eq 'image-overlays.json'){'images'}else{'items'}
    Assert-ProgramObject $entry @($listKey,'ok','updatedAt')
    $items=@();if(@($entry.$listKey).Count -gt 5000){throw 'Too many media entries'}
    $itemIndex=-1
    foreach($item in @($entry.$listKey)) {
      $itemIndex++
      if($null -eq $item){continue}
      try {
      if($Export){$item=$item|ConvertTo-Json -Depth 30 -Compress|ConvertFrom-Json}
      foreach($key in @('path','videoPath','sourceFile','bubbleTextFile','bubbleAssetPath')) {
        $relative=[string]$item.$key
        if($relative -and ($relative -match '(^[\\/]|:|(^|[\\/])\.\.([\\/]|$)|[\x00-\x1f])')){
          if(-not $Export -or $key -eq 'videoPath' -or ($key -eq 'path' -and $listKey -eq 'images')){throw 'Backup media paths must stay relative to Content'}
          $item.PSObject.Properties.Remove($key)
          if($key -eq 'bubbleTextFile' -and $null -ne $item.bubbleReadFromFile){$item.bubbleReadFromFile=$false}
          if($null -ne $Warnings){$Warnings.Add(($name+': entry '+$itemIndex+' field '+$key+' omitted (non-relative path)'))}
        }
      }
      $normalized=if($listKey -eq 'images'){Build-ImageOverlayJson $item | ConvertFrom-Json}else{Normalize-VideoOverlayItem $item}
      if($null -eq $normalized){throw 'Invalid media entry'}
      $items+=,$normalized
      }catch{if(-not $Export){throw};if($null -ne $Warnings){$Warnings.Add(($name+': entry '+$itemIndex+' omitted (incomplete, invalid or nonportable media settings)'))}}
    }
    $result[$name]=@{$listKey=$items}
  }
  return $result
}
function Get-ProgramBackup {
  $files=[ordered]@{'program-settings.json'=(Read-ProgramSettings);'overlay-layers.json'=(Read-OverlayLayersJson | ConvertFrom-Json);'output-areas.json'=(Read-OutputAreasJson | ConvertFrom-Json)}
  # Read only fixed, public configuration files. Never enumerate config or touch DPAPI.
  $paths=@{'emote-rain-settings.json'=$SettingsPath;'video-overlay-settings.json'=$VideoOverlaysPath;'image-overlays.json'=$ImageOverlaysPath}
  foreach($name in $paths.Keys){if($paths[$name] -and [IO.File]::Exists($paths[$name])){$files[$name]=[IO.File]::ReadAllText($paths[$name])|ConvertFrom-Json -ErrorAction Stop}}
  if([IO.File]::Exists($UiStatePath)) {
    $ui=[IO.File]::ReadAllText($UiStatePath)|ConvertFrom-Json -ErrorAction Stop;$safe=[ordered]@{}
    foreach($key in @('kappi.ui.theme','kappi.ui.lang','kappi.ui.font','kappi.video.groups','kappi.image.groups','kappi.image.itemGroups','kappi.emoterain.groups','kappi.emoterain.itemGroups')){if($null -ne $ui.$key){$safe[$key]=[string]$ui.$key}}
    $files['ui-preferences.json']=$safe
  }
  $warnings=[Collections.Generic.List[string]]::new()
  $normalized=Normalize-ProgramBackupFiles $files -Export -Warnings $warnings
  $excluded=@('credentials','connections','absolute-paths','media-files','notes','game-controls','operating-system-autostart','unrecognized-media-fields')
  if($warnings.Count){$excluded+='nonportable-or-incomplete-media-settings (see warnings)'}
  $backup=[ordered]@{format='FreakShow.SettingsBackup';version=1;createdAt=[DateTime]::UtcNow.ToString('o');coveredSections=@('program','media-settings-relative-paths','emote-rain','theme-language-font-groups','layers','output-areas');excludedSections=$excluded;warnings=@($warnings.ToArray());files=$normalized}
  # Include generous whitespace allowance: UI downloads pretty-printed JSON and
  # must be able to import the exact downloaded file under the same 4 MiB limit.
  if([Text.Encoding]::UTF8.GetByteCount(($backup|ConvertTo-Json -Depth 40)) -gt 4194304){throw 'Settings backup exceeds the 4 MiB restore limit'}
  return $backup
}
function Restore-ProgramBackup {
  param($Backup)
  Assert-ProgramObject $Backup @('format','version','createdAt','coveredSections','excludedSections','warnings','files')
  if($Backup.format -cne 'FreakShow.SettingsBackup' -or $Backup.version -ne 1){throw 'Unsupported FreakShow backup format'}
  $normalized=Normalize-ProgramBackupFiles $Backup.files
  $files=[ordered]@{};$config=Split-Path -Parent $UiStatePath
  foreach($name in $normalized.Keys) {
    if($name -eq 'ui-preferences.json') {
      $map=@{};if([IO.File]::Exists($UiStatePath)){$existing=[IO.File]::ReadAllText($UiStatePath)|ConvertFrom-Json -ErrorAction Stop;foreach($p in $existing.PSObject.Properties){$map[$p.Name]=$p.Value}}
      foreach($key in $normalized[$name].Keys){$map[$key]=$normalized[$name][$key]}
      $files[$UiStatePath]=$map|ConvertTo-Json -Depth 10 -Compress
    }else{$files[(Join-Path $config $name)]=$normalized[$name]|ConvertTo-Json -Depth 30 -Compress}
  }
  Write-ProgramFilesTransaction $files
  return @{ok=$true;requiresRestart=$true}
}

function ConvertFrom-StreamerBotImportCode {
  param([Parameter(Mandatory = $true)][string]$Code)

  $raw = [Convert]::FromBase64String($Code.Trim())
  $offset = 0
  if ($raw.Length -ge 4 -and [Text.Encoding]::ASCII.GetString($raw, 0, 4) -eq 'SBAE') {
    $offset = 4
  }

  $payload = New-Object byte[] ($raw.Length - $offset)
  [Array]::Copy($raw, $offset, $payload, 0, $payload.Length)
  $input = New-Object IO.MemoryStream (,$payload)
  try {
    $gzip = New-Object IO.Compression.GZipStream ($input, [IO.Compression.CompressionMode]::Decompress)
    try {
      $reader = New-Object IO.StreamReader ($gzip, [Text.Encoding]::UTF8)
      try { return ($reader.ReadToEnd() | ConvertFrom-Json) }
      finally { $reader.Dispose() }
    } finally { $gzip.Dispose() }
  } finally { $input.Dispose() }
}

function ConvertTo-StreamerBotImportCode {
  param([Parameter(Mandatory = $true)]$Import)

  $json = $Import | ConvertTo-Json -Depth 100 -Compress
  $jsonBytes = [Text.Encoding]::UTF8.GetBytes($json)
  $output = New-Object IO.MemoryStream
  try {
    $prefix = [Text.Encoding]::ASCII.GetBytes('SBAE')
    $output.Write($prefix, 0, $prefix.Length)
    $gzip = New-Object IO.Compression.GZipStream ($output, [IO.Compression.CompressionMode]::Compress, $true)
    try { $gzip.Write($jsonBytes, 0, $jsonBytes.Length) }
    finally { $gzip.Dispose() }
    return [Convert]::ToBase64String($output.ToArray())
  } finally { $output.Dispose() }
}

function Test-CompleteStreamerBotImportCode {
  param([string]$Code)
  try {
    $import=ConvertFrom-StreamerBotImportCode -Code $Code
    $expected=@{
      'FreakShow - Chat Sender'='3b7055ed-ede0-4eca-bd05-450802984f3c'
      'FreakShow - Output Receiver Live'='2d652d07-1be0-49aa-a3f7-a42312841404'
      'FreakShow - Resolve Output'='8e3f3ac7-0b6b-4ab4-8b90-4fa6230193ad'
      'FreakShow - Process Event'='6b99b0b0-e72c-46a4-900d-a09c89483de1'
      'FreakShow - Just Chatting'='f5c3bfa8-4ac8-445e-830d-683392d22566'
      'FreakShow - Integration Status'='250af50d-8929-49e7-9c31-aee8cbb2b6cb'
    }
    if(@($import.data.actions).Count -ne 6 -or $import.meta.autoRunAction -or [string]$import.meta.version -ne '1.1.0'){return $false}
    $seen=@{}
    foreach($action in $import.data.actions){
      $name=[string]$action.name
      if(!$expected.ContainsKey($name) -or [string]$action.id -ne $expected[$name] -or $seen.ContainsKey($name)){return $false}
      $seen[$name]=$true
      if(@($action.triggers).Count -gt 0){return $false}
    }
    return $true
  }catch{return $false}
}

function Merge-StreamerBotImportCodes {
  param(
    [Parameter(Mandatory = $true)][string]$ChatCode,
    [Parameter(Mandatory = $true)][string]$ReceiverCode,
    [string]$ProcessEventCode = ''
  )

  $chatImport = ConvertFrom-StreamerBotImportCode -Code $ChatCode
  $receiverImport = ConvertFrom-StreamerBotImportCode -Code $ReceiverCode
  $processImport = $null
  if (-not [string]::IsNullOrWhiteSpace($ProcessEventCode)) {
    $processImport = ConvertFrom-StreamerBotImportCode -Code $ProcessEventCode
  }
  $actions = @()
  $seen = @{}
  $seenIds = @{}
  $allActions = @($chatImport.data.actions) + @($receiverImport.data.actions)
  if ($null -ne $processImport) { $allActions += @($processImport.data.actions) }
  foreach ($action in $allActions) {
    $name = [string]$action.name
    $id = [string]$action.id
    if ([string]::IsNullOrWhiteSpace($name)) { throw 'Import action name is missing.' }
    if ($seen.ContainsKey($name)) {
      if ($seen[$name] -ne $id) { throw 'Conflicting import action identity.' }
      continue
    }
    if ($seenIds.ContainsKey($id)) { throw 'Duplicate import action identity.' }
    $seenIds[$id]=$true
    $seen[$name] = $id
    $actions += $action
  }
  $chatImport.data.actions = $actions
  $chatImport.meta.name = 'FreakShow'
  $chatImport.meta.description = 'FreakShow: Chat, Output, Process Events, Just Chatting und lesende Integrationsdiagnose'
  return ConvertTo-StreamerBotImportCode -Import $chatImport
}

if ([string]::IsNullOrWhiteSpace($ChatImportCode)) {
  $chatImportPath = Join-Path $PSScriptRoot 'FreakShow.sb'
  if(!(Test-Path -LiteralPath $chatImportPath -PathType Leaf)){$chatImportPath=Join-Path $PSScriptRoot 'FreakShow-Chat-Sender.sb'}
  try {
    if (Test-Path -LiteralPath $chatImportPath -PathType Leaf) {
      $ChatImportCode = [System.IO.File]::ReadAllText($chatImportPath, [System.Text.Encoding]::UTF8).Trim()
    }
  } catch {
    $ChatImportCode = ''
  }
}
if ([string]::IsNullOrWhiteSpace($OutputImportCode)) {
  $outputImportPath = Join-Path $PSScriptRoot 'streamerbot-output-receiver.import.txt'
  try {
    if (Test-Path -LiteralPath $outputImportPath -PathType Leaf) {
      $OutputImportCode = [System.IO.File]::ReadAllText($outputImportPath, [System.Text.Encoding]::UTF8).Trim()
    }
  } catch {
    $OutputImportCode = ''
  }
}
if ([string]::IsNullOrWhiteSpace($ProcessEventImportCode)) {
  $processEventImportPath = Join-Path $PSScriptRoot 'FreakShow-Process-Event.sb'
  try {
    if (Test-Path -LiteralPath $processEventImportPath -PathType Leaf) {
      $ProcessEventImportCode = [System.IO.File]::ReadAllText($processEventImportPath, [System.Text.Encoding]::UTF8).Trim()
    }
  } catch {
    $ProcessEventImportCode = ''
  }
}
if (!(Test-CompleteStreamerBotImportCode $ChatImportCode) -and -not [string]::IsNullOrWhiteSpace($ChatImportCode) -and -not [string]::IsNullOrWhiteSpace($OutputImportCode)) {
  try {
    $ChatImportCode = Merge-StreamerBotImportCodes -ChatCode $ChatImportCode -ReceiverCode $OutputImportCode -ProcessEventCode $ProcessEventImportCode
  } catch {
    Write-Warning ('FreakShow Streamer.bot-Import konnte nicht zusammengeführt werden: ' + $_.Exception.Message)
  }
}
$StreamerBotImportComplete=Test-CompleteStreamerBotImportCode $ChatImportCode
# Die eingebettete PowerShell-Runspace laedt System.Security nicht auf jedem Rechner
# automatisch. DPAPI fuer private Zugangsdaten deshalb explizit bereitstellen.
try { Add-Type -AssemblyName System.Security -ErrorAction Stop } catch {}
$script:GameControlRuns = @()
$GameControlRuntimeRoot = [System.IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $GameControlsPath) '..\state\game-control-runtime'))
# Control-Token pro Installation: beim ersten Start zufaellig erzeugt und in
# data\config\control-token.json gespeichert (gitignored), danach von dort geladen.
# Frueher stand er hier fest im Code. Die Bridge setzt ihn beim Ausliefern der
# Steuerseite ein (Platzhalter __BRIDGE_CONTROL_TOKEN__), sodass im Quellcode kein
# fester Token mehr steht. Pfad aus $AllowedIpsPath abgeleitet -> selber data\config-Ordner.
$ControlTokenPath = Join-Path (Split-Path -Parent $AllowedIpsPath) 'control-token.json'
$ControlToken = $null
try {
  if (Test-Path -LiteralPath $ControlTokenPath) {
    $tokenObj = (Get-Content -LiteralPath $ControlTokenPath -Raw -ErrorAction Stop) | ConvertFrom-Json -ErrorAction Stop
    if ($tokenObj -and ($tokenObj.token -is [string]) -and $tokenObj.token.Length -ge 16) {
      $ControlToken = [string]$tokenObj.token
    }
  }
} catch {
  $ControlToken = $null
}
if (-not $ControlToken) {
  $ControlToken = 'kappi-overlay-control-' + [guid]::NewGuid().ToString()
  try {
    $tokenDir = Split-Path -Parent $ControlTokenPath
    if ($tokenDir -and -not (Test-Path -LiteralPath $tokenDir)) {
      New-Item -ItemType Directory -Path $tokenDir -Force | Out-Null
    }
    ([pscustomobject]@{ token = $ControlToken } | ConvertTo-Json -Compress) | Set-Content -LiteralPath $ControlTokenPath -Encoding UTF8 -NoNewline
  } catch {
  }
}

function Get-NowMilliseconds {
  return [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
}

$AudioOutputPath = Join-Path (Split-Path -Parent $AllowedIpsPath) 'audio-output-device.json'
$script:AudioOutputStatus = $null
$script:AudioDiscoveryRequest = ''
$script:AudioDiscoveryUntil = 0

function Get-AudioOutputDeviceId {
  try {
    $saved = Get-Content -LiteralPath $AudioOutputPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    if ($saved.deviceId -is [string] -and $saved.deviceId.Length -le 256) { return $saved.deviceId }
  } catch {}
  return ''
}

function Get-AudioOutputJson {
  $audio = $script:AudioOutputStatus
  if ($audio -and (Get-NowMilliseconds) - $audio.updatedAt -gt 10000) { $audio = $null }
  $request = if ((Get-NowMilliseconds) -lt $script:AudioDiscoveryUntil) { $script:AudioDiscoveryRequest } else { '' }
  return (@{ deviceId = (Get-AudioOutputDeviceId); runtime = $audio; discoveryRequest = $request } | ConvertTo-Json -Depth 5 -Compress)
}

function Update-AudioOutputStatus {
  param($Audio)
  if ($null -eq $Audio) { return }
  $devices = @(
    foreach ($device in @($Audio.devices) | Select-Object -First 64) {
      if ($device.id -isnot [string] -or $device.id.Length -lt 1 -or $device.id.Length -gt 256) { continue }
      $label = [string]$device.label
      if ($label.Length -gt 240) { $label = $label.Substring(0, 240) }
      @{ id = $device.id; label = $label }
    }
  )
  $discoveryState = if ($Audio.discoveryState -in @('searching', 'done', 'denied', 'no-input', 'failed', 'hidden')) { [string]$Audio.discoveryState } else { '' }
  $script:AudioOutputStatus = @{
    devices = $devices
    supported = $Audio.supported -eq $true
    activeDeviceId = [string]$Audio.activeDeviceId
    failed = $Audio.failed -eq $true
    discoveryState = $discoveryState
    discoveryRequest = if ($Audio.discoveryRequest -match '^[a-f0-9]{32}$') { [string]$Audio.discoveryRequest } else { '' }
    updatedAt = Get-NowMilliseconds
  }
  if ($script:AudioDiscoveryRequest -and $Audio.discoveryRequest -eq $script:AudioDiscoveryRequest -and
      $discoveryState -in @('done', 'denied', 'no-input', 'failed', 'hidden')) {
    $script:AudioDiscoveryUntil = 0
  }
}

function Clamp-Int {
  param(
    [object]$Value,
    [int]$Fallback,
    [int]$Min,
    [int]$Max
  )

  $parsed = 0
  if (-not [int]::TryParse([string]$Value, [ref]$parsed)) {
    $parsed = $Fallback
  }

  if ($parsed -lt $Min) { return $Min }
  if ($parsed -gt $Max) { return $Max }
  return $parsed
}

function New-SettingsJson {
  param(
    [object]$InputObject
  )

  $enabled = $true
  if ($null -ne $InputObject -and $null -ne $InputObject.enabled) {
    $enabled = [System.Convert]::ToBoolean($InputObject.enabled)
  }

  $sizeLevel = 6
  $speedLevel = 5
  if ($null -ne $InputObject) {
    $sizeLevel = Clamp-Int -Value $InputObject.sizeLevel -Fallback 6 -Min 1 -Max 10
    $speedLevel = Clamp-Int -Value $InputObject.speedLevel -Fallback 5 -Min 1 -Max 10
  }

  $settings = [ordered]@{
    enabled = $enabled
    sizeLevel = $sizeLevel
    speedLevel = $speedLevel
    version = 3
    updatedAt = Get-NowMilliseconds
  }

  return ($settings | ConvertTo-Json -Compress)
}

function Normalize-SettingsObject {
  param(
    [object]$InputObject,
    [object]$ExistingObject
  )

  $enabled = $true
  if ($null -ne $ExistingObject -and $null -ne $ExistingObject.enabled) {
    $enabled = [System.Convert]::ToBoolean($ExistingObject.enabled)
  }
  if ($null -ne $InputObject -and $null -ne $InputObject.enabled) {
    $enabled = [System.Convert]::ToBoolean($InputObject.enabled)
  }

  $sizeLevel = 6
  $speedLevel = 5
  if ($null -ne $ExistingObject) {
    $sizeLevel = Clamp-Int -Value $ExistingObject.sizeLevel -Fallback 6 -Min 1 -Max 10
    $speedLevel = Clamp-Int -Value $ExistingObject.speedLevel -Fallback 5 -Min 1 -Max 10
  }
  if ($null -ne $InputObject) {
    $sizeLevel = Clamp-Int -Value $InputObject.sizeLevel -Fallback $sizeLevel -Min 1 -Max 10
    $speedLevel = Clamp-Int -Value $InputObject.speedLevel -Fallback $speedLevel -Min 1 -Max 10
  }

  return [ordered]@{
    enabled = $enabled
    sizeLevel = $sizeLevel
    speedLevel = $speedLevel
    version = 3
    updatedAt = Get-NowMilliseconds
  }
}

function ConvertTo-SettingsJson {
  param([object]$InputObject)
  return ($InputObject | ConvertTo-Json -Compress)
}

function Ensure-SettingsFile {
  $dir = Split-Path -Parent $SettingsPath
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    New-Item -ItemType Directory -Path $dir | Out-Null
  }

  if (-not (Test-Path -LiteralPath $SettingsPath)) {
    Set-Content -LiteralPath $SettingsPath -Value (New-SettingsJson $null) -Encoding UTF8
  }
}

function Read-SettingsJson {
  Ensure-SettingsFile
  try {
    $raw = Get-Content -LiteralPath $SettingsPath -Raw -ErrorAction Stop
    [void]($raw | ConvertFrom-Json -ErrorAction Stop)
    return $raw.Trim()
  } catch {
    $json = New-SettingsJson $null
    Set-Content -LiteralPath $SettingsPath -Value $json -Encoding UTF8
    return $json
  }
}

function Write-SettingsJson {
  param([object]$Incoming)

  Ensure-SettingsFile
  $existing = $null
  try {
    $existing = (Get-Content -LiteralPath $SettingsPath -Raw -ErrorAction Stop) | ConvertFrom-Json -ErrorAction Stop
  } catch {}

  $settings = Normalize-SettingsObject -InputObject $Incoming -ExistingObject $existing
  $json = ConvertTo-SettingsJson $settings
  $tempPath = "$SettingsPath.tmp"
  Set-Content -LiteralPath $tempPath -Value $json -Encoding UTF8
  Move-Item -LiteralPath $tempPath -Destination $SettingsPath -Force
  return $json
}

function New-PositionPreviewObject {
  param([object]$InputObject)

  $now = Get-NowMilliseconds
  $visible = $false
  if ($null -ne $InputObject -and $null -ne $InputObject.visible) {
    $visible = [System.Convert]::ToBoolean($InputObject.visible)
  }

  $monitorWidth = 1920
  $monitorHeight = 1080
  if ($null -ne $InputObject) {
    $monitorWidth = Clamp-Int -Value $InputObject.monitorWidth -Fallback 1920 -Min 100 -Max 10000
    $monitorHeight = Clamp-Int -Value $InputObject.monitorHeight -Fallback 1080 -Min 100 -Max 10000
  }

  $areaInput = $null
  if ($null -ne $InputObject -and $null -ne $InputObject.area) {
    $areaInput = $InputObject.area
  }

  $preset = 'custom'
  if ($null -ne $areaInput -and -not [string]::IsNullOrWhiteSpace([string]$areaInput.preset)) {
    $preset = [string]$areaInput.preset
  }

  $x = if ($preset -eq 'full') { 0 } else { Clamp-Int -Value $areaInput.x -Fallback 0 -Min 0 -Max $monitorWidth }
  $y = if ($preset -eq 'full') { 0 } else { Clamp-Int -Value $areaInput.y -Fallback 0 -Min 0 -Max $monitorHeight }
  $width = if ($preset -eq 'full') { $monitorWidth } else { Clamp-Int -Value $areaInput.width -Fallback $monitorWidth -Min 20 -Max $monitorWidth }
  $height = if ($preset -eq 'full') { $monitorHeight } else { Clamp-Int -Value $areaInput.height -Fallback $monitorHeight -Min 20 -Max $monitorHeight }

  if (($x + $width) -gt $monitorWidth) { $x = [Math]::Max(0, $monitorWidth - $width) }
  if (($y + $height) -gt $monitorHeight) { $y = [Math]::Max(0, $monitorHeight - $height) }

  $expiresAt = $now + 8000
  if ($null -ne $InputObject -and $null -ne $InputObject.expiresAt) {
    $parsedExpiresAt = [int64]0
    if ([int64]::TryParse([string]$InputObject.expiresAt, [ref]$parsedExpiresAt)) {
      $expiresAt = [Math]::Max($now, [Math]::Min($parsedExpiresAt, $now + 60000))
    }
  }

  $items = @()
  if ($null -ne $InputObject -and $null -ne $InputObject.items) {
    foreach ($item in @($InputObject.items)) {
      $normalizedItem = New-PositionPreviewObject $item
      if ($normalizedItem.visible) {
        $items += [ordered]@{
          visible = $true
          name = $normalizedItem.name
          type = $normalizedItem.type
          url = $normalizedItem.url
          monitorWidth = $normalizedItem.monitorWidth
          monitorHeight = $normalizedItem.monitorHeight
          area = $normalizedItem.area
          updatedAt = $normalizedItem.updatedAt
          expiresAt = $normalizedItem.expiresAt
        }
      }
    }
  }

  return [ordered]@{
    ok = $true
    visible = $visible -or ($items.Count -gt 0)
    name = if ($null -ne $InputObject -and $null -ne $InputObject.name) { [string]$InputObject.name } else { 'Overlay-Position' }
    type = if ($null -ne $InputObject -and $null -ne $InputObject.type) { [string]$InputObject.type } else { 'overlay' }
    url = if ($null -ne $InputObject -and $null -ne $InputObject.url) { [string]$InputObject.url } else { '' }
    monitorWidth = $monitorWidth
    monitorHeight = $monitorHeight
    area = [ordered]@{
      preset = $preset
      x = $x
      y = $y
      width = $width
      height = $height
    }
    items = $items
    updatedAt = $now
    expiresAt = $expiresAt
  }
}

function Ensure-PositionPreviewFile {
  $dir = Split-Path -Parent $PositionPreviewPath
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    New-Item -ItemType Directory -Path $dir | Out-Null
  }

  if (-not (Test-Path -LiteralPath $PositionPreviewPath)) {
    $json = (New-PositionPreviewObject ([pscustomobject]@{ visible = $false })) | ConvertTo-Json -Depth 6 -Compress
    Set-Content -LiteralPath $PositionPreviewPath -Value $json -Encoding UTF8
  }
}

function Ensure-ExternalLinksFile {
  $dir = Split-Path -Parent $ExternalLinksPath
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    New-Item -ItemType Directory -Path $dir | Out-Null
  }
  if (-not (Test-Path -LiteralPath $ExternalLinksPath)) {
    Set-Content -LiteralPath $ExternalLinksPath -Value '{"ok":true,"monitorWidth":1920,"monitorHeight":1080,"links":[],"updatedAt":0}' -Encoding UTF8
  }
}

function Read-ExternalLinksJson {
  Ensure-ExternalLinksFile
  try {
    $raw = Get-Content -LiteralPath $ExternalLinksPath -Raw -ErrorAction Stop
    [void]($raw | ConvertFrom-Json -ErrorAction Stop)
    return $raw
  } catch {
    return '{"ok":true,"monitorWidth":1920,"monitorHeight":1080,"links":[],"updatedAt":0}'
  }
}

function Write-ExternalLinksJson {
  param([object]$Incoming)

  Ensure-ExternalLinksFile
  $source = if ($null -ne $Incoming -and $null -ne $Incoming.links) { @($Incoming.links) } else { @($Incoming) }
  $links = @()
  foreach ($item in $source) {
    if ($null -eq $item -or [string]::IsNullOrWhiteSpace([string]$item.url)) { continue }
    $area = $item.area
    $enabled = if ($null -ne $item.enabled) { [bool]$item.enabled } else { $true }
    $persistent = if ($null -ne $item.persistent) { [bool]$item.persistent } else { $true }
    $trigger = ([string]$item.trigger).Trim()
    $triggerOn = if ($null -ne $item.triggerOn) { [bool]$item.triggerOn } else { $false }
    # -1 = globaler Overlay-Monitor (bestehendes Verhalten); 0..31 sind echte
    # Bildschirme, die vom Host beim Speichern/Rendern aufgelöst werden.
    $targetMonitor = Clamp-Int -Value $item.targetMonitor -Fallback -1 -Min -1 -Max 31
    $links += [ordered]@{
      id = [string]$item.id
      name = [string]$item.name
      url = [string]$item.url
      profile = if ([string]::IsNullOrWhiteSpace([string]$item.profile)) { 'auto' } else { [string]$item.profile }
      persistent = $persistent
      monitorParams = [bool]$item.monitorParams
      enabled = $enabled
      trigger = $trigger
      triggerOn = $triggerOn
      targetMonitor = $targetMonitor
      manualVersion = if ($null -ne $item.manualVersion) { [int64]$item.manualVersion } else { 0 }
      # Schalter "Hintergrund entfernen": Die Overlay-Seite reicht ihn an das
      # jeweilige iframe weiter, wo das Ausblenden stattfindet.
      transparentBg = if ($null -ne $item.transparentBg) { [bool]$item.transparentBg } else { $false }
      # Ton dieses Web-Overlays stummschalten.
      muted = if ($null -ne $item.muted) { [bool]$item.muted } else { $false }
      # Eigene Inhaltsskalierung neben dem Zuschnitt. 100 = unveraendert.
      contentScale = Clamp-Int -Value $item.contentScale -Fallback 100 -Min 25 -Max 200
      # Zuschnitt in Prozent je Seite (Alt beim Ziehen einer Ecke). Der Inhalt behaelt
      # seine Groesse, es wird nur abgeschnitten - wie in OBS.
      crop = [ordered]@{
        left   = Clamp-Int -Value $item.crop.left   -Fallback 0 -Min 0 -Max 80
        top    = Clamp-Int -Value $item.crop.top    -Fallback 0 -Min 0 -Max 80
        right  = Clamp-Int -Value $item.crop.right  -Fallback 0 -Min 0 -Max 80
        bottom = Clamp-Int -Value $item.crop.bottom -Fallback 0 -Min 0 -Max 80
      }
      area = [ordered]@{
        preset = if ([string]::IsNullOrWhiteSpace([string]$area.preset)) { 'full' } else { [string]$area.preset }
        x = Clamp-Int -Value $area.x -Fallback 0 -Min 0 -Max 20000
        y = Clamp-Int -Value $area.y -Fallback 0 -Min 0 -Max 20000
        width = Clamp-Int -Value $area.width -Fallback 1920 -Min 20 -Max 20000
        height = Clamp-Int -Value $area.height -Fallback 1080 -Min 20 -Max 20000
      }
    }
  }

  $result = [ordered]@{
    ok = $true
    monitorWidth = Clamp-Int -Value $Incoming.monitorWidth -Fallback 1920 -Min 100 -Max 20000
    monitorHeight = Clamp-Int -Value $Incoming.monitorHeight -Fallback 1080 -Min 100 -Max 20000
    links = $links
    updatedAt = Get-NowMilliseconds
  }
  $json = $result | ConvertTo-Json -Depth 7 -Compress
  Set-Content -LiteralPath $ExternalLinksPath -Value $json -Encoding UTF8
  return $json
}

function ConvertTo-SafeDouble {
  param(
    [object]$Value,
    [double]$Fallback,
    [double]$Min,
    [double]$Max
  )

  $parsed = 0.0
  $style = [System.Globalization.NumberStyles]::Float
  $culture = [System.Globalization.CultureInfo]::InvariantCulture
  if (-not [double]::TryParse(([string]$Value).Replace(',', '.'), $style, $culture, [ref]$parsed)) {
    $parsed = $Fallback
  }
  if ($parsed -lt $Min) { return $Min }
  if ($parsed -gt $Max) { return $Max }
  return $parsed
}

function Ensure-VideoOverlaysFile {
  $dir = Split-Path -Parent $VideoOverlaysPath
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    New-Item -ItemType Directory -Path $dir | Out-Null
  }
  if (-not (Test-Path -LiteralPath $VideoOverlaysPath)) {
    Set-Content -LiteralPath $VideoOverlaysPath -Value '{"ok":true,"items":[],"updatedAt":0}' -Encoding UTF8
  }
}

function Read-SavedVideoOverlays {
  Ensure-VideoOverlaysFile
  try {
    $raw = Get-Content -LiteralPath $VideoOverlaysPath -Raw -ErrorAction Stop
    $parsed = $raw | ConvertFrom-Json -ErrorAction Stop
    return @($parsed.items)
  } catch {
    return @()
  }
}

function Get-JavaScriptVideoOverlays {
  $contentRoot = $ContentRoot
  $items = @()
  foreach ($file in @(Get-ChildItem -LiteralPath $contentRoot -File -Filter '*.js' -ErrorAction SilentlyContinue)) {
    try {
      $raw = Get-Content -LiteralPath $file.FullName -Raw -ErrorAction Stop
      $pathMatch = [regex]::Match($raw, 'videoPath\s*:\s*[''"](?<value>[^''"]+)[''"]', 'IgnoreCase')
      if (-not $pathMatch.Success) { continue }

      $rewardMatch = [regex]::Match($raw, 'rewardTitle\s*:\s*[''"](?<value>[^''"]+)[''"]', 'IgnoreCase')
      $triggerMatch = [regex]::Match($raw, 'wsdata\.data\.(?<value>[A-Za-z0-9_$]+)\s*===\s*true', 'IgnoreCase')
      $volumeMatch = [regex]::Match($raw, 'volume\s*:\s*(?<value>[0-9]+(?:[\.,][0-9]+)?)', 'IgnoreCase')
      $videoPath = $pathMatch.Groups['value'].Value
      $trigger = if ($triggerMatch.Success) { $triggerMatch.Groups['value'].Value } elseif ($rewardMatch.Success) { $rewardMatch.Groups['value'].Value } else { $file.BaseName }
      $name = if ($rewardMatch.Success) { $rewardMatch.Groups['value'].Value } else { $file.BaseName }
      $sourceVolume = if ($volumeMatch.Success) { ConvertTo-SafeDouble -Value $volumeMatch.Groups['value'].Value -Fallback 1 -Min 0 -Max 1 } else { 1 }

      $items += [ordered]@{
        id = 'script:' + $file.Name.ToLowerInvariant()
        name = $name
        trigger = $trigger
        videoPath = $videoPath
        startSeconds = 0
        durationSeconds = 0
        volume = [int][Math]::Round($sourceVolume * 100)
        removeBackground = $false
        keyColor = '#00ff00'
        tolerance = 20
        sideBars = $true
        align = 'center'
        freePosition = $false
        freePositionOutside = $false
        videoArea = [ordered]@{ x = 0; y = 0; width = 100; height = 100 }
        enabled = $true
        managed = $false
        sourceFile = $file.Name
      }
    } catch {}
  }
  return $items
}

function Normalize-VideoOverlayItem {
  param([object]$Item)
  if ($null -eq $Item -or [string]::IsNullOrWhiteSpace([string]$Item.videoPath)) { return $null }

  $enabled = if ($null -ne $Item.enabled) { [System.Convert]::ToBoolean($Item.enabled) } else { $true }
  $removeBackground = if ($null -ne $Item.removeBackground) { [System.Convert]::ToBoolean($Item.removeBackground) } else { $false }
  $managed = if ($null -ne $Item.managed) { [System.Convert]::ToBoolean($Item.managed) } else { [string]::IsNullOrWhiteSpace([string]$Item.sourceFile) }
  $id = [string]$Item.id
  if ([string]::IsNullOrWhiteSpace($id)) { $id = 'video-' + [Guid]::NewGuid().ToString('N') }
  $name = [string]$Item.name
  if ([string]::IsNullOrWhiteSpace($name)) { $name = [System.IO.Path]::GetFileNameWithoutExtension([string]$Item.videoPath) }
  $trigger = [string]$Item.trigger
  if ([string]::IsNullOrWhiteSpace($trigger)) { $trigger = $name }
  $triggerType = if ($null -ne $Item.triggerType -and ([string]$Item.triggerType).Trim().ToLowerInvariant() -eq 'reward') { 'reward' } else { 'custom' }
  $keyColor = [string]$Item.keyColor
  if ($keyColor -notmatch '^#[0-9a-fA-F]{6}$') { $keyColor = '#00ff00' }
  $sideBars = if ($null -ne $Item.sideBars) { [System.Convert]::ToBoolean($Item.sideBars) } else { $true }
  $align = if ($null -ne $Item.align) { ([string]$Item.align).Trim().ToLowerInvariant() } else { 'center' }
  if (@('center','left','right','top','bottom') -notcontains $align) { $align = 'center' }
  $freePosition = if ($null -ne $Item.freePosition) { [System.Convert]::ToBoolean($Item.freePosition) } else { $false }
  $freePositionOutside = if ($null -ne $Item.freePositionOutside) { [System.Convert]::ToBoolean($Item.freePositionOutside) } else { $false }
  # Pro Video getrennt steuerbar: auf dem lokalen Gaming-PC, in der OBS/HTML-Ausgabe
  # oder auf beiden. Fehlende Werte aus älteren Katalogen bleiben bewusst "an".
  $showLocal = if ($null -ne $Item.showLocal) { [System.Convert]::ToBoolean($Item.showLocal) } else { $true }
  $showOutput = if ($null -ne $Item.showOutput) { [System.Convert]::ToBoolean($Item.showOutput) } else { $true }
  $area = if ($null -ne $Item.videoArea) { $Item.videoArea } else { $null }
  $areaWidth = ConvertTo-SafeDouble -Value $(if ($null -ne $area) { $area.width } else { 100 }) -Fallback 100 -Min 8 -Max 100
  $areaHeight = ConvertTo-SafeDouble -Value $(if ($null -ne $area) { $area.height } else { 100 }) -Fallback 100 -Min 8 -Max 100
  $areaXMin = if ($freePositionOutside) { 0 - $areaWidth } else { 0 }
  $areaYMin = if ($freePositionOutside) { 0 - $areaHeight } else { 0 }
  $areaXMax = if ($freePositionOutside) { 100 } else { 100 - $areaWidth }
  $areaYMax = if ($freePositionOutside) { 100 } else { 100 - $areaHeight }
  $areaX = ConvertTo-SafeDouble -Value $(if ($null -ne $area) { $area.x } else { 0 }) -Fallback 0 -Min $areaXMin -Max $areaXMax
  $areaY = ConvertTo-SafeDouble -Value $(if ($null -ne $area) { $area.y } else { 0 }) -Fallback 0 -Min $areaYMin -Max $areaYMax
  # OBS-artiger Zuschnitt: Anteile (0-80 %) des unbeschnittenen Videos je Kante;
  # gegenueberliegende Kanten zusammen maximal 80 %, damit Restflaeche bleibt.
  $videoCropSrc = if ($null -ne $Item.videoCrop) { $Item.videoCrop } else { $null }
  $cropLeft = ConvertTo-SafeDouble -Value $(if ($null -ne $videoCropSrc) { $videoCropSrc.left } else { 0 }) -Fallback 0 -Min 0 -Max 80
  $cropRight = ConvertTo-SafeDouble -Value $(if ($null -ne $videoCropSrc) { $videoCropSrc.right } else { 0 }) -Fallback 0 -Min 0 -Max (80 - $cropLeft)
  $cropTop = ConvertTo-SafeDouble -Value $(if ($null -ne $videoCropSrc) { $videoCropSrc.top } else { 0 }) -Fallback 0 -Min 0 -Max 80
  $cropBottom = ConvertTo-SafeDouble -Value $(if ($null -ne $videoCropSrc) { $videoCropSrc.bottom } else { 0 }) -Fallback 0 -Min 0 -Max (80 - $cropTop)
  $group = if ($null -ne $Item.group) { ([string]$Item.group).Trim() } else { '' }
  $groupTrigger = if ($null -ne $Item.groupTrigger) { ([string]$Item.groupTrigger).Trim() } else { '' }
  $markColor = if ($null -ne $Item.markColor) { ([string]$Item.markColor).Trim().ToLowerInvariant() } else { '' }
  if ($markColor -notmatch '^#[0-9a-f]{6}$') { $markColor = '' }
  $bubbleEnabled = if ($null -ne $Item.bubbleEnabled) { [System.Convert]::ToBoolean($Item.bubbleEnabled) } else { $false }
  $bubbleText = if ($null -ne $Item.bubbleText) { [string]$Item.bubbleText } else { '' }
  if ($bubbleText.Length -gt 500) { $bubbleText = $bubbleText.Substring(0, 500) }
  $bubbleFontSize = ConvertTo-SafeDouble -Value $Item.bubbleFontSize -Fallback 48 -Min 12 -Max 160
  $bubbleFontFamilies = @(
    'Segoe UI, sans-serif', 'Arial, sans-serif', 'Verdana, sans-serif', 'Tahoma, sans-serif',
    'Georgia, serif', "'Times New Roman', serif", "'Courier New', monospace",
    'Consolas, monospace', 'Impact, sans-serif', "'Comic Sans MS', cursive"
  )
  $bubbleFontFamily = if ($null -ne $Item.bubbleFontFamily) { [string]$Item.bubbleFontFamily } else { 'Segoe UI, sans-serif' }
  if ($bubbleFontFamilies -notcontains $bubbleFontFamily) { $bubbleFontFamily = 'Segoe UI, sans-serif' }
  $bubbleTextStyles = @('normal', 'bold', 'italic', 'boldItalic', 'outline', 'glow')
  $bubbleTextStyle = if ($null -ne $Item.bubbleTextStyle) { [string]$Item.bubbleTextStyle } else { 'bold' }
  if ($bubbleTextStyles -notcontains $bubbleTextStyle) { $bubbleTextStyle = 'bold' }
  $bubbleTextColor = if ($null -ne $Item.bubbleTextColor) { ([string]$Item.bubbleTextColor).Trim().ToLowerInvariant() } else { '#ffffff' }
  if ($bubbleTextColor -notmatch '^#[0-9a-f]{6}$') { $bubbleTextColor = '#ffffff' }
  $bubbleAnimations = @('none', 'fade', 'fromTop', 'fromBottom', 'fromLeft', 'fromRight', 'zoom', 'bounce')
  $bubbleAnimation = if ($null -ne $Item.bubbleAnimation) { [string]$Item.bubbleAnimation } else { 'fade' }
  if ($bubbleAnimations -notcontains $bubbleAnimation) { $bubbleAnimation = 'fade' }
  $bubbleAnimationUnits = @('together', 'words', 'letters')
  $bubbleAnimationUnit = if ($null -ne $Item.bubbleAnimationUnit) { [string]$Item.bubbleAnimationUnit } else { 'together' }
  if ($bubbleAnimationUnits -notcontains $bubbleAnimationUnit) { $bubbleAnimationUnit = 'together' }
  $bubbleAnimationDuration = ConvertTo-SafeDouble -Value $Item.bubbleAnimationDuration -Fallback 0.7 -Min 0.2 -Max 3
  $bubbleReadFromFile = if ($null -ne $Item.bubbleReadFromFile) { [System.Convert]::ToBoolean($Item.bubbleReadFromFile) } else { $false }
  $bubbleTextFile = if ($null -ne $Item.bubbleTextFile) { ([string]$Item.bubbleTextFile).Trim() } else { '' }
  $bubbleAntialias = if ($null -ne $Item.bubbleAntialias) { [System.Convert]::ToBoolean($Item.bubbleAntialias) } else { $true }
  $bubbleTextTransforms = @('none', 'uppercase', 'lowercase', 'capitalize')
  $bubbleTextTransform = if ($null -ne $Item.bubbleTextTransform) { [string]$Item.bubbleTextTransform } else { 'none' }
  if ($bubbleTextTransforms -notcontains $bubbleTextTransform) { $bubbleTextTransform = 'none' }
  $bubbleVertical = if ($null -ne $Item.bubbleVertical) { [System.Convert]::ToBoolean($Item.bubbleVertical) } else { $false }
  $bubbleTextOpacity = ConvertTo-SafeDouble -Value $Item.bubbleTextOpacity -Fallback 100 -Min 0 -Max 100
  $bubbleGradientEnabled = if ($null -ne $Item.bubbleGradientEnabled) { [System.Convert]::ToBoolean($Item.bubbleGradientEnabled) } else { $false }
  $bubbleGradientColor = if ($null -ne $Item.bubbleGradientColor) { ([string]$Item.bubbleGradientColor).Trim().ToLowerInvariant() } else { '#000000' }
  if ($bubbleGradientColor -notmatch '^#[0-9a-f]{6}$') { $bubbleGradientColor = '#000000' }
  $bubbleGradientOpacity = ConvertTo-SafeDouble -Value $Item.bubbleGradientOpacity -Fallback 0 -Min 0 -Max 100
  $bubbleGradientAngle = ConvertTo-SafeDouble -Value $Item.bubbleGradientAngle -Fallback 90 -Min 0 -Max 360
  $bubbleTextAligns = @('left', 'center', 'right')
  $bubbleTextAlign = if ($null -ne $Item.bubbleTextAlign) { [string]$Item.bubbleTextAlign } else { 'center' }
  if ($bubbleTextAligns -notcontains $bubbleTextAlign) { $bubbleTextAlign = 'center' }
  $bubbleVerticalAligns = @('top', 'center', 'bottom')
  $bubbleVerticalAlign = if ($null -ne $Item.bubbleVerticalAlign) { [string]$Item.bubbleVerticalAlign } else { 'center' }
  if ($bubbleVerticalAligns -notcontains $bubbleVerticalAlign) { $bubbleVerticalAlign = 'center' }
  $bubbleOutlineEnabled = if ($null -ne $Item.bubbleOutlineEnabled) { [System.Convert]::ToBoolean($Item.bubbleOutlineEnabled) } else { $false }
  $bubbleOutlineColor = if ($null -ne $Item.bubbleOutlineColor) { ([string]$Item.bubbleOutlineColor).Trim().ToLowerInvariant() } else { '#000000' }
  if ($bubbleOutlineColor -notmatch '^#[0-9a-f]{6}$') { $bubbleOutlineColor = '#000000' }
  $bubbleOutlineSize = ConvertTo-SafeDouble -Value $Item.bubbleOutlineSize -Fallback 2 -Min 1 -Max 12
  $bubbleChatlogEnabled = if ($null -ne $Item.bubbleChatlogEnabled) { [System.Convert]::ToBoolean($Item.bubbleChatlogEnabled) } else { $false }
  $bubbleChatlogLines = Clamp-Int -Value $Item.bubbleChatlogLines -Fallback 6 -Min 1 -Max 20
  $bubbleLayer = if ($null -ne $Item.bubbleLayer -and ([string]$Item.bubbleLayer).Trim().ToLowerInvariant() -eq 'behind') { 'behind' } else { 'above' }
  $bubbleAssetPath = if ($null -ne $Item.bubbleAssetPath) { ([string]$Item.bubbleAssetPath).Trim() } else { '' }
  $bubbleArea = if ($null -ne $Item.bubbleArea) { $Item.bubbleArea } else { $null }
  $bubbleWidth = ConvertTo-SafeDouble -Value $(if ($null -ne $bubbleArea) { $bubbleArea.width } else { 78 }) -Fallback 78 -Min 8 -Max 100
  $bubbleHeight = ConvertTo-SafeDouble -Value $(if ($null -ne $bubbleArea) { $bubbleArea.height } else { 18 }) -Fallback 18 -Min 5 -Max 100
  $bubbleX = ConvertTo-SafeDouble -Value $(if ($null -ne $bubbleArea) { $bubbleArea.x } else { 11 }) -Fallback 11 -Min 0 -Max (100 - $bubbleWidth)
  $bubbleY = ConvertTo-SafeDouble -Value $(if ($null -ne $bubbleArea) { $bubbleArea.y } else { 77 }) -Fallback 77 -Min 0 -Max (100 - $bubbleHeight)
  # Innerer Textbereich: Rechteck in PROZENT DER BUBBLE (nicht des Monitors).
  # Begrenzt, wo der Bubble-Text sitzt; das Overlay verkleinert die Schrift
  # automatisch, bis der Text hineinpasst (bubbleFontSize = Obergrenze).
  $bubbleTextAreaOn = if ($null -ne $Item.bubbleTextAreaOn) { [System.Convert]::ToBoolean($Item.bubbleTextAreaOn) } else { $false }
  $bubbleTextAreaSrc = if ($null -ne $Item.bubbleTextArea) { $Item.bubbleTextArea } else { $null }
  $bubbleTextWidth = ConvertTo-SafeDouble -Value $(if ($null -ne $bubbleTextAreaSrc) { $bubbleTextAreaSrc.width } else { 84 }) -Fallback 84 -Min 10 -Max 100
  $bubbleTextHeight = ConvertTo-SafeDouble -Value $(if ($null -ne $bubbleTextAreaSrc) { $bubbleTextAreaSrc.height } else { 80 }) -Fallback 80 -Min 10 -Max 100
  $bubbleTextX = ConvertTo-SafeDouble -Value $(if ($null -ne $bubbleTextAreaSrc) { $bubbleTextAreaSrc.x } else { 8 }) -Fallback 8 -Min 0 -Max (100 - $bubbleTextWidth)
  $bubbleTextY = ConvertTo-SafeDouble -Value $(if ($null -ne $bubbleTextAreaSrc) { $bubbleTextAreaSrc.y } else { 10 }) -Fallback 10 -Min 0 -Max (100 - $bubbleTextHeight)
  # "Nur Text": blendet die komplette Bubble-Optik aus, es bleibt nur der Text.
  $bubbleTextOnly = if ($null -ne $Item.bubbleTextOnly) { [System.Convert]::ToBoolean($Item.bubbleTextOnly) } else { $false }

  return [ordered]@{
    id = $id
    name = $name
    trigger = $trigger
    triggerType = $triggerType
    videoPath = [string]$Item.videoPath
    startSeconds = ConvertTo-SafeDouble -Value $Item.startSeconds -Fallback 0 -Min 0 -Max 86400
    durationSeconds = ConvertTo-SafeDouble -Value $Item.durationSeconds -Fallback 0 -Min 0 -Max 86400
    volume = Clamp-Int -Value $Item.volume -Fallback 100 -Min 0 -Max 100
    removeBackground = $removeBackground
    keyColor = $keyColor.ToLowerInvariant()
    tolerance = Clamp-Int -Value $Item.tolerance -Fallback 20 -Min 0 -Max 100
    sideBars = $sideBars
    align = $align
    freePosition = $freePosition
    freePositionOutside = $freePositionOutside
    showLocal = $showLocal
    showOutput = $showOutput
    videoArea = [ordered]@{ x = $areaX; y = $areaY; width = $areaWidth; height = $areaHeight }
    videoCrop = [ordered]@{ left = $cropLeft; top = $cropTop; right = $cropRight; bottom = $cropBottom }
    bubbleEnabled = $bubbleEnabled
    bubbleText = $bubbleText
    bubbleFontSize = $bubbleFontSize
    bubbleFontFamily = $bubbleFontFamily
    bubbleTextStyle = $bubbleTextStyle
    bubbleTextColor = $bubbleTextColor
    bubbleAnimation = $bubbleAnimation
    bubbleAnimationUnit = $bubbleAnimationUnit
    bubbleAnimationDuration = $bubbleAnimationDuration
    bubbleReadFromFile = $bubbleReadFromFile
    bubbleTextFile = $bubbleTextFile
    bubbleAntialias = $bubbleAntialias
    bubbleTextTransform = $bubbleTextTransform
    bubbleVertical = $bubbleVertical
    bubbleTextOpacity = $bubbleTextOpacity
    bubbleGradientEnabled = $bubbleGradientEnabled
    bubbleGradientColor = $bubbleGradientColor
    bubbleGradientOpacity = $bubbleGradientOpacity
    bubbleGradientAngle = $bubbleGradientAngle
    bubbleTextAlign = $bubbleTextAlign
    bubbleVerticalAlign = $bubbleVerticalAlign
    bubbleOutlineEnabled = $bubbleOutlineEnabled
    bubbleOutlineColor = $bubbleOutlineColor
    bubbleOutlineSize = $bubbleOutlineSize
    bubbleChatlogEnabled = $bubbleChatlogEnabled
    bubbleChatlogLines = $bubbleChatlogLines
    bubbleLayer = $bubbleLayer
    bubbleAssetPath = $bubbleAssetPath
    bubbleArea = [ordered]@{ x = $bubbleX; y = $bubbleY; width = $bubbleWidth; height = $bubbleHeight }
    bubbleTextAreaOn = $bubbleTextAreaOn
    bubbleTextArea = [ordered]@{ x = $bubbleTextX; y = $bubbleTextY; width = $bubbleTextWidth; height = $bubbleTextHeight }
    bubbleTextOnly = $bubbleTextOnly
    group = $group
    groupTrigger = $groupTrigger
    markColor = $markColor
    enabled = $enabled
    managed = $managed
    sourceFile = [string]$Item.sourceFile
  }
}

function Read-VideoPaused {
  try {
    if (Test-Path -LiteralPath $VideoPausePath) {
      $obj = (Get-Content -LiteralPath $VideoPausePath -Raw -ErrorAction Stop) | ConvertFrom-Json -ErrorAction Stop
      return [bool]$obj.paused
    }
  } catch {}
  return $false
}

function Write-VideoPaused {
  param([bool]$Paused)
  try {
    Set-Content -LiteralPath $VideoPausePath -Value (([ordered]@{ paused = $Paused } | ConvertTo-Json -Compress)) -Encoding UTF8
  } catch {}
  return ([ordered]@{ ok = $true; paused = $Paused } | ConvertTo-Json -Compress)
}

# --- Overlay-Ebenen-Priorität (Reihenfolge oben -> unten) ---
$OverlayLayerKeys = @('endgame', 'images', 'overlays', 'emote', 'video')
$OverlayLayerDefault = @('endgame', 'images', 'overlays', 'emote', 'video')  # oben -> unten (Endgame-Speckzettel standardmaessig oben)

# --- Instanz-Waechter: es darf immer nur EINE Overlay-Instanz Ton ausgeben. ---
# Jede geladene index.html registriert sich hier mit einer eindeutigen ID.
# Aeltere Instanzen sehen beim Abfragen, dass sie nicht mehr aktuell sind, und
# schalten sich selbst stumm (egal wo sie laufen: doppelte EXE, Browser, etc.).
$script:OverlayInstanceId = ''

function Normalize-OverlayLayerOrder {
  param([object]$Order)
  $list = [System.Collections.ArrayList]::new()
  if ($null -ne $Order) {
    foreach ($k in $Order) {
      $ks = ([string]$k).Trim().ToLowerInvariant()
      if (($OverlayLayerKeys -contains $ks) -and (-not $list.Contains($ks))) { [void]$list.Add($ks) }
    }
  }
  # Fehlende Ebenen an ihrer STANDARD-Position (OverlayLayerKeys-Reihenfolge) einfuegen,
  # nicht hinten anhaengen -> neu ergaenztes Endgame landet oben, nicht unter den Videos.
  for ($j = 0; $j -lt $OverlayLayerKeys.Count; $j++) {
    $key = $OverlayLayerKeys[$j]
    if ($list.Contains($key)) { continue }
    $insertAt = $list.Count
    for ($d = $j + 1; $d -lt $OverlayLayerKeys.Count; $d++) {
      $idx = $list.IndexOf($OverlayLayerKeys[$d])
      if ($idx -ge 0) { $insertAt = $idx; break }
    }
    [void]$list.Insert($insertAt, $key)
  }
  return @($list)
}

function Read-OverlayLayersJson {
  $order = $OverlayLayerDefault
  try {
    if (Test-Path -LiteralPath $OverlayLayersPath) {
      $obj = (Get-Content -LiteralPath $OverlayLayersPath -Raw -ErrorAction Stop) | ConvertFrom-Json -ErrorAction Stop
      if ($null -ne $obj -and $null -ne $obj.order) { $order = Normalize-OverlayLayerOrder $obj.order }
    }
  } catch {}
  $parts = @(); foreach ($k in $order) { $parts += ('"' + $k + '"') }
  return ('{"ok":true,"order":[' + ($parts -join ',') + ']}')
}

function Write-OverlayLayersJson {
  param([object]$Incoming)
  $order = if ($null -ne $Incoming -and $null -ne $Incoming.order) { Normalize-OverlayLayerOrder $Incoming.order } else { $OverlayLayerDefault }
  $parts = @(); foreach ($k in $order) { $parts += ('"' + $k + '"') }
  $json = '{"order":[' + ($parts -join ',') + ']}'
  try { Set-Content -LiteralPath $OverlayLayersPath -Value $json -Encoding UTF8 } catch {}
  return ('{"ok":true,"order":[' + ($parts -join ',') + ']}')
}

# --- Gemeinsamer JSON-Helfer (von Bild-/Hintergrund-/Layer-Funktionen genutzt) ---
function Escape-JsonString {
  param([string]$s)
  if ($null -eq $s) { return '' }
  return (($s -replace '\\', '\\') -replace '"', '\"' -replace "`r", '' -replace "`n", ' ')
}

# Wie Escape-JsonString, aber Zeilenumbrueche/Tabs bleiben als \n / \t erhalten
# (fuer mehrzeilige Felder wie den Speckzettel-Text).
function Escape-JsonMultiline {
  param([string]$s)
  if ($null -eq $s) { return '' }
  $s = $s -replace '\\', '\\'
  $s = $s -replace '"', '\"'
  $s = $s -replace "`r`n", '\n'
  $s = $s -replace "`r", '\n'
  $s = $s -replace "`n", '\n'
  $s = $s -replace "`t", '\t'
  return $s
}

# --- Bild-/GIF-Overlays (positionierte Bilder auf dem Monitor) ---
function Build-ImageOverlayJson {
  param([object]$Item)
  if ($null -eq $Item) { return $null }
  $path = [string]$Item.path
  if ([string]::IsNullOrWhiteSpace($path)) { return $null }
  $id = [string]$Item.id; if ([string]::IsNullOrWhiteSpace($id)) { $id = 'img-' + [Guid]::NewGuid().ToString('N') }
  $name = [string]$Item.name; if ([string]::IsNullOrWhiteSpace($name)) { $name = [System.IO.Path]::GetFileNameWithoutExtension($path) }
  # Position/Größe in Prozent des Bildschirms (0-100) -> auflösungsunabhängig
  $x = [math]::Round((ConvertTo-SafeDouble -Value $Item.x -Fallback 35 -Min 0 -Max 100), 2)
  $y = [math]::Round((ConvertTo-SafeDouble -Value $Item.y -Fallback 35 -Min 0 -Max 100), 2)
  $w = [math]::Round((ConvertTo-SafeDouble -Value $Item.width -Fallback 30 -Min 1 -Max 100), 2)
  $h = [math]::Round((ConvertTo-SafeDouble -Value $Item.height -Fallback 30 -Min 1 -Max 100), 2)
  $enabled = if ($null -ne $Item.enabled) { if ([bool]$Item.enabled) { 'true' } else { 'false' } } else { 'true' }
  # WICHTIG: Farbe/Transparenz/Trigger MUESSEN durchgereicht werden, sonst erreichen sie
  # das Overlay nie (frueher gestrippt -> "eigene Farben funktionieren nicht").
  $opacity   = [math]::Round((ConvertTo-SafeDouble -Value $Item.opacity -Fallback 100 -Min 0 -Max 100), 0)
  $contentScale = [math]::Round((ConvertTo-SafeDouble -Value $Item.contentScale -Fallback 100 -Min 25 -Max 200), 0)
  $colorOn   = if ($null -ne $Item.colorOn -and [bool]$Item.colorOn) { 'true' } else { 'false' }
  $color     = if ($null -ne $Item.color) { [string]$Item.color } else { '' }
  $triggerOn = if ($null -ne $Item.triggerOn -and [bool]$Item.triggerOn) { 'true' } else { 'false' }
  $trigger   = if ($null -ne $Item.trigger) { [string]$Item.trigger } else { '' }
  # Je Bild getrennt: auf diesem PC zeigen / in der OBS-Ausgabe zeigen.
  $showLocal  = if ($null -ne $Item.showLocal -and -not [bool]$Item.showLocal) { 'false' } else { 'true' }
  $showOutput = if ($null -ne $Item.showOutput -and -not [bool]$Item.showOutput) { 'false' } else { 'true' }
  $durationSeconds = ConvertTo-SafeDouble -Value $Item.durationSeconds -Fallback 0 -Min 0 -Max 86400
  return ('{"id":"' + (Escape-JsonString $id) + '","name":"' + (Escape-JsonString $name) + '","path":"' + (Escape-JsonString $path) + '","x":' + $x + ',"y":' + $y + ',"width":' + $w + ',"height":' + $h + ',"enabled":' + $enabled + ',"opacity":' + $opacity + ',"contentScale":' + $contentScale + ',"colorOn":' + $colorOn + ',"color":"' + (Escape-JsonString $color) + '","triggerOn":' + $triggerOn + ',"trigger":"' + (Escape-JsonString $trigger) + '","showLocal":' + $showLocal + ',"showOutput":' + $showOutput + ',"durationSeconds":' + $durationSeconds + '}')
}

function Read-ImageOverlaysJson {
  $parts = @()
  try {
    if (Test-Path -LiteralPath $ImageOverlaysPath) {
      $obj = (Get-Content -LiteralPath $ImageOverlaysPath -Raw -ErrorAction Stop) | ConvertFrom-Json -ErrorAction Stop
      $list = @()
      if ($null -ne $obj) { if ($null -ne $obj.images) { $list = @($obj.images) } elseif ($obj -is [array]) { $list = @($obj) } }
      foreach ($it in $list) { $o = Build-ImageOverlayJson $it; if ($o) { $parts += $o } }
    }
  } catch {}
  return ('{"ok":true,"images":[' + ($parts -join ',') + ']}')
}

# Listet Hintergrundbilder aus Content/backgrounds/<Gruppe>/ (bzw. backgrounds/ ohne Gruppe).
# Pro-Gruppe-Galerie: nur der Ordner der aktuell gewaehlten Gruppe wird gezeigt.
function Read-BackgroundsJson {
  param([string]$Group)
  $parts = @()
  try {
    $contentRoot = [System.IO.Path]::GetFullPath(($ContentRoot))
    $bgDir = Join-Path $contentRoot 'backgrounds'
    $grp = Get-SafeGroupFolderName $Group
    $relPrefix = 'backgrounds/'
    if ($grp) { $bgDir = Join-Path $bgDir $grp; $relPrefix = 'backgrounds/' + $grp + '/' }
    if (-not (Test-Path -LiteralPath $bgDir)) { New-Item -ItemType Directory -Path $bgDir -Force | Out-Null }
    $exts = @('.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp', '.apng', '.mp4', '.webm', '.mov', '.m4v', '.ogv', '.ogg')
    foreach ($f in @(Get-ChildItem -LiteralPath $bgDir -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
      if ($exts -notcontains $f.Extension.ToLowerInvariant()) { continue }
      $name = Escape-JsonString ([System.IO.Path]::GetFileNameWithoutExtension($f.Name))
      $rel = Escape-JsonString ($relPrefix + $f.Name)
      $parts += ('{"name":"' + $name + '","path":"' + $rel + '"}')
    }
  } catch {}
  return ('{"ok":true,"images":[' + ($parts -join ',') + ']}')
}

# --- App-Ausnahmen: Overlay abschalten, solange eine dieser Apps im VORDERGRUND ist ---
try {
  Add-Type -Namespace KappiFg -Name Win -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow();
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(System.IntPtr hWnd, out int lpdwProcessId);
'@ -ErrorAction Stop
} catch {}

# --- Lokaler WebSocket-Relay-Proxy ---
# HTTPS-Overlays (z. B. ChatRD von github.io) duerfen aus Browser-Sicht KEINE
# unverschluesselte ws://-Verbindung zu einer LAN-IP aufbauen (Mixed Content),
# nur zu 127.0.0.1. Da Streamer.bot auf einem ANDEREN PC laufen kann, leitet
# dieser Proxy 127.0.0.1:<Port> transparent (rohes TCP, kein Frame-Parsing noetig)
# zum echten Streamer.bot weiter. Das Ziel wird PRO Verbindung frisch aus
# websocket-config.json gelesen, folgt also der Einstellung ohne Neustart.
try {
  Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text.RegularExpressions;
using System.Threading;
namespace KappiProxy {
  public class TcpRelay {
    private readonly int _listenPort;
    private readonly string _configPath;
    private readonly string _fallbackHost;
    private readonly int _fallbackPort;
    private readonly string _allowedIpsPath;
    private TcpListener _listener;
    private volatile bool _running;

    public TcpRelay(int listenPort, string configPath, string fallbackHost, int fallbackPort) {
      _listenPort = listenPort;
      _configPath = configPath;
      _fallbackHost = fallbackHost;
      _fallbackPort = fallbackPort;
      _allowedIpsPath = null;
    }

    // Zusaetzlicher Pfad zur IP-Freigabeliste: der Relay ist dann auch im LAN
    // erreichbar (noetig, wenn die Ausgabe auf einem ZWEITEN PC laeuft), laesst
    // aber nur dieselben Geraete durch wie die Bridge selbst.
    public TcpRelay(int listenPort, string configPath, string fallbackHost, int fallbackPort, string allowedIpsPath) {
      _listenPort = listenPort;
      _configPath = configPath;
      _fallbackHost = fallbackHost;
      _fallbackPort = fallbackPort;
      _allowedIpsPath = allowedIpsPath;
    }

    // Ohne Freigabeliste bleibt es beim bisherigen Verhalten: nur lokal.
    private bool IsRemoteAllowed(TcpClient client) {
      if (_allowedIpsPath == null) return true;
      string ip = null;
      try {
        IPEndPoint ep = client.Client.RemoteEndPoint as IPEndPoint;
        if (ep != null) ip = ep.Address.ToString();
      } catch { }
      if (ip == null) return false;
      if (ip.StartsWith("::ffff:")) ip = ip.Substring(7);
      if (ip == "127.0.0.1" || ip == "::1") return true;          // eigener PC immer
      try {
        foreach (IPAddress own in Dns.GetHostAddresses(Dns.GetHostName())) {
          if (own.ToString().Split('%')[0] == ip) return true;    // eigene LAN-Adressen immer
        }
      } catch { }
      try {
        string raw = File.ReadAllText(_allowedIpsPath);
        bool anyListed = false;
        foreach (Match m in Regex.Matches(raw, "\"([0-9a-fA-F\\.:]{3,45})\"")) {
          string entry = m.Groups[1].Value;
          if (entry == "ips") continue;
          anyListed = true;
          if (entry == ip) return true;
        }
        if (!anyListed) return false;                             // leere Liste = nur dieser PC
      } catch { }
      return false;
    }

    public void Start() {
      // Auf allen Adressen lauschen; der Zugriff wird pro Verbindung geprueft.
      _listener = new TcpListener(_allowedIpsPath == null ? IPAddress.Loopback : IPAddress.Any, _listenPort);
      _listener.Start();
      _running = true;
      Thread t = new Thread(AcceptLoop);
      t.IsBackground = true;
      t.Name = "KappiWsRelayAccept";
      t.Start();
    }

    private void AcceptLoop() {
      while (_running) {
        TcpClient client = null;
        try { client = _listener.AcceptTcpClient(); }
        catch { if (!_running) break; else continue; }
        TcpClient c = client;
        Thread ht = new Thread(delegate() { Handle(c); });
        ht.IsBackground = true;
        ht.Start();
      }
    }

    private void ReadTarget(out string host, out int port) {
      host = _fallbackHost;
      port = _fallbackPort;
      try {
        string raw = File.ReadAllText(_configPath);
        Match mh = Regex.Match(raw, "\"host\"\\s*:\\s*\"([^\"]+)\"");
        Match mp = Regex.Match(raw, "\"port\"\\s*:\\s*(\\d+)");
        if (mh.Success && mh.Groups[1].Value.Length > 0) host = mh.Groups[1].Value;
        int p;
        if (mp.Success && int.TryParse(mp.Groups[1].Value, out p) && p > 0 && p <= 65535) port = p;
      } catch { }
    }

    private void Handle(TcpClient client) {
      TcpClient server = null;
      try {
        if (!IsRemoteAllowed(client)) { try { client.Close(); } catch { } return; }
        string host; int port;
        ReadTarget(out host, out port);
        client.NoDelay = true;
        server = new TcpClient();
        server.NoDelay = true;
        server.Connect(host, port);
        NetworkStream cs = client.GetStream();
        NetworkStream ss = server.GetStream();
        Thread up = new Thread(delegate() { Pump(cs, ss); });
        up.IsBackground = true;
        up.Start();
        Pump(ss, cs);
        try { up.Join(1000); } catch { }
      } catch { }
      finally {
        try { if (server != null) server.Close(); } catch { }
        try { client.Close(); } catch { }
      }
    }

    private void Pump(NetworkStream from, NetworkStream to) {
      byte[] buf = new byte[16384];
      try {
        int n;
        while ((n = from.Read(buf, 0, buf.Length)) > 0) {
          to.Write(buf, 0, n);
          to.Flush();
        }
      } catch { }
      try { to.Close(); } catch { }
      try { from.Close(); } catch { }
    }
  }
}
'@ -ErrorAction Stop
} catch {}

function Start-WsRelayProxy {
  try {
    $relay = New-Object KappiProxy.TcpRelay -ArgumentList $WsProxyPort, $WebSocketConfigPath, '127.0.0.1', 8081, $AllowedIpsPath
    $relay.Start()
    $script:WsRelay = $relay
    Write-Host "WS-Relay-Proxy laeuft auf 127.0.0.1:$WsProxyPort -> Streamer.bot (Ziel aus websocket-config.json)"
  } catch {
    Write-Host "WS-Relay-Proxy konnte nicht starten: $($_.Exception.Message)"
  }
}

function Get-ForegroundProcessName {
  try {
    $h = [KappiFg.Win]::GetForegroundWindow()
    if ($h -eq [IntPtr]::Zero) { return '' }
    $procId = 0
    [KappiFg.Win]::GetWindowThreadProcessId($h, [ref]$procId) | Out-Null
    if ($procId -le 0) { return '' }
    $p = Get-Process -Id $procId -ErrorAction SilentlyContinue
    if ($p) { return ($p.ProcessName.ToLowerInvariant() + '.exe') }
  } catch {}
  return ''
}

function Read-ExcludedApps {
  try {
    if (Test-Path -LiteralPath $ExcludedAppsPath) {
      $o = (Get-Content -LiteralPath $ExcludedAppsPath -Raw -ErrorAction Stop) | ConvertFrom-Json -ErrorAction Stop
      if ($null -ne $o -and $null -ne $o.apps) {
        return @(@($o.apps) | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } | Where-Object { $_ })
      }
    }
  } catch {}
  return @()
}

# Overlay-Ausgabe an/aus. AUS blendet das Overlay nur AUS (Suspend), die EXE + ihr Port
# bleiben – anders als früher, wo Stop die EXE killte und der Watchdog die Bridge mitriss.
function Read-OverlayOutputEnabled {
  if($script:ProgramOutputUntil -gt (Get-NowMilliseconds)){
    $currentTime=if([IO.File]::Exists($OverlayOutputPath)){[IO.File]::GetLastWriteTimeUtc($OverlayOutputPath).Ticks}else{0}
    if($currentTime -eq $script:ProgramOutputInitialFileTime){return $false}
    # A deliberate hotkey/file change overrides a pending Windows start delay.
    $script:ProgramOutputUntil=0
  }
  try {
    if (Test-Path -LiteralPath $OverlayOutputPath) {
      $o = (Get-Content -LiteralPath $OverlayOutputPath -Raw -ErrorAction Stop) | ConvertFrom-Json -ErrorAction Stop
      if ($null -ne $o -and $null -ne $o.enabled) { return [bool]$o.enabled }
    }
  } catch {}
  return $true  # Standard: Ausgabe an
}
function Write-OverlayOutputEnabled([bool]$Enabled) {
  $script:ProgramOutputUntil=0
  try {
    $dir = Split-Path -Parent $OverlayOutputPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Set-Content -LiteralPath $OverlayOutputPath -Value ('{"enabled":' + $(if ($Enabled) { 'true' } else { 'false' }) + '}') -Encoding UTF8
  } catch {}
}

# --- Globaler Pause-Hotkey: Konfig fuer die EXE ablegen (vk = Windows-Tastencode + Modifier) ---
function Read-PauseHotkeyJson {
  try {
    if (Test-Path -LiteralPath $PauseHotkeyPath) {
      $raw = Get-Content -LiteralPath $PauseHotkeyPath -Raw -ErrorAction Stop
      if (-not [string]::IsNullOrWhiteSpace($raw)) { return $raw }
    }
  } catch {}
  return '{"vk":0,"ctrl":false,"alt":false,"shift":false,"display":""}'
}
function Write-PauseHotkeyJson {
  param([object]$Incoming)
  $vk = 0; $ctrl = $false; $alt = $false; $shift = $false; $display = ''
  if ($null -ne $Incoming) {
    if ($null -ne $Incoming.vk) { try { $vk = [int]$Incoming.vk } catch { $vk = 0 } }
    if ($null -ne $Incoming.ctrl) { $ctrl = [bool]$Incoming.ctrl }
    if ($null -ne $Incoming.alt) { $alt = [bool]$Incoming.alt }
    if ($null -ne $Incoming.shift) { $shift = [bool]$Incoming.shift }
    if ($null -ne $Incoming.display) { $display = [string]$Incoming.display }
  }
  if ($vk -lt 0 -or $vk -gt 255) { $vk = 0 }
  $json = '{"vk":' + $vk + ',"ctrl":' + $(if ($ctrl) { 'true' } else { 'false' }) + ',"alt":' + $(if ($alt) { 'true' } else { 'false' }) + ',"shift":' + $(if ($shift) { 'true' } else { 'false' }) + ',"display":"' + (Escape-JsonString $display) + '"}'
  try {
    $dir = Split-Path -Parent $PauseHotkeyPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Set-Content -LiteralPath $PauseHotkeyPath -Value $json -Encoding UTF8
  } catch {}
  return ('{"ok":true,"saved":' + $json + '}')
}

# --- Serverseitiger UI-Zustand: ERSETZT den bisherigen localStorage der Einstellungsseite ---
# Ein einziges JSON-Objekt {schluessel:wert(string)}. Dadurch sind alle Einstellungen
# browserunabhaengig (jeder Browser + das Overlay lesen denselben Stand von der Platte).
$UiStatePrivateKeys = @(
  'kappi.twitch.token',
  'kappi.twitch.clientId',
  'kappi.streamerbot.websocketPassword'
)
function Test-UiStatePrivateKey {
  param([string]$Key)
  return $UiStatePrivateKeys -contains ([string]$Key)
}
function Convert-UiStateMapToJson {
  param([hashtable]$Map)
  $parts = @()
  foreach ($k in @($Map.Keys | Sort-Object)) {
    $parts += ('"' + (Escape-JsonString ([string]$k)) + '":"' + (Escape-JsonString ([string]$Map[$k])) + '"')
  }
  return '{' + ($parts -join ',') + '}'
}
function Read-PrivateUiStateMap {
  $map = @{}
  try {
    if (Test-Path -LiteralPath $PrivateUiStatePath -PathType Leaf) {
      $encoded = (Get-Content -LiteralPath $PrivateUiStatePath -Raw -ErrorAction Stop).Trim()
      if ($encoded) {
        $protected = [Convert]::FromBase64String($encoded)
        $entropy = [Text.Encoding]::UTF8.GetBytes('FreakShow.UiPrivateState.v1')
        $plain = [Security.Cryptography.ProtectedData]::Unprotect(
          $protected,
          $entropy,
          [Security.Cryptography.DataProtectionScope]::CurrentUser
        )
        $json = [Text.Encoding]::UTF8.GetString($plain)
        $obj = $json | ConvertFrom-Json -ErrorAction Stop
        if ($obj) {
          foreach ($p in $obj.PSObject.Properties) {
            if (Test-UiStatePrivateKey ([string]$p.Name)) { $map[[string]$p.Name] = [string]$p.Value }
          }
        }
      }
    }
  } catch {
    Write-Host ('Private UI state could not be read: ' + $_.Exception.Message)
  }
  return $map
}
function Write-PrivateUiStateMap {
  param([hashtable]$Map)
  try {
    $dir = Split-Path -Parent $PrivateUiStatePath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $plain = [Text.Encoding]::UTF8.GetBytes((Convert-UiStateMapToJson $Map))
    $entropy = [Text.Encoding]::UTF8.GetBytes('FreakShow.UiPrivateState.v1')
    $protected = [Security.Cryptography.ProtectedData]::Protect(
      $plain,
      $entropy,
      [Security.Cryptography.DataProtectionScope]::CurrentUser
    )
    [Convert]::ToBase64String($protected) | Set-Content -LiteralPath $PrivateUiStatePath -Encoding ASCII -NoNewline
    return $true
  } catch {
    Write-Host ('Private UI state could not be written: ' + $_.Exception.Message)
    return $false
  }
}
function Move-LegacyPrivateUiState {
  $publicMap = @{}
  try {
    if (Test-Path -LiteralPath $UiStatePath) {
      $raw = Get-Content -LiteralPath $UiStatePath -Raw -ErrorAction Stop
      if (-not [string]::IsNullOrWhiteSpace($raw)) {
        $obj = $raw | ConvertFrom-Json -ErrorAction Stop
        if ($obj) { foreach ($p in $obj.PSObject.Properties) { $publicMap[[string]$p.Name] = [string]$p.Value } }
      }
    }
  } catch {}
  $privateMap = Read-PrivateUiStateMap
  $changed = $false
  foreach ($key in $UiStatePrivateKeys) {
    if ($publicMap.ContainsKey($key)) {
      $privateMap[$key] = [string]$publicMap[$key]
      $publicMap.Remove($key)
      $changed = $true
    }
  }
  if ($changed -and (Write-PrivateUiStateMap $privateMap)) {
    try { Set-Content -LiteralPath $UiStatePath -Value (Convert-UiStateMapToJson $publicMap) -Encoding UTF8 } catch {}
  }
}
function Read-UiStateJson {
  Move-LegacyPrivateUiState
  try {
    if (Test-Path -LiteralPath $UiStatePath) {
      $raw = Get-Content -LiteralPath $UiStatePath -Raw -ErrorAction Stop
      if (-not [string]::IsNullOrWhiteSpace($raw)) { return $raw }
    }
  } catch {}
  return '{}'
}
function Read-PrivateUiStateJson {
  Move-LegacyPrivateUiState
  return (Convert-UiStateMapToJson (Read-PrivateUiStateMap))
}
function Write-UiStateJson {
  param([string]$Body)
  # $Body ist bereits als JSON validiert (der Aufrufer hat ConvertFrom-Json geprueft).
  if ([string]::IsNullOrWhiteSpace($Body)) { $Body = '{}' }
  try {
    $dir = Split-Path -Parent $UiStatePath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Set-Content -LiteralPath $UiStatePath -Value $Body -Encoding UTF8
  } catch { return '{"ok":false,"error":"write failed"}' }
  return '{"ok":true}'
}
# Delta-Merge: {"set":{k:v,...},"del":[k,...]} in die bestehende Datei EINFUEGEN, statt sie zu
# ersetzen. So ueberschreibt ein alter Tab nur SEINE geaenderten Schluessel, nicht die der anderen
# (Grundlage der Live-Sync zwischen mehreren Tabs/PCs). Die Bridge arbeitet sequentiell -> rennfrei.
function Merge-UiStateJson {
  param([string]$Body)
  Move-LegacyPrivateUiState
  $cur = @{}
  $private = Read-PrivateUiStateMap
  try {
    if (Test-Path -LiteralPath $UiStatePath) {
      $raw = Get-Content -LiteralPath $UiStatePath -Raw -ErrorAction Stop
      if (-not [string]::IsNullOrWhiteSpace($raw)) {
        $obj = $raw | ConvertFrom-Json -ErrorAction Stop
        if ($obj) { foreach ($p in $obj.PSObject.Properties) { $cur[$p.Name] = [string]$p.Value } }
      }
    }
  } catch {}
  try {
    $delta = if ([string]::IsNullOrWhiteSpace($Body)) { $null } else { $Body | ConvertFrom-Json -ErrorAction Stop }
  } catch { return '{"ok":false,"error":"bad json"}' }
  if ($null -ne $delta) {
    if ($null -ne $delta.set) {
      foreach ($p in $delta.set.PSObject.Properties) {
        $key = [string]$p.Name
        if (Test-UiStatePrivateKey $key) { $private[$key] = [string]$p.Value }
        else { $cur[$key] = [string]$p.Value }
      }
    }
    if ($null -ne $delta.del) {
      foreach ($k in @($delta.del)) {
        $kk = [string]$k
        if (Test-UiStatePrivateKey $kk) {
          if ($private.ContainsKey($kk)) { $private.Remove($kk) }
        } elseif ($cur.ContainsKey($kk)) {
          $cur.Remove($kk)
        }
      }
    }
  }
  $json = Convert-UiStateMapToJson $cur
  try {
    $dir = Split-Path -Parent $UiStatePath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Set-Content -LiteralPath $UiStatePath -Value $json -Encoding UTF8
    if (-not (Write-PrivateUiStateMap $private)) { return '{"ok":false,"error":"private write failed"}' }
  } catch { return '{"ok":false,"error":"write failed"}' }
  return '{"ok":true}'
}

# --- Game-Steuerung: gemeinsame Konfiguration fuer alle Browser/PCs + sichere AHK-Ausfuehrung ---
function Normalize-GameProcessName {
  param([object]$Value)
  $name = ([string]$Value).Trim()
  if ($name -match '(?i)\.exe$') { $name = $name.Substring(0, $name.Length - 4).Trim() }
  if (-not $name -or $name.Length -gt 120) { return '' }
  # Keine Pfade, Wildcards, Argumente oder Shell-Zeichen. Der Name wird spaeter
  # ausschliesslich exakt gegen ProcessName verglichen.
  if ($name -notmatch '^[A-Za-z0-9][A-Za-z0-9_. -]{0,119}$') { return '' }
  return $name
}

function Test-ProtectedGameProcessName {
  param([string]$Name)
  $nameLower = ([string]$Name).Trim().ToLowerInvariant()
  $protected = @(
    'freakshow','freakshowupdater','powershell','pwsh','explorer','streamer.bot','streamerbot',
    'obs64','obs32','system','idle','registry','smss','csrss','wininit','winlogon','services',
    'lsass','svchost','fontdrvhost','dwm','sihost','taskhostw','conhost','audiodg','spoolsv'
  )
  return $protected -contains $nameLower
}

function Get-ExactGameProcesses {
  param([string]$Name)
  $safeName = Normalize-GameProcessName $Name
  if (-not $safeName -or (Test-ProtectedGameProcessName $safeName)) { return @() }
  $result = @()
  foreach ($process in @(Get-Process -ErrorAction SilentlyContinue)) {
    try {
      if ($process.Id -ne $PID -and ([string]$process.ProcessName).Equals($safeName, [System.StringComparison]::OrdinalIgnoreCase)) {
        $result += $process
      }
    } catch {}
  }
  return @($result)
}

function Get-GameProcessKillTargets {
  param([string]$Name)
  $safeName = Normalize-GameProcessName $Name
  if (-not $safeName -or (Test-ProtectedGameProcessName $safeName)) { return @() }

  $names = @($safeName)
  # Unreal-Spiele starten haeufig ueber einen kleinen Launcher-Prozess und
  # fuehren das eigentliche Spiel als "*-Win64-Shipping.exe" aus. Wird nur
  # der Shipping-Prozess beendet, kann der Launcher weiterlaufen oder das
  # Spiel erneut festhalten. Deshalb wird der exakt abgeleitete Launcher-Name
  # sicher mit einbezogen; Plattform-Launcher wie Steam bleiben geschuetzt.
  if ($safeName -match '^(?<launcher>.+?)-(?:Win32|Win64|Linux)-Shipping(?:-.+)?$') {
    $launcherName = Normalize-GameProcessName $Matches.launcher
    if ($launcherName -and -not (Test-ProtectedGameProcessName $launcherName) -and $names -notcontains $launcherName) {
      $names += $launcherName
    }
  }

  $result = @()
  foreach ($candidateName in $names) {
    foreach ($process in @(Get-ExactGameProcesses $candidateName)) {
      if (-not @($result | Where-Object { $_.Id -eq $process.Id }).Count) { $result += $process }
    }
  }
  return @($result)
}

function Stop-GameProcessTreeNow {
  param([int]$ProcessId)
  if ($ProcessId -le 0 -or $ProcessId -eq $PID) { return $false }
  if (-not (Get-Process -Id $ProcessId -ErrorAction SilentlyContinue)) { return $true }
  try {
    $taskkill = Start-Process -FilePath 'taskkill.exe' -ArgumentList @('/PID',([string]$ProcessId),'/T','/F') -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
    if ($taskkill.ExitCode -eq 0 -or -not (Get-Process -Id $ProcessId -ErrorAction SilentlyContinue)) { return $true }
  } catch {
    try {
      Stop-Process -Id $ProcessId -Force -ErrorAction Stop
      if (-not (Get-Process -Id $ProcessId -ErrorAction SilentlyContinue)) { return $true }
    } catch {}
  }

  # Erhoeht gestartete Spiele duerfen nur nach der exakt validierten Prozess-ID
  # beendet werden. Falls noetig erscheint dafuer einmalig die Windows-UAC-Abfrage.
  try {
    $elevatedTaskkill = Start-Process -FilePath 'taskkill.exe' -ArgumentList @('/PID',([string]$ProcessId),'/T','/F') -Verb RunAs -Wait -PassThru -ErrorAction Stop
    return ($elevatedTaskkill.ExitCode -eq 0 -or -not (Get-Process -Id $ProcessId -ErrorAction SilentlyContinue))
  } catch {
    return $false
  }
}

function Get-GameControlProcessesJson {
  $entries = @{}
  foreach ($process in @(Get-Process -ErrorAction SilentlyContinue)) {
    try {
      if ($process.Id -eq $PID -or $process.MainWindowHandle -eq 0) { continue }
      $name = Normalize-GameProcessName $process.ProcessName
      if (-not $name -or (Test-ProtectedGameProcessName $name)) { continue }
      $key = $name.ToLowerInvariant()
      $title = ([string]$process.MainWindowTitle).Trim()
      if (-not $entries.ContainsKey($key)) {
        $entries[$key] = [ordered]@{ name = $name; title = $(if ($title) { $title } else { $name }); instances = 1 }
      } else {
        $entries[$key].instances = [int]$entries[$key].instances + 1
        if ($title -and ([string]$entries[$key].title -eq [string]$entries[$key].name)) { $entries[$key].title = $title }
      }
    } catch {}
  }
  $processes = @($entries.Values | Sort-Object @{ Expression = { ([string]$_.title).ToLowerInvariant() } })
  return ([ordered]@{ ok = $true; processes = $processes } | ConvertTo-Json -Depth 5 -Compress)
}

function Start-DeferredGameProcessKill {
  param([int[]]$ProcessIds, [int]$DelayMs)
  $ids = @()
  foreach ($rawId in @($ProcessIds)) {
    $id = [int]$rawId
    if ($id -gt 0 -and $id -ne $PID -and $ids -notcontains $id) { $ids += $id }
  }
  if ($ids.Count -eq 0) { return }
  $delay = Clamp-Int -Value $DelayMs -Fallback 3000 -Min 500 -Max 30000
  # Nur validierte Integer-IDs werden in den Hilfsprozess eingebaut. Dadurch gibt
  # es keinen frei konfigurierbaren Shell-/PowerShell-Code in der Weboberflaeche.
  $scriptText = 'Start-Sleep -Milliseconds ' + $delay + '; foreach ($targetId in @(' + ($ids -join ',') + ')) { Start-Process -FilePath taskkill.exe -ArgumentList @(''/PID'',([string]$targetId),''/T'',''/F'') -WindowStyle Hidden -Wait -ErrorAction SilentlyContinue | Out-Null; Stop-Process -Id $targetId -Force -ErrorAction SilentlyContinue }'
  $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($scriptText))
  Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-EncodedCommand',$encoded) -WindowStyle Hidden | Out-Null
}

function Invoke-GameKillControl {
  param([object]$Item, [string]$Id)
  $processName = Normalize-GameProcessName $Item.processName
  if (-not $processName) { throw 'Kein gültiges Spiel ausgewählt.' }
  if (Test-ProtectedGameProcessName $processName) { throw 'Dieser Prozess ist geschützt und darf nicht beendet werden.' }
  $targets = @(Get-GameProcessKillTargets $processName)
  if ($targets.Count -eq 0) { throw 'Das ausgewählte Spiel läuft nicht.' }
  $modeRaw = ([string]$Item.killMode).Trim().ToLowerInvariant()
  $mode = if ($modeRaw -eq 'force') { 'force' } elseif ($modeRaw -eq 'graceful') { 'graceful' } else { 'graceful-force' }
  $timeoutMs = Clamp-Int -Value $Item.killTimeoutMs -Fallback 3000 -Min 500 -Max 30000
  $ids = @($targets | ForEach-Object { [int]$_.Id })
  $requested = 0
  if ($mode -eq 'force') {
    # Zuerst den abgeleiteten Launcher beenden. taskkill /T nimmt dabei den
    # Shipping-Prozess direkt mit; der zweite Durchlauf faengt verwaiste
    # Kindprozesse ab.
    $orderedTargets = @($targets | Sort-Object @{ Expression = { if ([string]$_.ProcessName -eq $processName) { 1 } else { 0 } } })
    foreach ($process in $orderedTargets) {
      if (Stop-GameProcessTreeNow -ProcessId ([int]$process.Id)) { $requested++ }
    }
    Start-Sleep -Milliseconds 200
    $remaining = @(Get-GameProcessKillTargets $processName)
    if ($remaining.Count -gt 0) {
      throw 'Das Spiel konnte nicht vollständig beendet werden. Bitte FreakShow gegebenenfalls als Administrator starten.'
    }
  } else {
    foreach ($process in $targets) {
      try { if ($process.CloseMainWindow()) { $requested++ } } catch {}
    }
    if ($mode -eq 'graceful-force') { Start-DeferredGameProcessKill -ProcessIds $ids -DelayMs $timeoutMs }
  }
  return ([ordered]@{
    ok = $true; id = $Id; actionType = 'kill'; processName = $processName; mode = $mode
    instances = $targets.Count; requested = $requested; timeoutMs = $(if ($mode -eq 'graceful-force') { $timeoutMs } else { 0 })
  } | ConvertTo-Json -Depth 4 -Compress)
}

function Normalize-GameControlKey {
  param([object]$Value)
  $key = ([string]$Value).Trim().ToUpperInvariant()
  switch ($key) {
    'ESCAPE' { $key = 'ESC' }
    'RETURN' { $key = 'ENTER' }
    'SPACEBAR' { $key = 'SPACE' }
    'CONTROL' { $key = 'LCTRL' }
    'CTRL' { $key = 'LCTRL' }
    'STRG' { $key = 'LCTRL' }
    'LCONTROL' { $key = 'LCTRL' }
    'RCONTROL' { $key = 'RCTRL' }
    'SHIFT' { $key = 'LSHIFT' }
    'ALT' { $key = 'LALT' }
    'LMENU' { $key = 'LALT' }
    'RMENU' { $key = 'RALT' }
    'ARROWUP' { $key = 'UP' }
    'ARROWDOWN' { $key = 'DOWN' }
    'ARROWLEFT' { $key = 'LEFT' }
    'ARROWRIGHT' { $key = 'RIGHT' }
    'PAGEUP' { $key = 'PGUP' }
    'PAGEDOWN' { $key = 'PGDN' }
  }
  if ($key -match '^[A-Z0-9]$' -or $key -match '^F([1-9]|1[0-9]|2[0-4])$' -or $key -match '^SC[0-9A-F]{3}$') { return $key }
  if (@('UP','DOWN','LEFT','RIGHT','SPACE','ENTER','TAB','ESC','BACKSPACE','DELETE','INSERT','HOME','END','PGUP','PGDN','LCTRL','RCTRL','LALT','RALT','LSHIFT','RSHIFT') -contains $key) { return $key }
  return ''
}

function ConvertTo-GameControlKeyArray {
  param([object]$Value)
  $result = @()
  foreach ($raw in @($Value)) {
    foreach ($part in ([string]$raw -split '/')) {
      $key = Normalize-GameControlKey $part
      if ($key -and $result -notcontains $key) { $result += $key }
    }
  }
  return $result
}

function Normalize-GameControlsObject {
  param([object]$Incoming)
  $keyboardLayout = 'de-iso'
  if ($null -ne $Incoming -and ([string]$Incoming.keyboardLayout).Trim().ToLowerInvariant() -eq 'en-ansi') { $keyboardLayout = 'en-ansi' }
  $groups = @()
  if ($null -ne $Incoming -and $null -ne $Incoming.groups) {
    foreach ($rawGroup in @($Incoming.groups)) {
      $group = ([string]$rawGroup).Trim()
      if ($group.Length -gt 80) { $group = $group.Substring(0, 80) }
      if ($group -and $groups -notcontains $group) { $groups += $group }
    }
  }

  $items = @()
  if ($null -ne $Incoming -and $null -ne $Incoming.items) {
    foreach ($source in @($Incoming.items)) {
      if ($null -eq $source) { continue }
      $id = ([string]$source.id).Trim() -replace '[^A-Za-z0-9._-]', ''
      if (-not $id) { $id = 'game-' + [guid]::NewGuid().ToString('N') }
      if ($id.Length -gt 120) { $id = $id.Substring(0, 120) }
      $name = ([string]$source.name).Trim(); if (-not $name) { $name = 'Game-Steuerung' }; if ($name.Length -gt 80) { $name = $name.Substring(0, 80) }
      $group = ([string]$source.group).Trim(); if ($group.Length -gt 80) { $group = $group.Substring(0, 80) }
      if ($group -and $groups -notcontains $group) { $groups += $group }
      $enabled = if ($null -ne $source.enabled) { [bool]$source.enabled } else { $true }
      $actionType = if (([string]$source.actionType).Trim().ToLowerInvariant() -eq 'kill') { 'kill' } else { 'keyboard' }
      $triggerOn = if ($null -ne $source.triggerOn) { [bool]$source.triggerOn } else { $false }
      $tapAfter = if ($null -ne $source.tapAfter) { [bool]$source.tapAfter } else { $false }
      $blockPhysical = if ($null -ne $source.blockPhysical) { [bool]$source.blockPhysical } else { $true }
      $dynamicInput = if ($actionType -eq 'keyboard' -and $null -ne $source.dynamicInput) { [bool]$source.dynamicInput } else { $false }
      $holdMs = Clamp-Int -Value $source.holdMs -Fallback 5000 -Min 50 -Max 600000
      $requestedMode = ([string]$source.actionMode).Trim().ToLowerInvariant()
      $actionMode = if ($requestedMode -eq 'repeat') { 'repeat' } elseif ($requestedMode -eq 'tap') { 'tap' } elseif ($requestedMode -eq 'block') { 'block' } else { 'hold' }
      $repeatIntervalMs = Clamp-Int -Value $source.repeatIntervalMs -Fallback 100 -Min 25 -Max 2000
      $trigger = ([string]$source.trigger).Trim(); if ($trigger.Length -gt 120) { $trigger = $trigger.Substring(0, 120) }
      $processName = Normalize-GameProcessName $source.processName
      $killModeRaw = ([string]$source.killMode).Trim().ToLowerInvariant()
      $killMode = if ($killModeRaw -eq 'force') { 'force' } elseif ($killModeRaw -eq 'graceful') { 'graceful' } else { 'graceful-force' }
      $killTimeoutMs = Clamp-Int -Value $source.killTimeoutMs -Fallback 3000 -Min 500 -Max 30000
      # Verknuepfung mit einem vorhandenen, im Bilder-Reiter positionierten Bild.
      # Pfad und alte Positionsfelder bleiben als Rueckwaertskompatibilitaet erhalten.
      $statusImageId = ([string]$source.statusImageId).Trim() -replace '[^A-Za-z0-9._-]', ''
      if ($statusImageId.Length -gt 120) { $statusImageId = $statusImageId.Substring(0, 120) }
      $statusImagePath = ([string]$source.statusImagePath).Trim().Replace('\', '/').TrimStart('/')
      if ($statusImagePath.Length -gt 500 -or $statusImagePath -match '(^|/)\.\.(/|$)' -or $statusImagePath -match '[\x00-\x1F:*?"<>|]') { $statusImagePath = '' }
      $statusImageName = ([string]$source.statusImageName).Trim()
      if (-not $statusImageName -and $statusImagePath) { $statusImageName = [System.IO.Path]::GetFileNameWithoutExtension($statusImagePath) }
      if ($statusImageName.Length -gt 80) { $statusImageName = $statusImageName.Substring(0, 80) }
      $statusImageOn = if (($statusImageId -or $statusImagePath) -and $null -ne $source.statusImageOn) { [bool]$source.statusImageOn } else { $false }
      $statusImageX = Clamp-Int -Value $source.statusImageX -Fallback 35 -Min 0 -Max 99
      $statusImageY = Clamp-Int -Value $source.statusImageY -Fallback 35 -Min 0 -Max 99
      $statusImageWidth = Clamp-Int -Value $source.statusImageWidth -Fallback 30 -Min 1 -Max 100
      $statusImageHeight = Clamp-Int -Value $source.statusImageHeight -Fallback 30 -Min 1 -Max 100
      if ($statusImageX + $statusImageWidth -gt 100) { $statusImageX = 100 - $statusImageWidth }
      if ($statusImageY + $statusImageHeight -gt 100) { $statusImageY = 100 - $statusImageHeight }
      $statusImageOpacity = Clamp-Int -Value $source.statusImageOpacity -Fallback 100 -Min 0 -Max 100
      $items += [ordered]@{
        id = $id; name = $name; group = $group; enabled = $enabled; actionType = $actionType
        keys = @(ConvertTo-GameControlKeyArray $source.keys); holdMs = $holdMs
        actionMode = $actionMode; repeatIntervalMs = $repeatIntervalMs
        tapAfter = $tapAfter; blockPhysical = $blockPhysical; dynamicInput = $dynamicInput
        processName = $processName; killMode = $killMode; killTimeoutMs = $killTimeoutMs
        trigger = $trigger; triggerOn = $triggerOn
        statusImageOn = $statusImageOn; statusImageId = $statusImageId; statusImagePath = $statusImagePath; statusImageName = $statusImageName
        statusImageX = $statusImageX; statusImageY = $statusImageY
        statusImageWidth = $statusImageWidth; statusImageHeight = $statusImageHeight
        statusImageOpacity = $statusImageOpacity
      }
    }
  }

  $groupTriggers = [ordered]@{}
  if ($null -ne $Incoming -and $null -ne $Incoming.groupTriggers) {
    foreach ($property in $Incoming.groupTriggers.PSObject.Properties) {
      $group = ([string]$property.Name).Trim()
      $trigger = ([string]$property.Value).Trim()
      if ($group.Length -gt 80) { $group = $group.Substring(0, 80) }
      if ($trigger.Length -gt 120) { $trigger = $trigger.Substring(0, 120) }
      if ($group -and $trigger -and $groups -contains $group) { $groupTriggers[$group] = $trigger }
    }
  }

  $groupColors = [ordered]@{}
  if ($null -ne $Incoming -and $null -ne $Incoming.groupColors) {
    foreach ($property in $Incoming.groupColors.PSObject.Properties) {
      $group = ([string]$property.Name).Trim()
      $color = ([string]$property.Value).Trim().ToLowerInvariant()
      if ($group.Length -gt 80) { $group = $group.Substring(0, 80) }
      if ($group -and $color -match '^#[0-9a-f]{6}$' -and $groups -contains $group) { $groupColors[$group] = $color }
    }
  }

  $collapsed = [ordered]@{}
  if ($null -ne $Incoming -and $null -ne $Incoming.collapsed) {
    foreach ($property in $Incoming.collapsed.PSObject.Properties) {
      if ([bool]$property.Value) { $collapsed[[string]$property.Name] = 1 }
    }
  }
  return [ordered]@{ ok = $true; groups = $groups; items = $items; collapsed = $collapsed; groupTriggers = $groupTriggers; groupColors = $groupColors; keyboardLayout = $keyboardLayout; version = 1; updatedAt = (Get-NowMilliseconds) }
}

function Read-GameControlsJson {
  try {
    if (Test-Path -LiteralPath $GameControlsPath) {
      $raw = Get-Content -LiteralPath $GameControlsPath -Raw -ErrorAction Stop
      if (-not [string]::IsNullOrWhiteSpace($raw)) { return $raw }
    }
  } catch {}
  return '{"ok":true,"groups":[],"items":[],"collapsed":{},"groupTriggers":{},"groupColors":{},"version":1}'
}

function Write-GameControlsJson {
  param([object]$Incoming)
  $previous = $null
  try { $previous = (Read-GameControlsJson) | ConvertFrom-Json -ErrorAction Stop } catch {}
  $normalized = Normalize-GameControlsObject $Incoming
  $json = $normalized | ConvertTo-Json -Depth 10 -Compress
  try {
    $dir = Split-Path -Parent $GameControlsPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Set-Content -LiteralPath $GameControlsPath -Value $json -Encoding UTF8
  } catch { throw 'Game-Steuerungen konnten nicht gespeichert werden.' }
  # Ein ausgeschalteter oder geloeschter Eintrag muss laufende Tastendruecke
  # sofort freigeben. Das ist die serverseitige Absicherung fuer alle Browser/PCs.
  if ($null -ne $previous) {
    foreach ($oldItem in @($previous.items)) {
      if ($null -eq $oldItem -or $oldItem.enabled -eq $false) { continue }
      $oldId = ([string]$oldItem.id).Trim()
      if (-not $oldId) { continue }
      $stillEnabled = $false
      foreach ($newItem in @($normalized.items)) {
        if ([string]$newItem.id -eq $oldId -and $newItem.enabled -ne $false) { $stillEnabled = $true; break }
      }
      if (-not $stillEnabled) { Stop-GameControlById -Id $oldId | Out-Null }
    }
  }
  return $json
}

function Remove-FinishedGameControlRuns {
  $active = @()
  foreach ($run in @($script:GameControlRuns)) {
    $finished = $false
    try { $finished = $run.Process.HasExited } catch { $finished = $true }
    if ($finished) {
      try { if (Test-Path -LiteralPath $run.CancelPath) { Remove-Item -LiteralPath $run.CancelPath -Force } } catch {}
    } else {
      $active += $run
    }
  }
  $script:GameControlRuns = @($active)
}

function Stop-GameControlById {
  param([string]$Id)
  $Id = ($Id.Trim() -replace '[^A-Za-z0-9._-]', '')
  if (-not $Id) { return 0 }
  Remove-FinishedGameControlRuns
  $count = 0
  foreach ($run in @($script:GameControlRuns)) {
    if ([string]$run.Id -ne $Id) { continue }
    try {
      if (Test-Path -LiteralPath $run.CancelPath) { Remove-Item -LiteralPath $run.CancelPath -Force }
      $count++
    } catch {}
  }
  return $count
}

function Stop-GameControl {
  param([object]$Incoming)
  $id = if ($null -ne $Incoming -and $null -ne $Incoming.id) { (([string]$Incoming.id).Trim() -replace '[^A-Za-z0-9._-]', '') } else { '' }
  if (-not $id) { throw 'Game-Steuerung ohne ID.' }
  $count = Stop-GameControlById -Id $id
  return ('{"ok":true,"id":"' + (Escape-JsonString $id) + '","signalled":' + $count + '}')
}

function Find-AutoHotkeyV2 {
  $candidates = @(
    (Join-Path $AutoHotkeyRuntimeRoot 'AutoHotkey64.exe'),
    (Join-Path $env:ProgramFiles 'AutoHotkey\v2\AutoHotkey64.exe'),
    (Join-Path $env:ProgramFiles 'AutoHotkey\v2\AutoHotkey.exe')
  )
  foreach ($candidate in $candidates) { if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) { return $candidate } }
  return ''
}

function Install-AutoHotkeyV2 {
  $installer = Join-Path $GameAutomationRoot 'install-autohotkey-runtime.ps1'
  if (-not (Test-Path -LiteralPath $installer -PathType Leaf)) {
    throw 'automation\install-autohotkey-runtime.ps1 fehlt.'
  }

  . $installer -RuntimeRoot $AutoHotkeyRuntimeRoot -Quiet
  $runner = Install-FreakShowAutoHotkeyRuntime -TargetRoot $AutoHotkeyRuntimeRoot
  if (-not $runner -or -not (Test-Path -LiteralPath $runner -PathType Leaf)) {
    throw 'AutoHotkey v2 konnte nicht automatisch eingerichtet werden.'
  }
  return $runner
}

function Start-AutoHotkeyV2Bootstrap {
  if (Find-AutoHotkeyV2) { return }
  $installer = Join-Path $GameAutomationRoot 'install-autohotkey-runtime.ps1'
  if (-not (Test-Path -LiteralPath $installer -PathType Leaf)) { return }
  try {
    $arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $installer + '" -RuntimeRoot "' + $AutoHotkeyRuntimeRoot + '" -Quiet'
    Start-Process -FilePath 'powershell.exe' -ArgumentList $arguments -WorkingDirectory $GameAutomationRoot -WindowStyle Hidden | Out-Null
  } catch {}
}

function Invoke-GameControl {
  param([object]$Incoming)
  $id = if ($null -ne $Incoming -and $null -ne $Incoming.id) { (([string]$Incoming.id).Trim() -replace '[^A-Za-z0-9._-]', '') } else { '' }
  if (-not $id) { throw 'Game-Steuerung ohne ID.' }
  $force = ($null -ne $Incoming -and $Incoming.force -eq $true)
  $config = (Read-GameControlsJson) | ConvertFrom-Json -ErrorAction Stop
  $item = $null
  foreach ($candidate in @($config.items)) { if ([string]$candidate.id -eq $id) { $item = $candidate; break } }
  if ($null -eq $item) { throw 'Game-Steuerung nicht gefunden.' }
  if ($item.enabled -eq $false) { throw 'Game-Steuerung ist ausgeschaltet.' }
  if (-not $force -and $item.triggerOn -ne $true) { throw 'Streamer.bot-Trigger ist ausgeschaltet.' }

  if (([string]$item.actionType).Trim().ToLowerInvariant() -eq 'kill') {
    return (Invoke-GameKillControl -Item $item -Id $id)
  }

  $allowedKeys = @(ConvertTo-GameControlKeyArray $item.keys)
  $keys = @($allowedKeys)
  $keyOverride = if ($null -ne $Incoming -and $null -ne $Incoming.keyOverride) { Normalize-GameControlKey $Incoming.keyOverride } else { '' }
  if ($keyOverride) {
    if ($item.dynamicInput -ne $true) { throw 'Dynamische Tasteneingabe ist ausgeschaltet.' }
    if ($allowedKeys -notcontains $keyOverride) { throw 'Diese Taste ist für die Kanalpunkt-Eingabe nicht freigegeben.' }
    # Beim Richtungswechsel muss die bisher gehaltene Taste zuerst sofort frei
    # werden. Das AHK-Skript reagiert innerhalb seines kurzen Cancel-Polls.
    Stop-GameControlById -Id $id | Out-Null
    $keys = @($keyOverride)
  }
  if ($keys.Count -eq 0) { throw 'Keine Taste oder Tastenkombination ausgewählt.' }
  $holdMs = Clamp-Int -Value $item.holdMs -Fallback 5000 -Min 50 -Max 600000
  $requestedMode = ([string]$item.actionMode).Trim().ToLowerInvariant()
  $actionMode = if ($requestedMode -eq 'repeat') { 'repeat' } elseif ($requestedMode -eq 'tap') { 'tap' } elseif ($requestedMode -eq 'block') { 'block' } else { 'hold' }
  $repeatIntervalMs = Clamp-Int -Value $item.repeatIntervalMs -Fallback 100 -Min 25 -Max 2000
  $tapAfter = if ($actionMode -ne 'block' -and $item.tapAfter -eq $true) { 'true' } else { 'false' }
  $blockPhysical = if ($actionMode -eq 'block' -or $item.blockPhysical -ne $false) { 'true' } else { 'false' }

  $runner = Find-AutoHotkeyV2
  if (-not $runner) { $runner = Install-AutoHotkeyV2 }
  $scriptPath = Join-Path $GameAutomationRoot 'game-control.ahk'
  if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) { throw 'automation\game-control.ahk fehlt.' }
  Remove-FinishedGameControlRuns
  if (-not (Test-Path -LiteralPath $GameControlRuntimeRoot)) { New-Item -ItemType Directory -Path $GameControlRuntimeRoot -Force | Out-Null }
  $cancelPath = Join-Path $GameControlRuntimeRoot ($id + '-' + [guid]::NewGuid().ToString('N') + '.run')
  Set-Content -LiteralPath $cancelPath -Value 'run' -Encoding UTF8 -NoNewline
  $argumentLine = '"' + $scriptPath + '" "' + ($keys -join '/') + '" "' + $holdMs + '" "' + $tapAfter + '" "' + $blockPhysical + '" "' + $actionMode + '" "' + $repeatIntervalMs + '" "' + $cancelPath + '"'
  try {
    $process = Start-Process -FilePath $runner -ArgumentList $argumentLine -WorkingDirectory $GameAutomationRoot -WindowStyle Hidden -PassThru
    $script:GameControlRuns += [pscustomobject]@{ Id = $id; Process = $process; CancelPath = $cancelPath }
  } catch {
    try { Remove-Item -LiteralPath $cancelPath -Force -ErrorAction SilentlyContinue } catch {}
    throw
  }
  return ('{"ok":true,"id":"' + (Escape-JsonString $id) + '","processId":' + $process.Id + ',"keys":"' + (Escape-JsonString ($keys -join '/')) + '","holdMs":' + $holdMs + ',"actionMode":"' + $actionMode + '","repeatIntervalMs":' + $repeatIntervalMs + '}')
}

function Resolve-GameControlStatusImage {
  param([object]$Item)
  if ($null -eq $Item -or $Item.statusImageOn -ne $true) { return $null }

  $linkId = ([string]$Item.statusImageId).Trim() -replace '[^A-Za-z0-9._-]', ''
  $legacyPath = ([string]$Item.statusImagePath).Trim().Replace('\', '/').TrimStart('/')
  if ($legacyPath.Length -gt 500 -or $legacyPath -match '(^|/)\.\.(/|$)' -or $legacyPath -match '[\x00-\x1F:*?"<>|]') { $legacyPath = '' }
  $source = $null

  try {
    if (Test-Path -LiteralPath $ImageOverlaysPath) {
      $stored = (Get-Content -LiteralPath $ImageOverlaysPath -Raw -ErrorAction Stop) | ConvertFrom-Json -ErrorAction Stop
      $images = @()
      if ($null -ne $stored) {
        if ($null -ne $stored.images) { $images = @($stored.images) }
        elseif ($stored -is [array]) { $images = @($stored) }
      }
      if ($linkId) {
        foreach ($candidate in $images) {
          if (([string]$candidate.id).Trim() -eq $linkId) { $source = $candidate; break }
        }
      }
      if ($null -eq $source -and $legacyPath) {
        foreach ($candidate in $images) {
          $candidatePath = ([string]$candidate.path).Trim().Replace('\', '/').TrimStart('/')
          if ($candidatePath -eq $legacyPath) { $source = $candidate; break }
        }
      }
    }
  } catch {}

  # Falls eine alte Konfiguration noch nicht migriert wurde, bleiben deren
  # gespeicherte Werte nutzbar. Neue Verknuepfungen lesen immer live aus Bilder.
  if ($null -eq $source) { $source = $Item }
  $path = ([string]$source.path).Trim().Replace('\', '/').TrimStart('/')
  if (-not $path) { $path = $legacyPath }
  if (-not $path -or $path.Length -gt 500 -or $path -match '(^|/)\.\.(/|$)' -or $path -match '[\x00-\x1F:*?"<>|]') { return $null }

  $name = ([string]$source.name).Trim()
  if (-not $name) { $name = ([string]$Item.statusImageName).Trim() }
  $resolvedId = ([string]$source.id).Trim()
  if (-not $resolvedId) { $resolvedId = $linkId }
  return [ordered]@{
    enabled = $true
    imageId = $resolvedId
    path = $path
    name = $name
    x = [math]::Round((ConvertTo-SafeDouble -Value $(if ($null -ne $source.x) { $source.x } else { $Item.statusImageX }) -Fallback 35 -Min 0 -Max 100), 2)
    y = [math]::Round((ConvertTo-SafeDouble -Value $(if ($null -ne $source.y) { $source.y } else { $Item.statusImageY }) -Fallback 35 -Min 0 -Max 100), 2)
    width = [math]::Round((ConvertTo-SafeDouble -Value $(if ($null -ne $source.width) { $source.width } else { $Item.statusImageWidth }) -Fallback 30 -Min 1 -Max 100), 2)
    height = [math]::Round((ConvertTo-SafeDouble -Value $(if ($null -ne $source.height) { $source.height } else { $Item.statusImageHeight }) -Fallback 30 -Min 1 -Max 100), 2)
    opacity = [math]::Round((ConvertTo-SafeDouble -Value $(if ($null -ne $source.opacity) { $source.opacity } else { $Item.statusImageOpacity }) -Fallback 100 -Min 0 -Max 100), 0)
  }
}

function New-GameControlOutput {
  param([object]$Item, [string]$State, [bool]$Active, [string]$Trigger)
  $id = ([string]$Item.id).Trim()
  $name = ([string]$Item.name).Trim()
  if (-not $name) { $name = 'Game-Steuerung' }
  $durationMs = 0
  if ($Active) {
    if (([string]$Item.actionType).Trim().ToLowerInvariant() -eq 'kill') {
      if (([string]$Item.killMode).Trim().ToLowerInvariant() -eq 'graceful-force') {
        $durationMs = Clamp-Int -Value $Item.killTimeoutMs -Fallback 3000 -Min 500 -Max 30000
      }
    } else {
      $durationMs = Clamp-Int -Value $Item.holdMs -Fallback 5000 -Min 50 -Max 600000
    }
  }
  $output = [ordered]@{
    module = 'gameControl'
    state = $State
    name = $name
    id = $id
    trigger = ([string]$Trigger).Trim()
    active = $Active
    durationMs = [long]$durationMs
  }
  if ($Active) {
    $resolvedStatusImage = Resolve-GameControlStatusImage -Item $Item
    if ($null -ne $resolvedStatusImage) { $output.statusImage = $resolvedStatusImage }
  }
  return $output
}

function Invoke-GameControlsByTrigger {
  param([object]$Incoming)
  $triggers = @()
  if ($null -ne $Incoming -and $null -ne $Incoming.triggers) {
    foreach ($raw in @($Incoming.triggers)) {
      $trigger = ([string]$raw).Trim()
      if ($trigger.Length -gt 120) { $trigger = $trigger.Substring(0, 120) }
      if ($trigger -and $triggers -notcontains $trigger) { $triggers += $trigger }
      if ($triggers.Count -ge 32) { break }
    }
  }

  $dynamic = @()
  if ($null -ne $Incoming -and $null -ne $Incoming.dynamic) {
    foreach ($raw in @($Incoming.dynamic)) {
      if ($null -eq $raw) { continue }
      $trigger = ([string]$raw.trigger).Trim()
      $input = ([string]$raw.input).Trim()
      if ($trigger.Length -gt 120) { $trigger = $trigger.Substring(0, 120) }
      if ($input.Length -gt 40) { $input = $input.Substring(0, 40) }
      if ($trigger -and $input) { $dynamic += [pscustomobject]@{ trigger = $trigger; input = $input } }
      if ($dynamic.Count -ge 32) { break }
    }
  }
  if ($triggers.Count -eq 0 -and $dynamic.Count -eq 0) { return '{"ok":true,"count":0,"ids":[],"outputs":[]}' }

  $config = (Read-GameControlsJson) | ConvertFrom-Json -ErrorAction Stop
  $started = @()
  $outputs = @()
  $handledGroupTriggers = @()
  if ($null -ne $config.groupTriggers) {
    foreach ($property in $config.groupTriggers.PSObject.Properties) {
      $groupName = ([string]$property.Name).Trim()
      $groupTrigger = ([string]$property.Value).Trim()
      if (-not $groupName -or -not $groupTrigger -or $triggers -notcontains $groupTrigger) { continue }
      if ($handledGroupTriggers -notcontains $groupTrigger) { $handledGroupTriggers += $groupTrigger }
      $candidates = @()
      foreach ($candidate in @($config.items)) {
        if ($null -eq $candidate -or $candidate.enabled -eq $false -or $candidate.dynamicInput -eq $true) { continue }
        if (([string]$candidate.group).Trim() -ne $groupName) { continue }
        if (([string]$candidate.actionType).Trim().ToLowerInvariant() -eq 'kill') {
          $candidateProcess = Normalize-GameProcessName $candidate.processName
          if ($candidateProcess -and @(Get-ExactGameProcesses $candidateProcess).Count -gt 0) { $candidates += $candidate }
        } else {
          $candidateKeys = @(ConvertTo-GameControlKeyArray $candidate.keys)
          if ($candidateKeys.Count -gt 0) { $candidates += $candidate }
        }
      }
      if ($candidates.Count -eq 0) { continue }
      $picked = Get-Random -InputObject $candidates
      $pickedId = ([string]$picked.id).Trim()
      if (-not $pickedId) { continue }
      # Der Gruppen-Trigger ist bewusst getrennt vom Einzel-Trigger. Darum darf
      # das zufällig gewählte Element auch bei ausgeschaltetem Einzel-Trigger laufen.
      Invoke-GameControl ([pscustomobject]@{ id = $pickedId; force = $true }) | Out-Null
      $started += $pickedId
      $outputs += (New-GameControlOutput -Item $picked -State 'started' -Active $true -Trigger $groupTrigger)
    }
  }
  foreach ($item in @($config.items)) {
    if ($null -eq $item -or $item.enabled -eq $false -or $item.triggerOn -ne $true -or $item.dynamicInput -eq $true) { continue }
    $itemTrigger = ([string]$item.trigger).Trim()
    if (-not $itemTrigger -or $triggers -notcontains $itemTrigger -or $handledGroupTriggers -contains $itemTrigger) { continue }
    $id = ([string]$item.id).Trim()
    if (-not $id) { continue }
    Invoke-GameControl ([pscustomobject]@{ id = $id }) | Out-Null
    $started += $id
    $outputs += (New-GameControlOutput -Item $item -State 'started' -Active $true -Trigger $itemTrigger)
  }

  $stopped = 0
  foreach ($signal in @($dynamic)) {
    foreach ($item in @($config.items)) {
      if ($null -eq $item -or $item.enabled -eq $false -or $item.triggerOn -ne $true -or $item.dynamicInput -ne $true) { continue }
      if (([string]$item.trigger).Trim() -ne [string]$signal.trigger) { continue }
      $id = ([string]$item.id).Trim()
      if (-not $id) { continue }
      $input = ([string]$signal.input).Trim().ToUpperInvariant()
      if ($input -eq 'STOP') {
        $stoppedNow = Stop-GameControlById -Id $id
        $stopped += $stoppedNow
        if ($stoppedNow -gt 0) { $outputs += (New-GameControlOutput -Item $item -State 'stopped' -Active $false -Trigger ([string]$signal.trigger)) }
        continue
      }
      $key = Normalize-GameControlKey $input
      $allowed = @(ConvertTo-GameControlKeyArray $item.keys)
      # Die auf der Bildschirmtastatur markierten Tasten sind die komplette
      # Erlaubt-Liste. Nicht markierte/ungueltige Eingaben werden ignoriert.
      if (-not $key -or $allowed -notcontains $key) { continue }
      Invoke-GameControl ([pscustomobject]@{ id = $id; keyOverride = $key }) | Out-Null
      $started += $id
      $outputs += (New-GameControlOutput -Item $item -State 'started' -Active $true -Trigger ([string]$signal.trigger))
    }
  }

  return ([ordered]@{
    ok = $true
    count = $started.Count
    stopped = $stopped
    ids = @($started)
    outputs = @($outputs)
  } | ConvertTo-Json -Compress -Depth 5)
}

function Build-ExcludedAppsJson {
  $apps = Read-ExcludedApps
  $fg = Get-ForegroundProcessName
  $suspend = $false
  foreach ($a in $apps) { if ($a -eq $fg) { $suspend = $true; break } }
  if (-not (Read-OverlayOutputEnabled)) { $suspend = $true }  # Overlay-Ausgabe aus -> Overlay ausblenden
  $parts = @(); foreach ($a in $apps) { $parts += ('"' + (Escape-JsonString $a) + '"') }
  return ('{"ok":true,"apps":[' + ($parts -join ',') + '],"foreground":"' + (Escape-JsonString $fg) + '","suspend":' + $(if ($suspend) { 'true' } else { 'false' }) + '}')
}

function Write-ExcludedApps {
  param([object]$Incoming)
  $clean = @()
  if ($null -ne $Incoming -and $null -ne $Incoming.apps) {
    foreach ($a in @($Incoming.apps)) {
      $n = ([string]$a).Trim().ToLowerInvariant()
      $n = ($n -replace '[^a-z0-9_.\- ]', '')
      if ($n -and ($n -notmatch '\.exe$')) { $n = $n + '.exe' }
      if ($n -and ($clean -notcontains $n)) { $clean += $n }
    }
  }
  $partsFile = @(); foreach ($a in $clean) { $partsFile += ('"' + (Escape-JsonString $a) + '"') }
  $json = '{"apps":[' + ($partsFile -join ',') + ']}'
  try { Set-Content -LiteralPath $ExcludedAppsPath -Value $json -Encoding UTF8 } catch {}
  return (Build-ExcludedAppsJson)
}

# ---- Endgame-Speckzettel (Cheat-Sheet): Text-Overlay auf dem Monitor ----
function Build-CheatItemJson {
  param([object]$o)
  # Baut EINEN Text als sicheres JSON-Objekt (fuer die Liste). Fehlende Felder -> Standard.
  $id        = ''
  $name      = 'Text 1'
  $group     = ''
  $enabled   = $false
  $text      = ''
  $mode      = 'color'
  $frameEnabled = $true
  $backgroundEnabled = $false
  $frameColor= '#101826'
  $bgImage   = ''
  $bgImageName = ''
  $bgOpacity = 85
  $imagePositionX = 0
  $imagePositionY = 0
  $imagePositionWidth = 100
  $imagePositionHeight = 100
  $imageFit = 'cover'
  $textColor = '#e8f0ff'
  $textOpacity = 100
  $font      = 'Segoe UI, sans-serif'
  $fontSize  = 20
  $contentScale = 100
  $textAlignX = 'start'
  $textAlignY = 'start'
  $fitText = $false
  $textFreePosition = $false
  $textPositionX = 0
  $textPositionY = 0
  $textPositionWidth = 100
  $textPositionHeight = 100
  $textStyle = 'normal'
  $textTransform = 'none'
  $antialias = $true
  $verticalText = $false
  $animation = 'none'
  $textEnterAnimation = 'none'
  $textExitAnimation = 'none'
  $imageEnterAnimation = 'none'
  $imageExitAnimation = 'none'
  $animationUnit = 'ms'
  $animationDuration = 400
  $outlineEnabled = $false
  $outlineColor = '#000000'
  $outlineSize = 2
  $gradientEnabled = $false
  $gradientColor = '#8ab4f8'
  $gradientOpacity = 100
  $gradientAngle = 90
  # Position/Breite/Hoehe in PROZENT des Monitors (frei positionierbar per Ziehen).
  $x         = 66
  $y         = 6
  $width     = 24
  # 0 = automatische Inhaltshoehe fuer vorhandene, noch nicht skalierte Notizen.
  $height    = 0
  $updatedAt = (Get-NowMilliseconds)
  $trigger   = ''
  $triggerOn = $false
  $targetMonitor = -1
  if ($null -ne $o) {
    if ($null -ne $o.id)          { $id = [string]$o.id }
    if ($null -ne $o.name)        { $name = [string]$o.name }
    if ($null -ne $o.group)       { $group = [string]$o.group }
    if ($null -ne $o.enabled)     { $enabled = [bool]$o.enabled }
    if ($null -ne $o.text)        { $text = [string]$o.text }
    if ($null -ne $o.mode)        { $m = ([string]$o.mode).ToLowerInvariant(); if ($m -eq 'image') { $mode = 'image' } else { $mode = 'color' } }
    if ($null -ne $o.frameEnabled) { $frameEnabled = [bool]$o.frameEnabled }
    if ($null -ne $o.backgroundEnabled) { $backgroundEnabled = [bool]$o.backgroundEnabled }
    if ($null -ne $o.frameColor)  { $frameColor = [string]$o.frameColor }
    if ($null -ne $o.bgImage)     { $bgImage = [string]$o.bgImage }
    if ($null -ne $o.bgImageName) { $bgImageName = [string]$o.bgImageName }
    if ($null -ne $o.bgOpacity)   { try { $bgOpacity = [int][double]$o.bgOpacity } catch {} }
    if ($null -ne $o.imagePositionX) { try { $imagePositionX = [double]$o.imagePositionX } catch {} }
    if ($null -ne $o.imagePositionY) { try { $imagePositionY = [double]$o.imagePositionY } catch {} }
    if ($null -ne $o.imagePositionWidth) { try { $imagePositionWidth = [double]$o.imagePositionWidth } catch {} }
    if ($null -ne $o.imagePositionHeight) { try { $imagePositionHeight = [double]$o.imagePositionHeight } catch {} }
    if ($null -ne $o.imageFit) { $imageFit = [string]$o.imageFit }
    if ($null -ne $o.textColor)   { $textColor = [string]$o.textColor }
    if ($null -ne $o.textOpacity) { try { $textOpacity = [int][double]$o.textOpacity } catch {} }
    if ($null -ne $o.font)        { $font = [string]$o.font }
    if ($null -ne $o.fontSize)    { try { $fontSize = [int][double]$o.fontSize } catch {} }
    if ($null -ne $o.contentScale) { try { $contentScale = [int][double]$o.contentScale } catch {} }
    if ($null -ne $o.textAlignX) { $textAlignX = [string]$o.textAlignX }
    if ($null -ne $o.textAlignY) { $textAlignY = [string]$o.textAlignY }
    if ($null -ne $o.fitText) { $fitText = [bool]$o.fitText }
    if ($null -ne $o.textFreePosition) { $textFreePosition = [bool]$o.textFreePosition }
    if ($null -ne $o.textPositionX) { try { $textPositionX = [double]$o.textPositionX } catch {} }
    if ($null -ne $o.textPositionY) { try { $textPositionY = [double]$o.textPositionY } catch {} }
    if ($null -ne $o.textPositionWidth) { try { $textPositionWidth = [double]$o.textPositionWidth } catch {} }
    if ($null -ne $o.textPositionHeight) { try { $textPositionHeight = [double]$o.textPositionHeight } catch {} }
    if ($null -ne $o.textStyle) { $textStyle = [string]$o.textStyle }
    if ($null -ne $o.textTransform) { $textTransform = [string]$o.textTransform }
    if ($null -ne $o.antialias) { $antialias = [bool]$o.antialias }
    if ($null -ne $o.verticalText) { $verticalText = [bool]$o.verticalText }
    if ($null -ne $o.animation) { $animation = [string]$o.animation }
    if ($null -ne $o.textEnterAnimation) { $textEnterAnimation = [string]$o.textEnterAnimation } else { $textEnterAnimation = $animation }
    if ($null -ne $o.textExitAnimation) { $textExitAnimation = [string]$o.textExitAnimation }
    if ($null -ne $o.imageEnterAnimation) { $imageEnterAnimation = [string]$o.imageEnterAnimation } else { $imageEnterAnimation = $animation }
    if ($null -ne $o.imageExitAnimation) { $imageExitAnimation = [string]$o.imageExitAnimation }
    if ($null -ne $o.animationUnit) { $animationUnit = [string]$o.animationUnit }
    if ($null -ne $o.animationDuration) { try { $animationDuration = [int][double]$o.animationDuration } catch {} }
    if ($null -ne $o.outlineEnabled) { $outlineEnabled = [bool]$o.outlineEnabled }
    if ($null -ne $o.outlineColor) { $outlineColor = [string]$o.outlineColor }
    if ($null -ne $o.outlineSize) { try { $outlineSize = [int][double]$o.outlineSize } catch {} }
    if ($null -ne $o.gradientEnabled) { $gradientEnabled = [bool]$o.gradientEnabled }
    if ($null -ne $o.gradientColor) { $gradientColor = [string]$o.gradientColor }
    if ($null -ne $o.gradientOpacity) { try { $gradientOpacity = [int][double]$o.gradientOpacity } catch {} }
    if ($null -ne $o.gradientAngle) { try { $gradientAngle = [int][double]$o.gradientAngle } catch {} }
    if ($null -ne $o.x)           { try { $x = [double]$o.x } catch {} }
    if ($null -ne $o.y)           { try { $y = [double]$o.y } catch {} }
    if ($null -ne $o.width)       { try { $width = [double]$o.width } catch {} }
    if ($null -ne $o.height)      { try { $height = [double]$o.height } catch {} }
    if ($null -ne $o.updatedAt)   { try { $updatedAt = [long][double]$o.updatedAt } catch {} }
    if ($null -ne $o.trigger)     { $trigger = [string]$o.trigger }
    if ($null -ne $o.triggerOn)   { $triggerOn = [bool]$o.triggerOn }
    if ($null -ne $o.targetMonitor) { try { $targetMonitor = [int][double]$o.targetMonitor } catch {} }
  }
  if ($bgOpacity -lt 0) { $bgOpacity = 0 }; if ($bgOpacity -gt 100) { $bgOpacity = 100 }
  if ($textOpacity -lt 0) { $textOpacity = 0 }; if ($textOpacity -gt 100) { $textOpacity = 100 }
  if ($fontSize -lt 10) { $fontSize = 10 }; if ($fontSize -gt 160) { $fontSize = 160 }
  $contentScale = Clamp-Int -Value $contentScale -Fallback 100 -Min 25 -Max 200
  if ($x -lt 0) { $x = 0 }; if ($x -gt 100) { $x = 100 }
  if ($y -lt 0) { $y = 0 }; if ($y -gt 100) { $y = 100 }
  if ($width -lt 5) { $width = 5 }; if ($width -gt 90) { $width = 90 }
  if ($height -lt 0) { $height = 0 }; if ($height -gt 0 -and $height -lt 4) { $height = 4 }; if ($height -gt 95) { $height = 95 }
  if ($height -gt 0 -and ($y + $height) -gt 100) { $y = 100 - $height }
  if ($imagePositionX -lt 0) { $imagePositionX = 0 }; if ($imagePositionX -gt 95) { $imagePositionX = 95 }
  if ($imagePositionY -lt 0) { $imagePositionY = 0 }; if ($imagePositionY -gt 95) { $imagePositionY = 95 }
  if ($imagePositionWidth -lt 5) { $imagePositionWidth = 5 }; if (($imagePositionX + $imagePositionWidth) -gt 100) { $imagePositionWidth = 100 - $imagePositionX }
  if ($imagePositionHeight -lt 5) { $imagePositionHeight = 5 }; if (($imagePositionY + $imagePositionHeight) -gt 100) { $imagePositionHeight = 100 - $imagePositionY }
  if ($textPositionX -lt 0) { $textPositionX = 0 }; if ($textPositionX -gt 95) { $textPositionX = 95 }
  if ($textPositionY -lt 0) { $textPositionY = 0 }; if ($textPositionY -gt 95) { $textPositionY = 95 }
  if ($textPositionWidth -lt 5) { $textPositionWidth = 5 }; if (($textPositionX + $textPositionWidth) -gt 100) { $textPositionWidth = 100 - $textPositionX }
  if ($textPositionHeight -lt 5) { $textPositionHeight = 5 }; if (($textPositionY + $textPositionHeight) -gt 100) { $textPositionHeight = 100 - $textPositionY }
  if ($animationDuration -lt 0) { $animationDuration = 0 }; if ($animationDuration -gt 60000) { $animationDuration = 60000 }
  if ($outlineSize -lt 0) { $outlineSize = 0 }; if ($outlineSize -gt 20) { $outlineSize = 20 }
  if ($gradientOpacity -lt 0) { $gradientOpacity = 0 }; if ($gradientOpacity -gt 100) { $gradientOpacity = 100 }
  if ($gradientAngle -lt 0) { $gradientAngle = 0 }; if ($gradientAngle -gt 360) { $gradientAngle = 360 }
  if ($targetMonitor -lt -1) { $targetMonitor = -1 }; if ($targetMonitor -gt 63) { $targetMonitor = 63 }
  $x = [math]::Round($x, 2); $y = [math]::Round($y, 2); $width = [math]::Round($width, 2); $height = [math]::Round($height, 2)
  $imagePositionX = [math]::Round($imagePositionX, 2); $imagePositionY = [math]::Round($imagePositionY, 2); $imagePositionWidth = [math]::Round($imagePositionWidth, 2); $imagePositionHeight = [math]::Round($imagePositionHeight, 2)
  $textPositionX = [math]::Round($textPositionX, 2); $textPositionY = [math]::Round($textPositionY, 2); $textPositionWidth = [math]::Round($textPositionWidth, 2); $textPositionHeight = [math]::Round($textPositionHeight, 2)
  if ([string]::IsNullOrWhiteSpace($id)) { $id = 'legacy' }
  if ([string]::IsNullOrWhiteSpace($name)) { $name = $id }
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append('{"id":"' + (Escape-JsonString $id) + '"')
  [void]$sb.Append(',"name":"' + (Escape-JsonString $name) + '"')
  [void]$sb.Append(',"group":"' + (Escape-JsonString $group) + '"')
  [void]$sb.Append(',"enabled":' + $(if ($enabled) { 'true' } else { 'false' }))
  [void]$sb.Append(',"text":"' + (Escape-JsonMultiline $text) + '"')
  [void]$sb.Append(',"mode":"' + (Escape-JsonString $mode) + '"')
  [void]$sb.Append(',"frameEnabled":' + $(if ($frameEnabled) { 'true' } else { 'false' }))
  [void]$sb.Append(',"backgroundEnabled":' + $(if ($backgroundEnabled) { 'true' } else { 'false' }))
  [void]$sb.Append(',"frameColor":"' + (Escape-JsonString $frameColor) + '"')
  [void]$sb.Append(',"bgImage":"' + (Escape-JsonString $bgImage) + '"')
  [void]$sb.Append(',"bgImageName":"' + (Escape-JsonString $bgImageName) + '"')
  [void]$sb.Append(',"bgOpacity":' + $bgOpacity)
  [void]$sb.Append(',"imagePositionX":' + $imagePositionX)
  [void]$sb.Append(',"imagePositionY":' + $imagePositionY)
  [void]$sb.Append(',"imagePositionWidth":' + $imagePositionWidth)
  [void]$sb.Append(',"imagePositionHeight":' + $imagePositionHeight)
  [void]$sb.Append(',"imageFit":"' + (Escape-JsonString $imageFit) + '"')
  [void]$sb.Append(',"textColor":"' + (Escape-JsonString $textColor) + '"')
  [void]$sb.Append(',"textOpacity":' + $textOpacity)
  [void]$sb.Append(',"font":"' + (Escape-JsonString $font) + '"')
  [void]$sb.Append(',"fontSize":' + $fontSize)
  [void]$sb.Append(',"contentScale":' + $contentScale)
  [void]$sb.Append(',"textAlignX":"' + (Escape-JsonString $textAlignX) + '"')
  [void]$sb.Append(',"textAlignY":"' + (Escape-JsonString $textAlignY) + '"')
  [void]$sb.Append(',"fitText":' + $(if ($fitText) { 'true' } else { 'false' }))
  [void]$sb.Append(',"textFreePosition":' + $(if ($textFreePosition) { 'true' } else { 'false' }))
  [void]$sb.Append(',"textPositionX":' + $textPositionX)
  [void]$sb.Append(',"textPositionY":' + $textPositionY)
  [void]$sb.Append(',"textPositionWidth":' + $textPositionWidth)
  [void]$sb.Append(',"textPositionHeight":' + $textPositionHeight)
  [void]$sb.Append(',"textStyle":"' + (Escape-JsonString $textStyle) + '"')
  [void]$sb.Append(',"textTransform":"' + (Escape-JsonString $textTransform) + '"')
  [void]$sb.Append(',"antialias":' + $(if ($antialias) { 'true' } else { 'false' }))
  [void]$sb.Append(',"verticalText":' + $(if ($verticalText) { 'true' } else { 'false' }))
  [void]$sb.Append(',"animation":"' + (Escape-JsonString $animation) + '"')
  [void]$sb.Append(',"textEnterAnimation":"' + (Escape-JsonString $textEnterAnimation) + '"')
  [void]$sb.Append(',"textExitAnimation":"' + (Escape-JsonString $textExitAnimation) + '"')
  [void]$sb.Append(',"imageEnterAnimation":"' + (Escape-JsonString $imageEnterAnimation) + '"')
  [void]$sb.Append(',"imageExitAnimation":"' + (Escape-JsonString $imageExitAnimation) + '"')
  [void]$sb.Append(',"animationUnit":"' + (Escape-JsonString $animationUnit) + '"')
  [void]$sb.Append(',"animationDuration":' + $animationDuration)
  [void]$sb.Append(',"outlineEnabled":' + $(if ($outlineEnabled) { 'true' } else { 'false' }))
  [void]$sb.Append(',"outlineColor":"' + (Escape-JsonString $outlineColor) + '"')
  [void]$sb.Append(',"outlineSize":' + $outlineSize)
  [void]$sb.Append(',"gradientEnabled":' + $(if ($gradientEnabled) { 'true' } else { 'false' }))
  [void]$sb.Append(',"gradientColor":"' + (Escape-JsonString $gradientColor) + '"')
  [void]$sb.Append(',"gradientOpacity":' + $gradientOpacity)
  [void]$sb.Append(',"gradientAngle":' + $gradientAngle)
  [void]$sb.Append(',"x":' + $x)
  [void]$sb.Append(',"y":' + $y)
  [void]$sb.Append(',"width":' + $width)
  [void]$sb.Append(',"height":' + $height)
  [void]$sb.Append(',"trigger":"' + (Escape-JsonString $trigger) + '"')
  [void]$sb.Append(',"triggerOn":' + $(if ($triggerOn) { 'true' } else { 'false' }))
  [void]$sb.Append(',"targetMonitor":' + $targetMonitor)
  [void]$sb.Append(',"updatedAt":' + $updatedAt)
  [void]$sb.Append('}')
  return $sb.ToString()
}

# Baut die LISTE aller Texte: { ok, items:[...] }. Nimmt { items:[...] } (neu) ODER ein
# Einzelobjekt (alte Form) -> dann 1-Element-Liste (Abwaertskompatibilitaet).
function Build-CheatsheetJson {
  param([object]$Incoming)
  $parts = @()
  if ($null -ne $Incoming -and $null -ne $Incoming.items) {
    $itemIndex = 0
    foreach ($it in @($Incoming.items)) {
      if ($null -eq $it) { continue }
      $itemIndex++
      if ([string]::IsNullOrWhiteSpace([string]$it.id)) { $it | Add-Member -NotePropertyName id -NotePropertyValue ('legacy-' + $itemIndex) -Force }
      $parts += (Build-CheatItemJson $it)
    }
  } elseif ($null -ne $Incoming -and ($null -ne $Incoming.text -or $null -ne $Incoming.enabled -or $null -ne $Incoming.trigger)) {
    if ([string]::IsNullOrWhiteSpace([string]$Incoming.id)) { $Incoming | Add-Member -NotePropertyName id -NotePropertyValue 'legacy' -Force }
    $parts += (Build-CheatItemJson $Incoming)
  }
  return ('{"ok":true,"items":[' + ($parts -join ',') + ']}')
}

function Read-CheatsheetJson {
  try {
    if (Test-Path -LiteralPath $CheatsheetPath) {
      $o = (Get-Content -LiteralPath $CheatsheetPath -Raw -ErrorAction Stop) | ConvertFrom-Json -ErrorAction Stop
      return (Build-CheatsheetJson $o)
    }
  } catch {}
  return (Build-CheatsheetJson $null)
}

function Write-CheatsheetJson {
  param([object]$Incoming)
  $json = Build-CheatsheetJson $Incoming
  try { Set-Content -LiteralPath $CheatsheetPath -Value $json -Encoding UTF8 } catch {}
  return $json
}

function Get-RunningProcessesJson {
  $parts = @()
  try {
    $procs = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -and $_.ProcessName } |
      Select-Object -ExpandProperty ProcessName -Unique | Sort-Object
    foreach ($p in $procs) { $parts += ('"' + (Escape-JsonString (([string]$p).ToLowerInvariant())) + '.exe"') }
  } catch {}
  return ('{"ok":true,"processes":[' + ($parts -join ',') + ']}')
}

# ---- Autostart mit Windows -------------------------------------------------
$AutostartRunKey    = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$AutostartValueName = 'FreakShowOverlay'
$AutostartTaskName = 'FreakShowOverlay'
if ($EmbeddedHost) {
  $hash = [System.Security.Cryptography.SHA256]::Create()
  try {
    $install = $OverlayExePath.ToUpperInvariant()
    $bytes = $hash.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($install))
    $AutostartTaskName += '-' + ([BitConverter]::ToString($bytes, 0, 8) -replace '-', '')
  } finally { $hash.Dispose() }
}
function Test-FreakShowAutostartOwner {
  param($Task)
  try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $owner = [string]$Task.Principal.UserId
    if ($owner -eq $identity.Name -or $owner -eq $identity.User.Value) { return $true }
    $account = New-Object Security.Principal.NTAccount($owner)
    return ($account.Translate([Security.Principal.SecurityIdentifier]).Value -eq $identity.User.Value)
  } catch { return $false }
}
function Get-FreakShowAutostartTasks {
  param([switch]$IncludeStale)
  foreach ($task in @(Get-ScheduledTask -TaskName 'FreakShowOverlay*' -TaskPath '\' -ErrorAction SilentlyContinue)) {
    if ($task.TaskName -notmatch '^FreakShowOverlay(?:-[A-Fa-f0-9]{16})?$') { continue }
    if (-not (Test-FreakShowAutostartOwner $task)) { continue }
    $actions = @($task.Actions)
    if ($actions.Count -ne 1) { continue }
    $exe = [string]$actions[0].Execute
    if ($exe -eq $OverlayExePath) { $task; continue }
    # Recover only abandoned FreakShow installations of this Windows user.
    if ($IncludeStale -and [IO.Path]::GetFileName($exe) -eq 'FreakShow.exe' -and
        (Test-FreakShowAutostartPathMissing $exe)) { $task }
  }
}
function Test-FreakShowAutostartPathMissing {
  param([string]$Path)
  # An offline share, removable disk or inaccessible file is not an abandoned install.
  if ($Path -notmatch '^[A-Za-z]:[\\/]') { return $false }
  try {
    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($Path))
    if (-not $drive.IsReady -or $drive.DriveType -ne [IO.DriveType]::Fixed) { return $false }
    [void][IO.File]::GetAttributes($Path)
    return $false
  } catch [IO.FileNotFoundException] { return $true }
    catch [IO.DirectoryNotFoundException] { return $true }
    catch { return $false }
}
function Get-FreakShowAutostartTask {
  return (Get-FreakShowAutostartTasks | Select-Object -First 1)
}
function ConvertTo-FreakShowCommandLineArgument {
  param([string]$Value)
  # Windows CommandLineToArgvW doubles backslashes before quotes and the closing quote.
  $escaped = [regex]::Replace($Value, '(\\*)"', { param($m) $m.Groups[1].Value + $m.Groups[1].Value + '\"' })
  $escaped = [regex]::Replace($escaped, '(\\+)$', { param($m) $m.Value + $m.Value })
  return '"' + $escaped + '"'
}
function Test-LegacyAutostartForThisInstall {
  try {
    $item = Get-ItemProperty -LiteralPath $AutostartRunKey -Name $AutostartValueName -ErrorAction Stop
    $command = [string]$item.$AutostartValueName
    if (-not $EmbeddedHost) { return -not [string]::IsNullOrWhiteSpace($command) }
    return $command.StartsWith(('"' + $OverlayExePath + '" '), [StringComparison]::OrdinalIgnoreCase)
  } catch { return $false }
}
function Test-AutostartEnabled {
  if (-not $EmbeddedHost) { return (Test-LegacyAutostartForThisInstall) }
  try {
    $task = Get-FreakShowAutostartTask
    return ($null -ne $task -and $task.State -ne 'Disabled' -and $task.Actions.Execute -contains $OverlayExePath)
  } catch { return $false }
}
function Set-AutostartState {
  param([bool]$Enabled)
  try {
    if ($Enabled -and $EmbeddedHost) {
      # The executable requests elevation. Start it through Task Scheduler at logon.
      $taskUser = [Security.Principal.WindowsIdentity]::GetCurrent().Name
      $arguments = '--autostart --content-root ' + (ConvertTo-FreakShowCommandLineArgument $ContentRoot)
      $action = New-ScheduledTaskAction -Execute $OverlayExePath -Argument $arguments -WorkingDirectory (Split-Path -Parent $OverlayExePath)
      $trigger = New-ScheduledTaskTrigger -AtLogOn -User $taskUser
      $principal = New-ScheduledTaskPrincipal -UserId $taskUser -LogonType Interactive -RunLevel Highest
      $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero)
      $existing = @(Get-FreakShowAutostartTasks -IncludeStale)
      $collision = Get-ScheduledTask -TaskName $AutostartTaskName -TaskPath '\' -ErrorAction SilentlyContinue
      if ($collision -and -not (Test-FreakShowAutostartOwner $collision)) { throw 'Der Aufgabenname wird bereits von einem anderen Windows-Benutzer verwendet.' }
      Register-ScheduledTask -TaskName $AutostartTaskName -TaskPath '\' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force -ErrorAction Stop | Out-Null
      foreach ($old in $existing) {
        if ($old.TaskName -ne $AutostartTaskName) { Unregister-ScheduledTask -TaskName $old.TaskName -TaskPath '\' -Confirm:$false -ErrorAction Stop }
      }
      if (Test-LegacyAutostartForThisInstall) {
        Remove-ItemProperty -LiteralPath $AutostartRunKey -Name $AutostartValueName -ErrorAction SilentlyContinue
      }
    } elseif ($Enabled) {
      if (-not (Test-Path -LiteralPath $AutostartRunKey)) { New-Item -Path $AutostartRunKey -Force | Out-Null }
      $command = 'wscript.exe "' + (Join-Path $PSScriptRoot 'Start-Overlay.vbs') + '"'
      Set-ItemProperty -LiteralPath $AutostartRunKey -Name $AutostartValueName -Value $command -Force
    } else {
      if ($EmbeddedHost) {
        foreach ($existing in @(Get-FreakShowAutostartTasks -IncludeStale)) {
          Unregister-ScheduledTask -TaskName $existing.TaskName -TaskPath '\' -Confirm:$false -ErrorAction Stop
        }
      }
      if (Test-LegacyAutostartForThisInstall) {
        Remove-ItemProperty -LiteralPath $AutostartRunKey -Name $AutostartValueName -ErrorAction Stop
      }
    }
    return $true
  } catch {
    Write-Warning ('FreakShow-Autostart: ' + $_.Exception.Message)
    return $false
  }
}
function Initialize-FreakShowAutostart {
  if (-not $EmbeddedHost) { return }
  try {
    $tasks = @(Get-FreakShowAutostartTasks -IncludeStale)
    $current = $tasks | Where-Object { $_.TaskName -eq $AutostartTaskName } | Select-Object -First 1
    if ($current -and $current.State -eq 'Disabled') { return }
    # A healthy task already uses live configuration plus its saved fallback.
    # A one-off manual --content-root override must not rewrite that fallback.
    if ($current -and $current.Actions[0].Arguments -match '^--autostart\s' -and
        $current.Principal.RunLevel -eq 'Highest' -and $current.Principal.LogonType -eq 'Interactive' -and
        $current.Actions[0].WorkingDirectory -eq (Split-Path -Parent $OverlayExePath)) { return }
    $enabled = @($tasks | Where-Object { $_.State -ne 'Disabled' }).Count -gt 0
    if (-not $enabled -and -not (Test-LegacyAutostartForThisInstall)) { return }
    [void](Set-AutostartState -Enabled $true)
  } catch { Write-Warning ('FreakShow-Autostart: ' + $_.Exception.Message) }
}
function Build-AutostartJson {
  $on = if (Test-AutostartEnabled) { 'true' } else { 'false' }
  return ('{"ok":true,"enabled":' + $on + '}')
}

# Beim Herunterfahren uebrig gebliebene Overlay-/WebView2-Prozesse beenden (kein Waisenkind).
function Stop-KappiOverlayProcesses {
  # Der eingebettete Host verwaltet seinen Lebenszyklus selbst. In diesem Modus
  # niemals fremde WebView2- oder alte Overlay-Prozesse pauschal beenden.
  if ($EmbeddedHost) { return }
  try { Get-Process -Name 'HtmlWindowsOverlayModern','HtmlWindowsOverlay' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue } catch {}
  # WebView2-Reste NUR dieses Overlays (am eigenen User-Data-Ordner erkannt) - keine fremden Apps.
  try {
    Get-CimInstance Win32_Process -Filter "Name='msedgewebview2.exe'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -like '*WebView2UserData*' } |
      ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  } catch {}
}

function Write-ImageOverlaysJson {
  param([object]$Incoming)
  $parts = @()
  if ($null -ne $Incoming -and $null -ne $Incoming.images) {
    foreach ($it in @($Incoming.images)) { $o = Build-ImageOverlayJson $it; if ($o) { $parts += $o } }
  }
  $json = '{"images":[' + ($parts -join ',') + ']}'
  $tempPath = $ImageOverlaysPath + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
  try {
    [IO.File]::WriteAllText($tempPath, $json, [Text.UTF8Encoding]::new($true))
    if ([IO.File]::Exists($ImageOverlaysPath)) { [IO.File]::Replace($tempPath, $ImageOverlaysPath, $null) }
    else { [IO.File]::Move($tempPath, $ImageOverlaysPath) }
  } finally {
    if ([IO.File]::Exists($tempPath)) { [IO.File]::Delete($tempPath) }
  }
  return ('{"ok":true,"images":[' + ($parts -join ',') + ']}')
}

# ---- Monitor-Auswahl: welcher physische Bildschirm nutzt das Overlay-Fenster ----
# Get-MonitorsJson listet die Monitore (Index/Position/Größe/Primär); die gewählte
# Nummer landet in overlay-monitor.json. Der Helfer OverlayMonitor.ps1 liest die Datei
# und schiebt das Overlay-Fenster auf diesen Monitor. JSON wird per String gebaut
# (kein ConvertTo-Json), damit ein Ein-Monitor-Array nicht zu einem Objekt kollabiert.
function Get-MonitorsJson {
  try {
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue | Out-Null
    $screens = [System.Windows.Forms.Screen]::AllScreens
    $parts = @()
    for ($i = 0; $i -lt $screens.Count; $i++) {
      $s = $screens[$i]; $b = $s.Bounds
      $prim = if ($s.Primary) { 'true' } else { 'false' }
      $parts += ('{"index":' + $i + ',"primary":' + $prim + ',"x":' + [int]$b.X + ',"y":' + [int]$b.Y + ',"width":' + [int]$b.Width + ',"height":' + [int]$b.Height + '}')
    }
    return ('{"ok":true,"monitors":[' + ($parts -join ',') + ']}')
  } catch {
    return '{"ok":false,"monitors":[]}'
  }
}

# Liefert einen begrenzten Ausschnitt eines physischen Monitors als PNG. Der Aufruf
# erfolgt ausschliesslich per token-geschuetztem POST /screen-capture. X/Y sind relativ
# zum gewaehlt Monitor, damit auch Monitore links/oberhalb des Hauptmonitors sauber
# funktionieren. maxWidth/maxHeight verkleinern nur die Antwort, nicht den Ausschnitt.
function Get-ScreenCaptureBytes {
  param([object]$Incoming)
  Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue | Out-Null
  Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue | Out-Null
  $screens = [System.Windows.Forms.Screen]::AllScreens
  if ($null -eq $screens -or $screens.Count -le 0) { throw 'no monitors' }

  $monitorIndex = 0
  if ($null -ne $Incoming -and $null -ne $Incoming.monitor) { try { $monitorIndex = [int]$Incoming.monitor } catch { $monitorIndex = 0 } }
  if ($monitorIndex -lt 0 -or $monitorIndex -ge $screens.Count) { $monitorIndex = 0 }
  $bounds = $screens[$monitorIndex].Bounds

  $x = 0; $y = 0; $width = [int]$bounds.Width; $height = [int]$bounds.Height
  if ($null -ne $Incoming) {
    if ($null -ne $Incoming.x) { try { $x = [int]$Incoming.x } catch {} }
    if ($null -ne $Incoming.y) { try { $y = [int]$Incoming.y } catch {} }
    if ($null -ne $Incoming.width) { try { $width = [int]$Incoming.width } catch {} }
    if ($null -ne $Incoming.height) { try { $height = [int]$Incoming.height } catch {} }
  }
  $x = [Math]::Max(0, [Math]::Min([int]$bounds.Width - 1, $x))
  $y = [Math]::Max(0, [Math]::Min([int]$bounds.Height - 1, $y))
  $width = [Math]::Max(1, [Math]::Min([int]$bounds.Width - $x, $width))
  $height = [Math]::Max(1, [Math]::Min([int]$bounds.Height - $y, $height))

  $maxWidth = $width; $maxHeight = $height
  if ($null -ne $Incoming) {
    if ($null -ne $Incoming.maxWidth) { try { $maxWidth = [int]$Incoming.maxWidth } catch {} }
    if ($null -ne $Incoming.maxHeight) { try { $maxHeight = [int]$Incoming.maxHeight } catch {} }
  }
  $maxWidth = [Math]::Max(1, [Math]::Min(1200, $maxWidth))
  $maxHeight = [Math]::Max(1, [Math]::Min(800, $maxHeight))
  $scale = [Math]::Min(1.0, [Math]::Min($maxWidth / [double]$width, $maxHeight / [double]$height))
  $targetWidth = [Math]::Max(1, [int][Math]::Round($width * $scale))
  $targetHeight = [Math]::Max(1, [int][Math]::Round($height * $scale))

  $source = $null; $target = $null; $captureGraphics = $null; $resizeGraphics = $null; $memory = $null
  try {
    $source = New-Object System.Drawing.Bitmap($width, $height, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $captureGraphics = [System.Drawing.Graphics]::FromImage($source)
    $captureGraphics.CopyFromScreen(
      [int]$bounds.X + $x,
      [int]$bounds.Y + $y,
      0,
      0,
      (New-Object System.Drawing.Size($width, $height)),
      [System.Drawing.CopyPixelOperation]::SourceCopy
    )
    if ($targetWidth -ne $width -or $targetHeight -ne $height) {
      $target = New-Object System.Drawing.Bitmap($targetWidth, $targetHeight, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
      $resizeGraphics = [System.Drawing.Graphics]::FromImage($target)
      $resizeGraphics.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
      $resizeGraphics.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
      $resizeGraphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
      $resizeGraphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
      $resizeGraphics.DrawImage($source, 0, 0, $targetWidth, $targetHeight)
    } else { $target = $source }
    $memory = New-Object System.IO.MemoryStream
    $target.Save($memory, [System.Drawing.Imaging.ImageFormat]::Png)
    $result = $memory.ToArray()
    return ,$result
  } finally {
    if ($null -ne $resizeGraphics) { $resizeGraphics.Dispose() }
    if ($null -ne $captureGraphics) { $captureGraphics.Dispose() }
    if ($null -ne $target -and -not [object]::ReferenceEquals($target, $source)) { $target.Dispose() }
    if ($null -ne $source) { $source.Dispose() }
    if ($null -ne $memory) { $memory.Dispose() }
  }
}
function Read-OverlayMonitorJson {
  try {
    if (Test-Path -LiteralPath $OverlayMonitorPath) {
      $obj = (Get-Content -LiteralPath $OverlayMonitorPath -Raw -ErrorAction Stop) | ConvertFrom-Json -ErrorAction Stop
      $idx = 0; if ($null -ne $obj -and $null -ne $obj.index) { try { $idx = [int]$obj.index } catch { $idx = 0 } }
      if ($idx -lt 0) { $idx = 0 }
      return ('{"ok":true,"index":' + $idx + '}')
    }
  } catch {}
  return '{"ok":true,"index":0}'
}
function Write-OverlayMonitorJson {
  param([object]$Incoming)
  $idx = 0
  if ($null -ne $Incoming -and $null -ne $Incoming.index) { try { $idx = [int]$Incoming.index } catch { $idx = 0 } }
  if ($idx -lt 0) { $idx = 0 }
  try { Set-Content -LiteralPath $OverlayMonitorPath -Value ('{"index":' + $idx + '}') -Encoding UTF8 } catch {}
  return ('{"ok":true,"index":' + $idx + '}')
}

# Geteilte Streamer.bot-Verbindungsdaten (Host/Port). Damit die Einstellungsseite
# (externer Browser) und das Overlay (WebView2) DENSELBEN Wert nutzen - der
# localStorage der beiden Umgebungen ist getrennt, diese Datei ist es nicht.
function Read-WebSocketConfigJson {
  try {
    if (Test-Path -LiteralPath $WebSocketConfigPath) {
      $obj = (Get-Content -LiteralPath $WebSocketConfigPath -Raw -ErrorAction Stop) | ConvertFrom-Json -ErrorAction Stop
      if ($null -ne $obj) {
        $cfgHost = ''
        if ($null -ne $obj.host) { $cfgHost = ([string]$obj.host).Trim() }
        $cfgPort = 0
        if ($null -ne $obj.port) { try { $cfgPort = [int]$obj.port } catch { $cfgPort = 0 } }
        if ((Test-WebSocketHost $cfgHost) -and $cfgPort -gt 0 -and $cfgPort -le 65535) {
          $hostEsc = $cfgHost.Replace('\', '\\').Replace('"', '\"')
          return ('{"ok":true,"configured":true,"host":"' + $hostEsc + '","port":' + $cfgPort + '}')
        }
      }
    }
  } catch {}
  return '{"ok":true,"configured":false}'
}
function Test-WebSocketHost {
  param([string]$HostValue)
  $value = ([string]$HostValue).Trim()
  if ([string]::IsNullOrWhiteSpace($value) -or $value.Length -gt 253) { return $false }
  # Hostnamen, IPv4 und IPv6 zulassen; Pfade und URLs ablehnen.
  if ($value -match '[\\/\s]' -or $value.Contains('://')) { return $false }
  return ($value -match '^[A-Za-z0-9._:\-\[\]%]+$')
}
function Write-WebSocketConfigJson {
  param([object]$Incoming)
  $cfgHost = ''
  if ($null -ne $Incoming -and $null -ne $Incoming.host) { $cfgHost = ([string]$Incoming.host).Trim() }
  $cfgPort = 0
  if ($null -ne $Incoming -and $null -ne $Incoming.port) { try { $cfgPort = [int]$Incoming.port } catch { $cfgPort = 0 } }
  if (-not (Test-WebSocketHost $cfgHost) -or $cfgPort -le 0 -or $cfgPort -gt 65535) {
    return '{"ok":false,"error":"invalid host or port"}'
  }
  $hostEsc = $cfgHost.Replace('\', '\\').Replace('"', '\"')
  $json = '{"host":"' + $hostEsc + '","port":' + $cfgPort + ',"updatedAt":' + (Get-NowMilliseconds) + '}'
  try {
    $dir = Split-Path -Parent $WebSocketConfigPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $tempPath = "$WebSocketConfigPath.tmp"
    Set-Content -LiteralPath $tempPath -Value $json -Encoding UTF8
    Move-Item -LiteralPath $tempPath -Destination $WebSocketConfigPath -Force
  } catch {}
  return ('{"ok":true,"configured":true,"host":"' + $hostEsc + '","port":' + $cfgPort + '}')
}

function Ensure-EmoteRainUsersFile {
  $dir = Split-Path -Parent $EmoteRainUsersPath
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  if (-not (Test-Path -LiteralPath $EmoteRainUsersPath)) {
    Set-Content -LiteralPath $EmoteRainUsersPath -Value '{"ok":true,"users":[],"greetHours":0,"updatedAt":0}' -Encoding UTF8
  }
}
function Read-EmoteRainUsersJson {
  Ensure-EmoteRainUsersFile
  try { return (Get-Content -LiteralPath $EmoteRainUsersPath -Raw -ErrorAction Stop) } catch { return '{"ok":true,"users":[],"updatedAt":0}' }
}
function Write-EmoteRainUsersJson {
  param([object]$Incoming)
  Ensure-EmoteRainUsersFile
  $users = @()
  if ($null -ne $Incoming -and $null -ne $Incoming.users) { $users = @($Incoming.users) }
  # Begruessungs-Pause (Stunden, 0-24). 0 = bei jeder Nachricht.
  $greetHours = 0
  if ($null -ne $Incoming -and $null -ne $Incoming.greetHours) {
    $greetHours = [int](ConvertTo-SafeDouble -Value $Incoming.greetHours -Fallback 0 -Min 0 -Max 24)
  }
  # Beim Start (Stream/Overlay) die Begruessungs-Merkliste einmal leeren?
  $greetResetOnStart = $false
  if ($null -ne $Incoming -and $null -ne $Incoming.greetResetOnStart) {
    $greetResetOnStart = [bool]$Incoming.greetResetOnStart
  }
  # WICHTIG: users manuell als Array bauen - ConvertTo-Json entpackt sonst
  # Ein-Element-Listen zu einem Objekt (Overlay erwartet aber ein Array).
  $parts = @()
  foreach ($u in $users) { $parts += ($u | ConvertTo-Json -Depth 6 -Compress) }
  $usersJson = '[' + ($parts -join ',') + ']'
  $resetJson = if ($greetResetOnStart) { 'true' } else { 'false' }
  $json = '{"ok":true,"users":' + $usersJson + ',"greetHours":' + $greetHours + ',"greetResetOnStart":' + $resetJson + ',"updatedAt":' + (Get-NowMilliseconds) + '}'
  $tmp = "$EmoteRainUsersPath.tmp"
  Set-Content -LiteralPath $tmp -Value $json -Encoding UTF8
  Move-Item -LiteralPath $tmp -Destination $EmoteRainUsersPath -Force
  return $json
}

function Get-VideoOverlaysJson {
  $saved = @(Read-SavedVideoOverlays)
  $scanned = @(Get-JavaScriptVideoOverlays)
  $savedBySource = @{}
  $savedById = @{}
  foreach ($item in $saved) {
    if (-not [string]::IsNullOrWhiteSpace([string]$item.sourceFile)) { $savedBySource[[string]$item.sourceFile.ToLowerInvariant()] = $item }
    if (-not [string]::IsNullOrWhiteSpace([string]$item.id)) { $savedById[[string]$item.id] = $item }
  }

  $result = @()
  $seen = @{}
  foreach ($scan in $scanned) {
    $candidate = $scan
    $sourceKey = [string]$scan.sourceFile.ToLowerInvariant()
    if ($savedBySource.ContainsKey($sourceKey)) { $candidate = $savedBySource[$sourceKey] }
    elseif ($savedById.ContainsKey([string]$scan.id)) { $candidate = $savedById[[string]$scan.id] }
    $normalized = Normalize-VideoOverlayItem $candidate
    if ($null -ne $normalized) {
      $result += $normalized
      $seen[[string]$normalized.id] = $true
    }
  }
  foreach ($item in $saved) {
    if ($seen.ContainsKey([string]$item.id)) { continue }
    $normalized = Normalize-VideoOverlayItem $item
    if ($null -ne $normalized) { $result += $normalized }
  }

  return ([ordered]@{ ok = $true; items = $result; paused = (Read-VideoPaused); updatedAt = Get-NowMilliseconds } | ConvertTo-Json -Depth 6 -Compress)
}

# Spiegelt Name/Trigger/Pfad/Lautstaerke eines Effekts in seine per-Ordner-.json
# UND in die Effekt-.js (rewardTitle/videoPath/volume). Nur geaenderte Effekte,
# mit Struktur-Check, damit keine .js beschaedigt wird.
function Sync-EffectFilesFromItems {
  param([object[]]$Items, [hashtable]$Previous)
  $contentRoot = [System.IO.Path]::GetFullPath(($ContentRoot))
  foreach ($it in $Items) {
    try {
      $src = [string]$it.sourceFile
      if ([string]::IsNullOrWhiteSpace($src)) { continue }

      # Nur synchronisieren, wenn sich fuer diesen Effekt etwas geaendert hat.
      $old = if ($Previous -and $Previous.ContainsKey([string]$it.id)) { $Previous[[string]$it.id] } else { $null }
      $changed = ($null -eq $old) -or
                 ([string]$old.trigger  -ne [string]$it.trigger)  -or
                 ([string]$old.videoPath -ne [string]$it.videoPath) -or
                 ([string]$old.name     -ne [string]$it.name)     -or
                 ([string]$old.volume   -ne [string]$it.volume)
      if (-not $changed) { continue }

      $srcAbs = [System.IO.Path]::GetFullPath((Join-Path $contentRoot $src))
      $contentPrefix = $contentRoot.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
      if (-not $srcAbs.StartsWith($contentPrefix, [StringComparison]::OrdinalIgnoreCase)) { continue }
      $dir = Split-Path -Parent $srcAbs
      if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }

      # 1) per-Ordner-.json aktualisieren (nur bei Aenderung)
      $leaf = Split-Path $dir -Leaf
      $jsonPath = Join-Path $dir ($leaf + '.json')
      $newJson = ($it | ConvertTo-Json -Depth 6 -Compress)
      $existingJson = if (Test-Path -LiteralPath $jsonPath) { (Get-Content -LiteralPath $jsonPath -Raw) } else { '' }
      if ($existingJson.Trim() -ne $newJson) { Set-Content -LiteralPath $jsonPath -Value $newJson -Encoding UTF8 }

      # 2) Effekt-.js angleichen: rewardTitle = Trigger, videoPath, volume
      if (Test-Path -LiteralPath $srcAbs -PathType Leaf) {
        $raw = Get-Content -LiteralPath $srcAbs -Raw
        if ($raw -match 'rewardTitle' -and $raw -match 'videoPath') {
          $trig  = ([string]$it.trigger).Replace("'", '')
          $vpath = ([string]$it.videoPath).Replace("'", '')
          $vol   = ([double]$it.volume / 100).ToString('0.0#', [System.Globalization.CultureInfo]::InvariantCulture)
          $new = $raw
          $new = [regex]::Replace($new, "rewardTitle\s*:\s*(['`"])[^'`"]*\1", "rewardTitle: '$trig'")
          $new = [regex]::Replace($new, "videoPath\s*:\s*(['`"])[^'`"]*\1", "videoPath: '$vpath'")
          $new = [regex]::Replace($new, "volume\s*:\s*[0-9]+(?:\.[0-9]+)?", "volume: $vol")
          # Struktur muss erhalten bleiben, sonst nicht schreiben.
          if ($new -ne $raw -and $new -match 'rewardTitle' -and $new -match 'playVideo' -and $new -match 'General\.Custom') {
            Set-Content -LiteralPath $srcAbs -Value $new -Encoding UTF8
          }
        }
      }
    } catch {}
  }
}

function Write-VideoOverlaysJson {
  param([object]$Incoming)
  Ensure-VideoOverlaysFile
  # Alt-Zustand vor dem Ueberschreiben merken (nur geaenderte Effekte spiegeln).
  $prev = @{}
  try { foreach ($p in @(Read-SavedVideoOverlays)) { if (-not [string]::IsNullOrWhiteSpace([string]$p.id)) { $prev[[string]$p.id] = $p } } } catch {}
  $source = if ($null -ne $Incoming -and $null -ne $Incoming.items) { @($Incoming.items) } else { @($Incoming) }
  $items = @()
  foreach ($item in $source) {
    $normalized = Normalize-VideoOverlayItem $item
    if ($null -ne $normalized) { $items += $normalized }
  }
  $json = ([ordered]@{ ok = $true; items = $items; updatedAt = Get-NowMilliseconds } | ConvertTo-Json -Depth 6 -Compress)
  $tempPath = "$VideoOverlaysPath.tmp"
  Set-Content -LiteralPath $tempPath -Value $json -Encoding UTF8
  Move-Item -LiteralPath $tempPath -Destination $VideoOverlaysPath -Force
  try { Sync-EffectFilesFromItems -Items $items -Previous $prev } catch {}
  return $json
}

function Get-SafeFolderName {
  param([string]$Name)
  $n = [string]$Name
  foreach ($c in [System.IO.Path]::GetInvalidFileNameChars()) { $n = $n.Replace([string]$c, '_') }
  $n = $n.Trim().Trim('.')
  if ([string]::IsNullOrWhiteSpace($n)) { $n = 'Overlay' }
  if ($n.Length -gt 80) { $n = $n.Substring(0, 80) }
  return $n
}

# Passt in index.html den <script src="...">-Pfad einer verschobenen Trigger-Datei an.
# Case-insensitiv (index.html nutzt teils Kleinschreibung). Legt einmalig ein Backup an.
function Update-OverlayIndexScript {
  param([string]$ContentRoot, [string]$JsBaseName, [string]$NewRelPath)
  # WICHTIG: index.html liegt seit dem app/-Umzug NICHT mehr im Content-Ordner, sondern in
  # $AppRoot (wird von der Bridge unter /content/index.html ausgeliefert). Der alte
  # ContentRoot-Pfad zeigte ins Leere -> die Funktion tat still gar nichts, und nach einem
  # "Aufraeumen"-Lauf zeigten die 82 Modul-<script>-Tags auf tote Pfade (Trigger tot).
  $indexPath = Join-Path $AppRoot 'index.html'
  if (-not (Test-Path -LiteralPath $indexPath -PathType Leaf)) { return }
  if ([string]::IsNullOrWhiteSpace($JsBaseName)) { return }
  try {
    $raw = Get-Content -LiteralPath $indexPath -Raw
    $escBase = [regex]::Escape($JsBaseName)
    $pattern = "(<script[^>]*src\s*=\s*['`"])(?:[^'`"]*/)?$escBase(['`"])"
    $replacement = "`${1}$NewRelPath`$2"
    $new = [regex]::Replace($raw, $pattern, $replacement, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($new -ne $raw) { Set-Content -LiteralPath $indexPath -Value $new -Encoding UTF8 }
  } catch {}
}

# Legt anhand der Gruppen Ordner (Content/Gruppe/Overlay/) an, verschiebt die Videos hinein,
# schreibt pro Overlay eine JSON und aktualisiert den videoPath in den zugehörigen .js-Dateien.
# Bei $dryRun wird nur der Plan zurückgegeben, nichts geändert.
function Invoke-GroupOrganizer {
  param([object]$Incoming)

  $dryRun = if ($null -ne $Incoming -and $null -ne $Incoming.dryRun) { [System.Convert]::ToBoolean($Incoming.dryRun) } else { $true }
  $items = if ($null -ne $Incoming -and $null -ne $Incoming.items) { @($Incoming.items) } else { @() }
  # Wie viele Videos maximal pro Aufruf verschoben werden (0 = unbegrenzt, z. B. fuer die Vorschau).
  $limit = if ($null -ne $Incoming -and $null -ne $Incoming.limit) { [int]$Incoming.limit } else { 0 }

  $contentRoot = [System.IO.Path]::GetFullPath(($ContentRoot)).TrimEnd('\', '/')
  $rootWithSep = $contentRoot + [System.IO.Path]::DirectorySeparatorChar

  $plan = @()
  $moved = 0
  $remaining = 0
  $updatedItems = @()

  foreach ($item in $items) {
    if ($null -eq $item) { continue }
    $group = ([string]$item.group).Trim()
    $videoRel = [string]$item.videoPath

    if ([string]::IsNullOrWhiteSpace($videoRel) -or ($videoRel -match '^(?:https?|file)://')) {
      $updatedItems += $item
      continue
    }

    # Ohne Gruppe kommen die Videos in den allgemeinen Ordner.
    if ([string]::IsNullOrWhiteSpace($group)) { $group = 'Allgemein' }

    $groupName = Get-SafeFolderName $group
    $currentAbs = [System.IO.Path]::GetFullPath((Join-Path $contentRoot $videoRel))
    $fileName = [System.IO.Path]::GetFileName($currentAbs)
    # Ordnername = Videodateiname (eindeutig), damit jedes Video seinen eigenen Ordner bekommt.
    $overlayName = Get-SafeFolderName ([System.IO.Path]::GetFileNameWithoutExtension($fileName))
    if ([string]::IsNullOrWhiteSpace($overlayName)) { $overlayName = Get-SafeFolderName ([string]$item.name) }
    # Ziel-Layout ist die NEUE Ordnerstruktur Content/media/videos/<Gruppe>/<Overlay>/ –
    # frueher baute der Organizer Content/<Gruppe>/ (altes Layout) und zog damit alle
    # Videos wieder aus media/videos heraus (Ursache der toten Effekt-Module).
    $targetDir = Join-Path (Join-Path (Join-Path $contentRoot 'media\videos') $groupName) $overlayName
    $videoTargetAbs = Join-Path $targetDir $fileName
    $newVideoRel = "media/videos/$groupName/$overlayName/$fileName"

    # .js-Trigger-Datei (soll in denselben Ordner)
    $sourceFile = [string]$item.sourceFile
    $jsBase = ''
    $jsCurrentAbs = ''
    $jsTargetAbs = ''
    $newJsRel = ''
    if (-not [string]::IsNullOrWhiteSpace($sourceFile)) {
      $jsBase = [System.IO.Path]::GetFileName($sourceFile)
      $jsCurrentAbs = [System.IO.Path]::GetFullPath((Join-Path $contentRoot $sourceFile))
      $jsTargetAbs = Join-Path $targetDir $jsBase
      $newJsRel = "media/videos/$groupName/$overlayName/$jsBase"
    }

    $entry = [ordered]@{ name = [string]$item.name; group = $group; from = $videoRel; to = $newVideoRel; sourceFile = $sourceFile; status = '' }

    if (-not $currentAbs.StartsWith($rootWithSep, [System.StringComparison]::OrdinalIgnoreCase)) {
      $entry.status = 'ausserhalb Content - uebersprungen'
      $plan += $entry; $updatedItems += $item; continue
    }

    $videoAtTarget = ($currentAbs -ieq $videoTargetAbs)
    $videoNeeds = (-not $videoAtTarget) -and (Test-Path -LiteralPath $currentAbs -PathType Leaf) -and (-not (Test-Path -LiteralPath $videoTargetAbs))
    $jsAtTarget = ($jsBase -ne '') -and ($jsCurrentAbs -ieq $jsTargetAbs)
    $jsNeeds = ($jsBase -ne '') -and (-not $jsAtTarget) -and (Test-Path -LiteralPath $jsCurrentAbs -PathType Leaf) -and (-not (Test-Path -LiteralPath $jsTargetAbs)) -and $jsCurrentAbs.StartsWith($rootWithSep, [System.StringComparison]::OrdinalIgnoreCase)

    # Bereits fertig (Video am Ziel und .js am Ziel bzw. keine .js)
    if (-not $videoNeeds -and -not $jsNeeds) {
      $entry.status = if ($videoAtTarget) { 'schon fertig' } else { 'nichts zu tun' }
      $itemCopy = $item
      if ($videoAtTarget) { $itemCopy.videoPath = $newVideoRel }
      if ($jsAtTarget) { $itemCopy.sourceFile = $newJsRel }
      $plan += $entry; $updatedItems += $itemCopy; continue
    }

    if ($dryRun) {
      $entry.status = 'wird verschoben'
      $plan += $entry
      $itemCopy = $item
      if ($videoNeeds -or $videoAtTarget) { $itemCopy.videoPath = $newVideoRel }
      if ($jsNeeds -or $jsAtTarget) { $itemCopy.sourceFile = $newJsRel }
      $updatedItems += $itemCopy
      continue
    }

    # Haeppchen-Grenze
    if ($limit -gt 0 -and $moved -ge $limit) {
      $entry.status = 'wartet'
      $plan += $entry; $updatedItems += $item; $remaining++
      continue
    }

    try {
      if (-not (Test-Path -LiteralPath $targetDir)) { New-Item -ItemType Directory -Path $targetDir -Force | Out-Null }
      $itemCopy = $item

      # 1) Video verschieben (falls noetig)
      if ($videoNeeds) { Move-Item -LiteralPath $currentAbs -Destination $videoTargetAbs }
      if ($videoNeeds -or $videoAtTarget) { $itemCopy.videoPath = $newVideoRel }

      # 2) .js-Datei verschieben + index.html-Pfad anpassen (falls noetig)
      if ($jsNeeds) {
        Move-Item -LiteralPath $jsCurrentAbs -Destination $jsTargetAbs
        Update-OverlayIndexScript -ContentRoot $contentRoot -JsBaseName $jsBase -NewRelPath $newJsRel
        $itemCopy.sourceFile = $newJsRel
      } elseif ($jsAtTarget) {
        $itemCopy.sourceFile = $newJsRel
      }

      # 3) videoPath in der .js (am endgueltigen Ort) aktualisieren
      # ($jsTargetAbs ist LEER bei Videos ohne sourceFile -> Test-Path wuerfe dann einen Fehler)
      $jsFinalAbs = ''
      if ($jsTargetAbs -ne '' -and (Test-Path -LiteralPath $jsTargetAbs -PathType Leaf)) { $jsFinalAbs = $jsTargetAbs }
      elseif ($jsCurrentAbs -ne '' -and (Test-Path -LiteralPath $jsCurrentAbs -PathType Leaf)) { $jsFinalAbs = $jsCurrentAbs }
      if ($jsFinalAbs -ne '' -and $videoRel -ne $newVideoRel) {
        try {
          $jsRaw = Get-Content -LiteralPath $jsFinalAbs -Raw
          $escOld = [regex]::Escape($videoRel)
          $jsNew = [regex]::Replace($jsRaw, "videoPath\s*:\s*(['`"])$escOld\1", "videoPath: `$1$newVideoRel`$1")
          if ($jsNew -ne $jsRaw) { Set-Content -LiteralPath $jsFinalAbs -Value $jsNew -Encoding UTF8 }
        } catch {}
      }

      # 4) JSON pro Overlay schreiben
      try {
        $settings = Normalize-VideoOverlayItem $itemCopy
        if ($null -ne $settings) {
          Set-Content -LiteralPath (Join-Path $targetDir ($overlayName + '.json')) -Value ($settings | ConvertTo-Json -Depth 6 -Compress) -Encoding UTF8
        }
      } catch {}

      $moved++
      $entry.status = 'verschoben'
      $entry.sourceFile = $itemCopy.sourceFile
      $updatedItems += $itemCopy
    } catch {
      $entry.status = 'Fehler: ' + ($_.Exception.Message)
      $plan += $entry; $updatedItems += $item; continue
    }
    $plan += $entry
  }

  if (-not $dryRun) {
    try { [void](Write-VideoOverlaysJson ([pscustomobject]@{ items = $updatedItems })) } catch {}
  }

  return ([ordered]@{ ok = $true; dryRun = $dryRun; moved = $moved; remaining = $remaining; total = $plan.Count; plan = $plan } | ConvertTo-Json -Depth 6 -Compress)
}

function Read-PositionPreviewJson {
  Ensure-PositionPreviewFile
  try {
    $raw = Get-Content -LiteralPath $PositionPreviewPath -Raw -ErrorAction Stop
    $preview = $raw | ConvertFrom-Json -ErrorAction Stop
    $now = Get-NowMilliseconds
    $activeItems = @()
    if ($null -ne $preview.items) {
      foreach ($item in @($preview.items)) {
        $notExpired = -not $item.expiresAt -or ([int64]$item.expiresAt -ge $now)
        if ($item.visible -and $notExpired) { $activeItems += $item }
      }
    }
    $topLevelActive = $preview.visible -and (-not $preview.expiresAt -or ([int64]$preview.expiresAt -ge $now))
    $preview.items = $activeItems
    $preview.visible = $topLevelActive -or ($activeItems.Count -gt 0)
    return ($preview | ConvertTo-Json -Depth 6 -Compress)
  } catch {
    $preview = New-PositionPreviewObject ([pscustomobject]@{ visible = $false })
    return ($preview | ConvertTo-Json -Depth 6 -Compress)
  }
}

function Write-PositionPreviewJson {
  param([object]$Incoming)

  Ensure-PositionPreviewFile
  $preview = New-PositionPreviewObject $Incoming
  $json = ($preview | ConvertTo-Json -Depth 6 -Compress)
  $tempPath = "$PositionPreviewPath.tmp"
  Set-Content -LiteralPath $tempPath -Value $json -Encoding UTF8
  Move-Item -LiteralPath $tempPath -Destination $PositionPreviewPath -Force
  return $json
}

function Get-OverlayStatusJson {
  $processes = if ($EmbeddedHost) { @(Get-Process -Id $PID -ErrorAction SilentlyContinue) } else { @(Get-Process -Name 'HtmlWindowsOverlay','HtmlWindowsOverlayModern' -ErrorAction SilentlyContinue) }
  $output = Read-OverlayOutputEnabled
  # "running" = Zustand des Overlay-Ausgabe-Schalters (An/Aus), NICHT ob der Prozess lebt.
  # Der Prozess soll ja gerade weiterlaufen, wenn die Ausgabe aus ist.
  $status = [ordered]@{
    ok = $true
    running = $output
    outputEnabled = $output
    processRunning = $processes.Count -gt 0
    pids = @($processes | ForEach-Object { $_.Id })
    engine = 'WebView2'
  }
  return ($status | ConvertTo-Json -Compress)
}

function Start-OverlayProcess {
  Write-OverlayOutputEnabled $true   # Ausgabe an
  if ($EmbeddedHost) { return Get-OverlayStatusJson }
  $processes = @(Get-Process -Name 'HtmlWindowsOverlay','HtmlWindowsOverlayModern' -ErrorAction SilentlyContinue)
  if ($processes.Count -eq 0) {
    $path = $OverlayExePath
    if (-not (Test-Path -LiteralPath $path)) {
      throw "Overlay EXE nicht gefunden: $path"
    }
    # WebView2-Cache aus, damit immer der aktuelle Overlay-Code geladen wird.
    $env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = '--disable-http-cache --disk-cache-size=1'
    Start-Process -FilePath $path -WorkingDirectory (Split-Path -Parent $path) -WindowStyle Hidden
    # Waechter starten: beendet die Bridge, sobald die Overlay-EXE geschlossen wird (Einzel-Instanz per Mutex).
    try {
      $wd = Join-Path $PSScriptRoot 'OverlayWatchdog.ps1'
      if (Test-Path -LiteralPath $wd) {
        Start-Process powershell.exe -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $wd + '"') -WindowStyle Hidden
      }
    } catch {}
    Start-Sleep -Milliseconds 1500
  }
  return Get-OverlayStatusJson
}

function Stop-OverlayProcess {
  # NUR die Ausgabe ausschalten (Overlay wird per Suspend ausgeblendet). Die EXE NICHT
  # beenden – sonst reißt der Watchdog die Bridge (Port 18081) mit und die Steuerung
  # verliert die Verbindung. Prozess + Port bleiben also bewusst am Leben.
  Write-OverlayOutputEnabled $false
  return Get-OverlayStatusJson
}

function Test-ControlToken {
  param([hashtable]$Headers)
  return $Headers.ContainsKey('x-kappi-token') -and $Headers['x-kappi-token'] -eq $ControlToken
}

function Test-GameControlRuntimeRequest {
  param([hashtable]$Headers, [string]$RemoteIp)
  $ip = ([string]$RemoteIp) -replace '^::ffff:', ''
  if ($ip -ne '127.0.0.1' -and $ip -ne '::1') { return $false }
  if (-not $Headers.ContainsKey('x-freakshow-runtime') -or $Headers['x-freakshow-runtime'] -ne 'overlay') { return $false }
  if ($Headers.ContainsKey('origin') -and ([string]$Headers['origin']) -notmatch '^http://(127\.0\.0\.1|localhost):18081$') { return $false }
  return $true
}

function Test-LocalOrigin {
  param([hashtable]$Headers)
  if (-not $Headers.ContainsKey('origin') -or [string]::IsNullOrWhiteSpace($Headers['origin'])) { return $true }
  # localhost UND private LAN-Bereiche (10.x, 192.168.x, 172.16-31.x) erlauben – fuer LAN-Zugriff.
  return ([string]$Headers['origin']) -match '^https?://(127\.0\.0\.1|localhost|\[::1\]|10(\.\d{1,3}){3}|192\.168(\.\d{1,3}){2}|172\.(1[6-9]|2\d|3[01])(\.\d{1,3}){2})(:\d+)?$'
}

# IP-Freigabe: welche Geraete auf die Bridge duerfen. Liste in allowed-ips.json (gecacht per
# Aenderungszeit). LEERE Liste = nur dieser PC. Sobald IPs eingetragen sind,
# duerfen NUR diese + Loopback/eigene Adressen (dieser PC ist NIE aussperrbar -> Notausgang am Host).
$script:AllowedIpsCache = @()
$script:AllowedIpsMt = -1
function Read-AllowedIps {
  try {
    if (Test-Path -LiteralPath $AllowedIpsPath) {
      $mt = (Get-Item -LiteralPath $AllowedIpsPath).LastWriteTimeUtc.Ticks
      if ($script:AllowedIpsMt -ne $mt) {
        $script:AllowedIpsMt = $mt
        $raw = Get-Content -LiteralPath $AllowedIpsPath -Raw -ErrorAction Stop
        $obj = if ([string]::IsNullOrWhiteSpace($raw)) { $null } else { $raw | ConvertFrom-Json -ErrorAction Stop }
        $arr = @()
        if ($null -ne $obj -and $null -ne $obj.ips) { foreach ($i in @($obj.ips)) { $s = ([string]$i).Trim(); if ($s) { $arr += $s } } }
        $script:AllowedIpsCache = $arr
      }
    } else { $script:AllowedIpsMt = 0; $script:AllowedIpsCache = @() }
  } catch { $script:AllowedIpsCache = @() }
  return $script:AllowedIpsCache
}
# Eigene Adressen DIESES PCs (LAN-IPs etc.), ~60s gecacht: Der Host darf sich nie selbst
# aussperren - auch nicht, wenn er die Seite ueber seine eigene LAN-IP (statt 127.0.0.1) oeffnet.
$script:LocalIpsCache = $null
$script:LocalIpsAt = 0
function Get-LocalMachineIps {
  $now = Get-NowMilliseconds
  if ($null -eq $script:LocalIpsCache -or (($now - $script:LocalIpsAt) -gt 60000)) {
    $ips = @()
    try { foreach ($a in [System.Net.Dns]::GetHostAddresses([System.Net.Dns]::GetHostName())) { $ips += ($a.ToString() -replace '%\d+$', '') } } catch {}
    $script:LocalIpsCache = $ips
    $script:LocalIpsAt = $now
  }
  return $script:LocalIpsCache
}
function Test-IpAllowed {
  param([string]$Ip)
  if ([string]::IsNullOrWhiteSpace($Ip)) { return $true }
  $ip = $Ip -replace '^::ffff:', ''                                  # IPv4-mapped IPv6 normalisieren
  if ($ip -eq '127.0.0.1' -or $ip -eq '::1' -or $ip -eq '0.0.0.0') { return $true }  # Loopback immer erlaubt
  if (@(Get-LocalMachineIps) -contains $ip) { return $true }         # eigene LAN-Adressen immer erlaubt
  $list = Read-AllowedIps
  if ($null -eq $list -or @($list).Count -eq 0) { return $false }    # leer = nur dieser PC
  return (@($list) -contains $ip)
}

function Get-CorsResponseHeaders {
  param([string]$Methods = 'GET, POST, OPTIONS')
  $result = @()
  $origin = [string]$script:ResponseCorsOrigin
  if (-not [string]::IsNullOrWhiteSpace($origin)) {
    $result += "Access-Control-Allow-Origin: $origin"
    $result += 'Vary: Origin'
    $result += "Access-Control-Allow-Methods: $Methods"
    $result += 'Access-Control-Allow-Headers: Content-Type, X-Kappi-Token'
  }
  return $result
}

# Prueft per MSG_PEEK, ob der komplette HTTP-Header bereits im Socket liegt.
# DataAvailable allein reicht nicht: Chrome/WebView2 schicken bei Preconnects teils nur
# einen Header-Anfang. ReadLine blockierte dann den einfaedigen Loop bis zum 3000-ms-Timeout.
function Test-HttpHeaderAvailable {
  param([System.Net.Sockets.TcpClient]$Client)
  if ($null -eq $Client) { return $false }
  try {
    $available = [int]$Client.Available
    if ($available -le 0) { return $false }
    $peekLength = [Math]::Min($available, 65536)
    $peek = New-Object byte[] $peekLength
    $read = $Client.Client.Receive($peek, 0, $peekLength, [System.Net.Sockets.SocketFlags]::Peek)
    if ($read -lt 4) { return $false }
    for ($i = 0; $i -le ($read - 4); $i++) {
      if ($peek[$i] -eq 13 -and $peek[$i + 1] -eq 10 -and $peek[$i + 2] -eq 13 -and $peek[$i + 3] -eq 10) { return $true }
    }
  } catch {}
  return $false
}
function Write-HttpResponse {
  param(
    [System.IO.Stream]$Stream,
    [int]$StatusCode,
    [string]$Reason,
    [string]$Body,
    [string]$ContentType = 'application/json'
  )

  if ($null -eq $Body) { $Body = '' }
  $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($Body)
  $corsHeaders = @(Get-CorsResponseHeaders)
  $headers = @(
    "HTTP/1.1 $StatusCode $Reason",
    "Content-Type: $ContentType; charset=utf-8",
    "Content-Length: $($bodyBytes.Length)"
  ) + $corsHeaders + @(
    'Permissions-Policy: local-network-access=*, local-network=*, loopback-network=*',
    'Cache-Control: no-store',
    'Connection: close',
    '',
    ''
  ) -join "`r`n"

  $headerBytes = [System.Text.Encoding]::ASCII.GetBytes($headers)
  $Stream.Write($headerBytes, 0, $headerBytes.Length)
  if ($bodyBytes.Length -gt 0) {
    $Stream.Write($bodyBytes, 0, $bodyBytes.Length)
  }
  $Stream.Flush()
}

function Get-ObsConnectionPath { return (Join-Path (Split-Path -Parent $UiStatePath) 'obs-connection.dat') }
function Read-ObsConnectionConfig {
  $path = Get-ObsConnectionPath
  if (-not [IO.File]::Exists($path)) { return $null }
  try {
    $protected = [Convert]::FromBase64String([IO.File]::ReadAllText($path).Trim())
    $plain = [Security.Cryptography.ProtectedData]::Unprotect($protected, [Text.Encoding]::UTF8.GetBytes('FreakShow.ObsConnection.v1'), [Security.Cryptography.DataProtectionScope]::CurrentUser)
    return ([Text.Encoding]::UTF8.GetString($plain) | ConvertFrom-Json -ErrorAction Stop)
  } catch { throw 'Saved OBS connection could not be decrypted for this Windows user' }
}
function Write-ObsConnectionConfig {
  param($Config)
  $path = Get-ObsConnectionPath
  [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
  $plain = [Text.Encoding]::UTF8.GetBytes(($Config | ConvertTo-Json -Depth 4 -Compress))
  $protected = [Security.Cryptography.ProtectedData]::Protect($plain, [Text.Encoding]::UTF8.GetBytes('FreakShow.ObsConnection.v1'), [Security.Cryptography.DataProtectionScope]::CurrentUser)
  $temp = $path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
  try {
    [IO.File]::WriteAllText($temp, [Convert]::ToBase64String($protected), [Text.Encoding]::ASCII)
    if ([IO.File]::Exists($path)) { [IO.File]::Replace($temp, $path, [NullString]::Value) } else { [IO.File]::Move($temp, $path) }
  } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}
function Initialize-ObsConnection {
  $script:ObsConnectionError = ''
  try {
    if ($null -eq $script:ObsConnection) {
      if (-not ('FreakShowObs.Connection' -as [type])) {
        $source = Join-Path $PSScriptRoot 'ObsConnection.cs'
        if (-not [IO.File]::Exists($source)) { throw 'OBS connection component unavailable' }
        Add-Type -Path $source -ReferencedAssemblies 'System.dll','System.Core.dll','System.Web.Extensions.dll'
      }
      $script:ObsConnection = New-Object FreakShowObs.Connection -ArgumentList ($Port + 2)
    }
    $saved = Read-ObsConnectionConfig
    if ($saved) { $script:ObsConnection.Configure(($saved.config | ConvertTo-Json -Depth 4 -Compress), [string]$saved.password) }
  } catch { $script:ObsConnectionError = 'OBS connection initialization failed' }
}
function Test-ObsRequestOrigin {
  param([hashtable]$Headers)
  if (-not $Headers.ContainsKey('host')) { return $false }
  try {
    $uri = [Uri]('http://' + $Headers['host'])
    if ($uri.Port -ne $Port -or $uri.UserInfo -or $uri.AbsolutePath -ne '/' -or $uri.Query -or $uri.Fragment) { return $false }
    $hostName = $uri.Host.Trim('[',']')
    $hostAddress = $null
    if ([Net.IPAddress]::TryParse($hostName, [ref]$hostAddress)) { $hostName = $hostAddress.ToString() }
    $own = @('localhost','127.0.0.1','::1',[Net.Dns]::GetHostName()) + @(Get-LocalMachineIps)
    if ($own -notcontains $hostName) { return $false }
    $originHost = if ($hostName.Contains(':')) { '[' + $hostName + ']' } else { $hostName.ToLowerInvariant() }
    $expectedOrigin = 'http://' + $originHost + $(if (-not $uri.IsDefaultPort) { ':' + $Port })
    if ($Headers.ContainsKey('origin') -and $Headers['origin'] -cne $expectedOrigin) { return $false }
    if ($Headers.ContainsKey('sec-fetch-site') -and $Headers['sec-fetch-site'] -notin @('same-origin','none')) { return $false }
    return $true
  } catch { return $false }
}
function Set-ObsConnectionConfig {
  param($Incoming)
  if ($null -eq $script:ObsConnection) { throw 'OBS connection component unavailable' }
  Assert-ProgramObject $Incoming @('enabled','host','port','secure','mediaPort','lan','fps','quality','maxWidth','maxHeight','password','clearPassword')
  if ($null -eq $Incoming -or $Incoming.enabled -isnot [bool]) { throw 'Boolean enabled required' }
  $saved = Read-ObsConnectionConfig
  $password = if ($saved) { [string]$saved.password } else { '' }
  if ($null -ne $Incoming.clearPassword -and $Incoming.clearPassword -isnot [bool]) { throw 'Boolean clearPassword required' }
  if ($Incoming.clearPassword) { $password = '' }
  if ($null -ne $Incoming.password) {
    if ($Incoming.password -isnot [string] -or $Incoming.password.Length -gt 1024) { throw 'Invalid password value' }
    $password = [string]$Incoming.password
  }
  $config = [ordered]@{}
  foreach ($name in @('enabled','host','port','secure','mediaPort','lan','fps','quality','maxWidth','maxHeight')) { if ($null -ne $Incoming.$name) { $config[$name] = $Incoming.$name } }
  $json = $config | ConvertTo-Json -Depth 4 -Compress
  # Configure validates before starting its background worker. Roll back if persistence fails.
  $script:ObsConnection.Configure($json, $password)
  try { Write-ObsConnectionConfig ([ordered]@{config=$config;password=$password}) }
  catch {
    if ($saved) { $script:ObsConnection.Configure(($saved.config | ConvertTo-Json -Depth 4 -Compress), [string]$saved.password) } else { $script:ObsConnection.Disconnect() }
    throw 'OBS connection could not be saved'
  }
  $script:ObsConnectionError = ''
  return '{"ok":true}'
}

function Read-ObsPluginPayload {
  param([string]$Command, [int]$MaxLength)

  $pipe = [System.IO.Pipes.NamedPipeClientStream]::new(
    '.', 'FreakShow.OBS.v1', [System.IO.Pipes.PipeDirection]::InOut,
    [System.IO.Pipes.PipeOptions]::Asynchronous, [System.Security.Principal.TokenImpersonationLevel]::Identification
  )
  $deadline = [System.Threading.CancellationTokenSource]::new(750)
  $timer = [Diagnostics.Stopwatch]::StartNew()
  try {
    $pipe.Connect(80)
    $request = [System.Text.Encoding]::ASCII.GetBytes($Command)
    $write = $pipe.WriteAsync($request, 0, $request.Length, $deadline.Token)
    if (-not $write.Wait([Math]::Max(1, 750 - [int]$timer.ElapsedMilliseconds))) { return }
    [void]$write.GetAwaiter().GetResult()
    $lengthBytes = [byte[]]::new(4)
    for ($read = 0; $read -lt 4;) {
      if ($timer.ElapsedMilliseconds -ge 750) { return }
      $pending = $pipe.ReadAsync($lengthBytes, $read, 4 - $read, $deadline.Token)
      if (-not $pending.Wait([Math]::Max(1, 750 - [int]$timer.ElapsedMilliseconds))) { return }
      $count = $pending.GetAwaiter().GetResult()
      if ($count -eq 0) { return }
      $read += $count
    }
    $length = [BitConverter]::ToInt32($lengthBytes, 0)
    if ($length -lt 1 -or $length -gt $MaxLength) { return }
    $payload = [byte[]]::new($length)
    for ($read = 0; $read -lt $length;) {
      if ($timer.ElapsedMilliseconds -ge 750) { return }
      $pending = $pipe.ReadAsync($payload, $read, $length - $read, $deadline.Token)
      if (-not $pending.Wait([Math]::Max(1, 750 - [int]$timer.ElapsedMilliseconds))) { return }
      $count = $pending.GetAwaiter().GetResult()
      if ($count -eq 0) { return }
      $read += $count
    }
    return ,$payload
  } catch {
    # OBS is starting, busy or closed. The viewer will retry.
  } finally {
    $pipe.Dispose()
    $deadline.Dispose()
  }
}

function Write-BinaryBytesResponse {
  param(
    [System.IO.Stream]$Stream,
    [byte[]]$BodyBytes,
    [string]$ContentType = 'application/octet-stream'
  )

  if ($null -eq $BodyBytes) { $BodyBytes = [byte[]]::new(0) }
  $corsHeaders = @(Get-CorsResponseHeaders)
  $headers = @(
    'HTTP/1.1 200 OK',
    "Content-Type: $ContentType",
    "Content-Length: $($BodyBytes.Length)"
  ) + $corsHeaders + @(
    'Permissions-Policy: local-network-access=*, local-network=*, loopback-network=*',
    'Cache-Control: no-store',
    'Connection: close',
    '',
    ''
  ) -join "`r`n"

  $headerBytes = [System.Text.Encoding]::ASCII.GetBytes($headers)
  $Stream.Write($headerBytes, 0, $headerBytes.Length)
  if ($BodyBytes.Length -gt 0) {
    $Stream.Write($BodyBytes, 0, $BodyBytes.Length)
  }
  $Stream.Flush()
}

function Write-StaticFileResponse {
  param(
    [System.IO.Stream]$Stream,
    [string]$Path,
    [string]$ContentType
  )

  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    Write-HttpResponse -Stream $Stream -StatusCode 404 -Reason 'Not Found' -Body '{"ok":false,"error":"not found"}'
    return
  }

  $body = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
  Write-HttpResponse -Stream $Stream -StatusCode 200 -Reason 'OK' -Body $body -ContentType $ContentType
}

function Write-SettingsPageResponse {
  param(
    [System.IO.Stream]$Stream,
    [string]$Path
  )

  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    Write-HttpResponse -Stream $Stream -StatusCode 404 -Reason 'Not Found' -Body '{"ok":false,"error":"not found"}'
    return
  }

  # Steuerseite: den pro-Installation erzeugten Control-Token erst beim Ausliefern
  # einsetzen. Im HTML steht nur der Platzhalter __BRIDGE_CONTROL_TOKEN__.
  $body = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
  $body = $body.Replace('__BRIDGE_CONTROL_TOKEN__', $ControlToken)
  Write-HttpResponse -Stream $Stream -StatusCode 200 -Reason 'OK' -Body $body -ContentType 'text/html; charset=utf-8'
}

# Dateilose Vorschau fuer bekannte externe Overlays. Die HTML-Seite wird nur bei
# Bedarf vom festen Originalanbieter in den Arbeitsspeicher geladen und kurz
# gecacht. Es wird nichts unter Content/html-overlays gespeichert. Feste Ziele
# statt einer freien URL verhindern, dass der Endpunkt als beliebiger Proxy
# (SSRF) missbraucht werden kann.
$script:ExternalPreviewCache = @{}
$script:ExternalPreviewCacheAt = @{}
$ExternalPreviewCacheMs = 600000

$script:ProviderTableCache = $null
function Get-ProviderTable {
  if ($null -ne $script:ProviderTableCache) { return $script:ProviderTableCache }
  try {
    $tablePath = Join-Path $AppRoot 'overlay-providers.json'
    if (Test-Path -LiteralPath $tablePath -PathType Leaf) {
      $script:ProviderTableCache = (Get-Content -LiteralPath $tablePath -Raw -Encoding UTF8 | ConvertFrom-Json)
    }
  } catch { $script:ProviderTableCache = $null }
  return $script:ProviderTableCache
}

function Get-ExternalPreviewDefinition {
  param([string]$Kind)
  # Zuerst die zentrale Anbieter-Tabelle (app/overlay-providers.json) befragen.
  # Der Code-switch darunter bleibt nur als Rueckfallebene, falls die Datei fehlt.
  $table = Get-ProviderTable
  if ($null -ne $table -and $null -ne $table.providers) {
    foreach ($provider in @($table.providers)) {
      if ($null -eq $provider -or [string]$provider.relayKind -ne $Kind) { continue }
      if ([string]::IsNullOrWhiteSpace([string]$provider.relayUrl)) { continue }
      return @{ Url = [string]$provider.relayUrl; Base = [string]$provider.relayBase }
    }
  }
  switch ($Kind) {
    'chatrd' {
      return @{ Url = 'https://vortisrd.github.io/chatrd/chat.html'; Base = 'https://vortisrd.github.io/chatrd/' }
    }
    'tawmae-giphy' {
      return @{ Url = 'https://tawmae.xyz/overlays/giphy-and-sb'; Base = 'https://tawmae.xyz/overlays/' }
    }
    'tawmae-better-shoutouts' {
      return @{ Url = 'https://tawmae.xyz/overlays/better-shoutouts'; Base = 'https://tawmae.xyz/overlays/' }
    }
    'tawmae-dynamic-timers-v2' {
      return @{ Url = 'https://tawmae.xyz/overlays/dynamic-timers-v2'; Base = 'https://tawmae.xyz/overlays/' }
    }
    'tawmae-spotify' {
      return @{ Url = 'https://tawmae.xyz/overlays/spotify-and-sb'; Base = 'https://tawmae.xyz/overlays/' }
    }
    'tawmae-giveaway' {
      return @{ Url = 'https://tawmae.xyz/overlays/giveaway-overlay'; Base = 'https://tawmae.xyz/overlays/' }
    }
    'mustached-viewer-queue' {
      return @{ Url = 'https://mustachedmaniac.com/widgets/Viewer_Queue/'; Base = 'https://mustachedmaniac.com/widgets/Viewer_Queue/' }
    }
    'twitch-alertbox' {
      return @{ Url = 'https://dashboard.twitch.tv/widgets/alertbox'; Base = 'https://dashboard.twitch.tv/' }
    }
    default { return $null }
  }
}

function Set-ExternalPreviewBase {
  param([string]$Html, [string]$BaseHref)
  if ([string]::IsNullOrWhiteSpace($Html)) { return '' }
  $tag = '<base href="' + $BaseHref.Replace('&', '&amp;').Replace('"', '&quot;') + '">'
  $baseRegex = New-Object System.Text.RegularExpressions.Regex('<base\b[^>]*>', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
  if ($baseRegex.IsMatch($Html)) {
    return $baseRegex.Replace($Html, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $tag }, 1)
  }
  $headRegex = New-Object System.Text.RegularExpressions.Regex('<head\b[^>]*>', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
  return $headRegex.Replace($Html, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $m.Value + "`r`n    " + $tag }, 1)
}

function Get-ExternalPreviewHtml {
  param([string]$Kind)
  $def = Get-ExternalPreviewDefinition $Kind
  if ($null -eq $def) { return $null }
  $now = Get-NowMilliseconds
  if ($script:ExternalPreviewCache.ContainsKey($Kind) -and
      $script:ExternalPreviewCacheAt.ContainsKey($Kind) -and
      (($now - [double]$script:ExternalPreviewCacheAt[$Kind]) -lt $ExternalPreviewCacheMs)) {
    return [string]$script:ExternalPreviewCache[$Kind]
  }
  try {
    try { [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12 } catch {}
    $response = Invoke-WebRequest -Uri $def.Url -UseBasicParsing -TimeoutSec 8 -Headers @{ 'User-Agent' = 'FreakShow/1.0 overlay-preview' } -ErrorAction Stop
    $html = Set-ExternalPreviewBase -Html ([string]$response.Content) -BaseHref ([string]$def.Base)
    if ([string]::IsNullOrWhiteSpace($html) -or $html.Length -lt 128) { throw 'empty preview response' }
    $script:ExternalPreviewCache[$Kind] = $html
    $script:ExternalPreviewCacheAt[$Kind] = $now
    return $html
  } catch {
    Write-Host "Externe Vorschau '$Kind' konnte nicht geladen werden: $($_.Exception.Message)"
    return ''
  }
}

function Write-ExternalPreviewResponse {
  param([System.IO.Stream]$Stream, [string]$Kind)
  $html = Get-ExternalPreviewHtml $Kind
  if ($null -eq $html) {
    Write-HttpResponse -Stream $Stream -StatusCode 404 -Reason 'Not Found' -Body '{"ok":false,"error":"unknown preview"}'
    return
  }
  if ([string]::IsNullOrWhiteSpace($html)) {
    $retry = '<!doctype html><meta charset="utf-8"><style>html,body{margin:0;background:transparent;color:#ddd;font:14px sans-serif}body{padding:16px}</style><p>Overlay-Vorschau konnte nicht vom Anbieter geladen werden.</p>'
    Write-HttpResponse -Stream $Stream -StatusCode 502 -Reason 'Bad Gateway' -Body $retry -ContentType 'text/html; charset=utf-8'
    return
  }
  Write-HttpResponse -Stream $Stream -StatusCode 200 -Reason 'OK' -Body $html -ContentType 'text/html; charset=utf-8'
}

# ===== Vorschau-Proxy fuer Anbieter mit Einbettungssperre (previewProxy=true) =====
# Ein normaler Browser darf den X-Frame-Options-Riegel nicht entfernen. Liefert die
# Bridge die Seite UND ihre Dateien selbst aus, kommt alles aus unserer Herkunft -
# der Riegel greift nicht und die Steuerseite kann eine echte Vorschau zeigen.
# Ziele sind auf die Anbieter-Tabelle beschraenkt (kein freier Proxy/SSRF).
function Write-BytesResponse {
  param([System.IO.Stream]$Stream, [int]$StatusCode, [string]$Reason, [byte[]]$Bytes, [string]$ContentType)
  if ($null -eq $Bytes) { $Bytes = New-Object byte[] 0 }
  $corsHeaders = @(Get-CorsResponseHeaders)
  $headers = @(
    "HTTP/1.1 $StatusCode $Reason",
    "Content-Type: $ContentType",
    "Content-Length: $($Bytes.Length)"
  ) + $corsHeaders + @('Cache-Control: no-store', 'Connection: close', '', '') -join "`r`n"
  $headerBytes = [System.Text.Encoding]::ASCII.GetBytes($headers)
  $Stream.Write($headerBytes, 0, $headerBytes.Length)
  if ($Bytes.Length -gt 0) { $Stream.Write($Bytes, 0, $Bytes.Length) }
  $Stream.Flush()
}

function Get-PreviewProxyProvider {
  param([string]$Id)
  $table = Get-ProviderTable
  if ($null -eq $table -or $null -eq $table.providers) { return $null }
  foreach ($provider in @($table.providers)) {
    if ($null -ne $provider -and $provider.previewProxy -eq $true -and [string]$provider.id -eq $Id) { return $provider }
  }
  return $null
}

function Invoke-PreviewProxyFetch {
  param([string]$TargetUrl)
  try { [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12 } catch {}
  $request = [System.Net.HttpWebRequest]::Create($TargetUrl)
  $request.Method = 'GET'
  $request.Timeout = 15000
  $request.UserAgent = 'Mozilla/5.0 FreakShow overlay-preview'
  $request.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
  $response = $request.GetResponse()
  try {
    $memory = New-Object System.IO.MemoryStream
    $response.GetResponseStream().CopyTo($memory)
    return @{ Bytes = $memory.ToArray(); ContentType = [string]$response.ContentType }
  } finally { $response.Close() }
}

function Write-PreviewProxyResponse {
  param([System.IO.Stream]$Stream, [string]$RequestPath, [string]$Query)
  $rest = $RequestPath.Substring('/preview-proxy/'.Length)
  $slash = $rest.IndexOf('/')
  $id = if ($slash -ge 0) { $rest.Substring(0, $slash) } else { $rest }
  $tail = if ($slash -ge 0) { $rest.Substring($slash) } else { '/' }
  $provider = Get-PreviewProxyProvider -Id $id
  if ($null -eq $provider) {
    Write-HttpResponse -Stream $Stream -StatusCode 404 -Reason 'Not Found' -Body '{"ok":false,"error":"unknown preview proxy"}'
    return
  }
  $target = 'https://' + [string]$provider.host + $tail + $Query
  try {
    $fetched = Invoke-PreviewProxyFetch -TargetUrl $target
    $contentType = if ([string]::IsNullOrWhiteSpace($fetched.ContentType)) { 'application/octet-stream' } else { $fetched.ContentType }
    if ($contentType -match 'text/html') {
      $html = [System.Text.Encoding]::UTF8.GetString($fetched.Bytes)
      # Wurzel-absolute Verweise (src="/assets/...") hinter den Proxy legen.
      $prefix = '/preview-proxy/' + $id
      $html = $html.Replace('src="/', 'src="' + $prefix + '/').Replace('href="/', 'href="' + $prefix + '/')
      Write-HttpResponse -Stream $Stream -StatusCode 200 -Reason 'OK' -Body $html -ContentType 'text/html; charset=utf-8'
      return
    }
    Write-BytesResponse -Stream $Stream -StatusCode 200 -Reason 'OK' -Bytes $fetched.Bytes -ContentType $contentType
  } catch {
    Write-HttpResponse -Stream $Stream -StatusCode 502 -Reason 'Bad Gateway' -Body '{"ok":false,"error":"preview proxy fetch failed"}'
  }
}

# Vom App-Code zur Laufzeit nachgeladene Dateien fragen wurzel-absolute Pfade an
# (z. B. /assets/chunk.js) - die stehen je Anbieter in proxyRootPaths.
function Get-PreviewProxyRootProvider {
  param([string]$RequestPath)
  $table = Get-ProviderTable
  if ($null -eq $table -or $null -eq $table.providers) { return $null }
  foreach ($provider in @($table.providers)) {
    if ($null -eq $provider -or $provider.previewProxy -ne $true -or $null -eq $provider.proxyRootPaths) { continue }
    foreach ($root in @($provider.proxyRootPaths)) {
      if (-not [string]::IsNullOrWhiteSpace([string]$root) -and $RequestPath.StartsWith([string]$root, [System.StringComparison]::OrdinalIgnoreCase)) { return $provider }
    }
  }
  return $null
}

# ===== Wo wird welcher Bereich gezeigt: Gaming-PC, OBS oder beides =====
# Je Bereich (videos, images, notes, overlays, carpet) zwei Schalter: "local"
# (Overlay-Fenster auf diesem PC) und "output" (Ausgabe fuer OBS). Fehlt die
# Datei, ist alles an - genau wie bisher.
$script:OutputAreaNames = @('videos', 'images', 'notes', 'overlays', 'carpet')
# NICHT als Parameter mit $PSScriptRoot-Vorgabe: Die Bridge laeuft eingebettet,
# dort ist $PSScriptRoot leer und Join-Path wuerde beim Start abbrechen. Darum vom
# Konfigurationsordner ableiten, den der Host ohnehin uebergibt.
$script:OutputAreasPath = Join-Path (Split-Path -Parent $ExcludedAppsPath) 'output-areas.json'

function Read-OutputAreasJson {
  try {
    if (Test-Path -LiteralPath $script:OutputAreasPath -PathType Leaf) {
      $raw = Get-Content -LiteralPath $script:OutputAreasPath -Raw -ErrorAction Stop
      [void]($raw | ConvertFrom-Json -ErrorAction Stop)
      return $raw
    }
  } catch {}
  $parts = @()
  foreach ($name in $script:OutputAreaNames) { $parts += ('"' + $name + '":{"local":true,"output":true}') }
  return '{"ok":true,"areas":{' + ($parts -join ',') + '}}'
}

function Write-OutputAreasJson {
  param([object]$Incoming)
  $parts = @()
  foreach ($name in $script:OutputAreaNames) {
    $entry = if ($null -ne $Incoming -and $null -ne $Incoming.areas) { $Incoming.areas.$name } else { $null }
    $local = if ($null -ne $entry -and $null -ne $entry.local) { [bool]$entry.local } else { $true }
    $output = if ($null -ne $entry -and $null -ne $entry.output) { [bool]$entry.output } else { $true }
    $parts += ('"' + $name + '":{"local":' + $(if ($local) { 'true' } else { 'false' }) +
               ',"output":' + $(if ($output) { 'true' } else { 'false' }) + '}')
  }
  $json = '{"ok":true,"areas":{' + ($parts -join ',') + '},"updatedAt":' + (Get-NowMilliseconds) + '}'
  try {
    $dir = Split-Path -Parent $script:OutputAreasPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Set-Content -LiteralPath $script:OutputAreasPath -Value $json -Encoding UTF8
  } catch {}
  return $json
}

# Liste der Bereiche, die auf DIESEM PC gezeigt werden - als "only"-Wert.
# Leerer Rueckgabewert = keine Einschraenkung (alles zeigen).
function Get-LocalAreaFilter {
  try {
    $config = (Read-OutputAreasJson) | ConvertFrom-Json -ErrorAction Stop
    $allowed = @()
    foreach ($name in $script:OutputAreaNames) {
      $entry = $config.areas.$name
      if ($null -eq $entry -or $null -eq $entry.local -or [bool]$entry.local) { $allowed += $name }
    }
    if ($allowed.Count -eq $script:OutputAreaNames.Count) { return '' }
    return ($allowed -join ',')
  } catch { return '' }
}

# Wie Get-LocalAreaFilter, nur fuer die Ausgabe (OBS-Spalte der Einstellung).
function Get-OutputAreaFilter {
  try {
    $config = (Read-OutputAreasJson) | ConvertFrom-Json -ErrorAction Stop
    $allowed = @()
    foreach ($name in $script:OutputAreaNames) {
      # Web-Overlays werden in der Ausgabe ohnehin nie gezeigt. Sie hier immer als
      # erlaubt fuehren, sonst wuerde ein (wirkungsloser) Schalter den Filter scharf
      # machen und die uebrigen Bereiche unnoetig einschraenken.
      if ($name -eq 'overlays') { $allowed += $name; continue }
      $entry = $config.areas.$name
      if ($null -eq $entry -or $null -eq $entry.output -or [bool]$entry.output) { $allowed += $name }
    }
    if ($allowed.Count -eq $script:OutputAreaNames.Count) { return '' }
    return ($allowed -join ',')
  } catch { return '' }
}

function Get-ContentTypeForPath {
  param([string]$Path)
  switch ([System.IO.Path]::GetExtension($Path).ToLowerInvariant()) {
    '.html' { return 'text/html; charset=utf-8' }
    '.htm' { return 'text/html; charset=utf-8' }
    '.js' { return 'text/javascript; charset=utf-8' }
    '.mjs' { return 'text/javascript; charset=utf-8' }
    '.css' { return 'text/css; charset=utf-8' }
    '.json' { return 'application/json; charset=utf-8' }
    '.map' { return 'application/json; charset=utf-8' }
    '.xml' { return 'application/xml; charset=utf-8' }
    '.txt' { return 'text/plain; charset=utf-8' }
    '.svg' { return 'image/svg+xml' }
    '.ico' { return 'image/x-icon' }
    '.webp' { return 'image/webp' }
    '.avif' { return 'image/avif' }
    '.apng' { return 'image/apng' }
    '.bmp' { return 'image/bmp' }
    '.webm' { return 'video/webm' }
    '.mp4' { return 'video/mp4' }
    '.mov' { return 'video/quicktime' }
    '.m4v' { return 'video/x-m4v' }
    '.mp3' { return 'audio/mpeg' }
    '.wav' { return 'audio/wav' }
    '.ogg' { return 'audio/ogg' }
    '.png' { return 'image/png' }
    '.jpg' { return 'image/jpeg' }
    '.jpeg' { return 'image/jpeg' }
    '.gif' { return 'image/gif' }
    '.woff' { return 'font/woff' }
    '.woff2' { return 'font/woff2' }
    '.ttf' { return 'font/ttf' }
    '.otf' { return 'font/otf' }
    '.wasm' { return 'application/wasm' }
    '.webmanifest' { return 'application/manifest+json' }
    default { return 'application/octet-stream' }
  }
}

function Test-IsCacheableMediaPath {
  param([string]$Path)
  $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
  return @('.webm','.mp4','.mov','.m4v','.mp3','.wav','.ogg','.ogv','.png','.jpg','.jpeg','.gif','.webp','.avif','.apng','.bmp','.svg','.ico','.woff','.woff2','.ttf','.otf') -contains $ext
}

function Get-MediaValidators {
  param([System.IO.FileInfo]$FileInfo)
  $etag = '"' + ([int64]$FileInfo.Length).ToString('x') + '-' + ([int64]$FileInfo.LastWriteTimeUtc.Ticks).ToString('x') + '"'
  return [pscustomobject]@{ ETag = $etag; LastModified = $FileInfo.LastWriteTimeUtc.ToString('R', [System.Globalization.CultureInfo]::InvariantCulture) }
}

function Test-RequestNotModified {
  param([hashtable]$Headers, [string]$ETag, [datetime]$LastModifiedUtc)
  if ($null -eq $Headers) { return $false }
  if ($Headers.ContainsKey('if-none-match')) {
    foreach ($candidate in ([string]$Headers['if-none-match']).Split(',')) {
      $tag = $candidate.Trim()
      if ($tag.StartsWith('W/')) { $tag = $tag.Substring(2).Trim() }
      if ($tag -eq '*' -or $tag -eq $ETag) { return $true }
    }
    return $false
  }
  if ($Headers.ContainsKey('if-modified-since')) {
    $since = [DateTimeOffset]::MinValue
    if ([DateTimeOffset]::TryParse([string]$Headers['if-modified-since'], [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$since)) {
      $last = $LastModifiedUtc.ToUniversalTime().AddTicks(-($LastModifiedUtc.Ticks % [TimeSpan]::TicksPerSecond))
      if ($last -le $since.UtcDateTime.AddSeconds(1)) { return $true }
    }
  }
  return $false
}

function Test-IfRangeMatches {
  param([hashtable]$Headers, [string]$ETag, [datetime]$LastModifiedUtc)
  if ($null -eq $Headers -or -not $Headers.ContainsKey('if-range')) { return $true }
  $value = ([string]$Headers['if-range']).Trim()
  if ($value.StartsWith('W/')) { return $false }
  if ($value.StartsWith('"')) { return $value -eq $ETag }
  $since = [DateTimeOffset]::MinValue
  if ([DateTimeOffset]::TryParse($value, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$since)) {
    $last = $LastModifiedUtc.ToUniversalTime().AddTicks(-($LastModifiedUtc.Ticks % [TimeSpan]::TicksPerSecond))
    return $last -le $since.UtcDateTime.AddSeconds(1)
  }
  return $false
}
function Write-BinaryFileResponse {
  param(
    [System.IO.Stream]$Stream,
    [string]$Path,
    [hashtable]$Headers
  )

  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    Write-HttpResponse -Stream $Stream -StatusCode 404 -Reason 'Not Found' -Body '{"ok":false,"error":"not found"}'
    return
  }

  $fileInfo = Get-Item -LiteralPath $Path
  $contentType = Get-ContentTypeForPath $Path
  $isMedia = Test-IsCacheableMediaPath $Path
  $mediaExtension = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
  $isStreamMedia = @('.webm','.mp4','.mov','.m4v','.mp3','.wav','.ogg','.ogv') -contains $mediaExtension
  # Die Bridge verarbeitet Requests absichtlich in einer kontrollierten Schleife. Ein offener
  # Video-Range-Request darf deshalb nicht die komplette Datei am Stueck belegen: kurze 2-MiB-
  # Antworten geben /trigger-video, Status und der Bedienseite zwischen zwei Bloecken Vorrang.
  $maxStreamChunkBytes = [int64](2 * 1024 * 1024)
  $cacheControl = if ($isMedia) { 'private, no-cache, must-revalidate' } else { 'no-store' }
  $validators = if ($isMedia) { Get-MediaValidators $fileInfo } else { $null }

  if ($isMedia -and (Test-RequestNotModified -Headers $Headers -ETag $validators.ETag -LastModifiedUtc $fileInfo.LastWriteTimeUtc)) {
    $corsHeaders = @(Get-CorsResponseHeaders -Methods 'GET, OPTIONS')
    $notModifiedHeaders = @(
      'HTTP/1.1 304 Not Modified',
      'Content-Length: 0',
      "ETag: $($validators.ETag)",
      "Last-Modified: $($validators.LastModified)",
      "Cache-Control: $cacheControl",
      'Accept-Ranges: bytes'
    ) + $corsHeaders + @(
      'Permissions-Policy: local-network-access=*, local-network=*, loopback-network=*',
      'Connection: close',
      '',
      ''
    ) -join "`r`n"
    $notModifiedBytes = [System.Text.Encoding]::ASCII.GetBytes($notModifiedHeaders)
    $Stream.Write($notModifiedBytes, 0, $notModifiedBytes.Length)
    $Stream.Flush()
    return
  }

  $start = [int64]0
  $end = [int64]$fileInfo.Length - 1
  $partial = $false
  $rangeAllowed = (-not $isMedia) -or (Test-IfRangeMatches -Headers $Headers -ETag $validators.ETag -LastModifiedUtc $fileInfo.LastWriteTimeUtc)
  if ($rangeAllowed -and $null -ne $Headers -and $Headers.ContainsKey('range')) {
    $rangeMatch = [regex]::Match([string]$Headers['range'], '^bytes=(?<start>\d*)-(?<end>\d*)$', 'IgnoreCase')
    if ($rangeMatch.Success) {
      if (-not [string]::IsNullOrWhiteSpace($rangeMatch.Groups['start'].Value)) { $start = [Math]::Min([int64]$rangeMatch.Groups['start'].Value, [int64]$fileInfo.Length - 1) }
      if (-not [string]::IsNullOrWhiteSpace($rangeMatch.Groups['end'].Value)) { $end = [Math]::Min([int64]$rangeMatch.Groups['end'].Value, [int64]$fileInfo.Length - 1) }
      if ($end -lt $start) { $end = $start }
      $partial = $true
    }
  }
  if ($isStreamMedia -and $partial -and (($end - $start + 1) -gt $maxStreamChunkBytes)) {
    $end = [Math]::Min([int64]$fileInfo.Length - 1, $start + $maxStreamChunkBytes - 1)
  }
  $contentLength = $end - $start + 1
  $responseHeaders = New-Object System.Collections.Generic.List[string]
  $responseHeaders.Add($(if ($partial) { 'HTTP/1.1 206 Partial Content' } else { 'HTTP/1.1 200 OK' }))
  $responseHeaders.Add("Content-Type: $contentType")
  $responseHeaders.Add("Content-Length: $contentLength")
  if ($partial) { $responseHeaders.Add("Content-Range: bytes $start-$end/$($fileInfo.Length)") }
  $responseHeaders.Add('Accept-Ranges: bytes')
  if ($isMedia) { $responseHeaders.Add("ETag: $($validators.ETag)"); $responseHeaders.Add("Last-Modified: $($validators.LastModified)") }
  foreach ($corsHeader in @(Get-CorsResponseHeaders -Methods 'GET, OPTIONS')) { $responseHeaders.Add($corsHeader) }
  $responseHeaders.Add('Permissions-Policy: local-network-access=*, local-network=*, loopback-network=*')
  $responseHeaders.Add("Cache-Control: $cacheControl")
  $responseHeaders.Add('Connection: close')
  $responseHeaders.Add('')
  $responseHeaders.Add('')
  $responseHeaderText = $responseHeaders -join "`r`n"
  $headerBytes = [System.Text.Encoding]::ASCII.GetBytes($responseHeaderText)
  $Stream.Write($headerBytes, 0, $headerBytes.Length)
  $fileStream = [System.IO.File]::OpenRead($Path)
  try {
    [void]$fileStream.Seek($start, [System.IO.SeekOrigin]::Begin)
    $remaining = $contentLength
    $buffer = New-Object byte[] 65536
    while ($remaining -gt 0 -and ($read = $fileStream.Read($buffer, 0, [int][Math]::Min($buffer.Length, $remaining))) -gt 0) {
      $Stream.Write($buffer, 0, $read)
      $remaining -= $read
    }
  } finally { $fileStream.Dispose() }
  $Stream.Flush()
}
function Read-RequestBody {
  param(
    [System.IO.StreamReader]$Reader,
    [int]$Length
  )

  if ($Length -le 0) { return '' }
  # Content-Length zaehlt UTF-8-BYTES, StreamReader liefert UTF-16-Zeichen.
  # Bytegenau zaehlen verhindert den bisherigen 3000-ms-Stall bei Umlauten/Emoji.
  $builder = [System.Text.StringBuilder]::new([Math]::Min($Length, 1048576))
  $buffer = New-Object char[] 8192
  $bytesRead = 0
  $pendingHighSurrogate = $false
  while ($bytesRead -lt $Length) {
    $remainingBytes = $Length - $bytesRead
    $charsToRead = [Math]::Min($buffer.Length, $remainingBytes)
    $next = $Reader.Read($buffer, 0, $charsToRead)
    if ($next -le 0) { break }
    [void]$builder.Append($buffer, 0, $next)
    $offset = 0
    $count = $next
    if ($pendingHighSurrogate) {
      if ($count -gt 0 -and [char]::IsLowSurrogate($buffer[0])) { $bytesRead += 4; $offset = 1; $count-- }
      else { $bytesRead += 3 }
      $pendingHighSurrogate = $false
    }
    if ($count -gt 0 -and [char]::IsHighSurrogate($buffer[$offset + $count - 1])) {
      $pendingHighSurrogate = $true
      $count--
    }
    if ($count -gt 0) { $bytesRead += [System.Text.Encoding]::UTF8.GetByteCount($buffer, $offset, $count) }
  }
  if ($pendingHighSurrogate) { $bytesRead += 3 }
  if ($bytesRead -lt $Length) { throw "Unvollstaendiger Request-Body: $bytesRead von $Length Bytes" }
  return $builder.ToString()
}
function Get-JsonStringField {
  # Zieht ein String-Feld aus einem JSON-Body OHNE JSON-Parser heraus.
  # Nötig, weil ConvertFrom-Json in Windows PowerShell 5.1 nur ~2 MB verträgt,
  # der base64-Video-Upload aber deutlich größer sein kann.
  param([string]$Body, [string]$Field)
  $key = '"' + $Field + '"'
  $ki = $Body.IndexOf($key)
  if ($ki -lt 0) { return '' }
  $ci = $Body.IndexOf(':', $ki + $key.Length)
  if ($ci -lt 0) { return '' }
  $q1 = $Body.IndexOf('"', $ci + 1)
  if ($q1 -lt 0) { return '' }
  $q2 = $Body.IndexOf('"', $q1 + 1)
  if ($q2 -lt 0) { return '' }
  return $Body.Substring($q1 + 1, $q2 - $q1 - 1)
}

function Save-UploadedVideo {
  param(
    [string]$Body,
    [string]$ForcedFolder = '',
    [string[]]$AllowedExtensions = @(),
    [long]$MaxBytes = 0
  )
  if ([string]::IsNullOrWhiteSpace($Body)) { return '{"ok":false,"error":"no data"}' }
  $b64 = Get-JsonStringField -Body $Body -Field 'dataBase64'
  if ([string]::IsNullOrWhiteSpace($b64)) { return '{"ok":false,"error":"no data"}' }
  # evtl. Data-URL-Präfix (data:video/mp4;base64,...) entfernen
  $b64 = $b64 -replace '^data:[^,]*,', ''

  $rawName = Get-JsonStringField -Body $Body -Field 'filename'
  if ([string]::IsNullOrWhiteSpace($rawName)) { $rawName = 'video.webm' }
  $ext = ([System.IO.Path]::GetExtension($rawName)).ToLowerInvariant()
  $allowed = if ($AllowedExtensions.Count -gt 0) {
    @($AllowedExtensions | ForEach-Object { ([string]$_).ToLowerInvariant() })
  } else {
    @('.mp4', '.webm', '.mov', '.m4v', '.ogv', '.ogg', '.gif', '.png', '.jpg', '.jpeg', '.webp', '.bmp', '.apng', '.html', '.htm')
  }
  if ($allowed -notcontains $ext) { return '{"ok":false,"error":"unsupported type"}' }

  $base = [System.IO.Path]::GetFileNameWithoutExtension($rawName)
  $base = ($base -replace '[^A-Za-z0-9_\-]', '_').Trim('_')
  if ([string]::IsNullOrWhiteSpace($base)) { $base = 'video' }

  # Optionaler Ziel-Ordner (z. B. 'backgrounds' oder 'images/<Gruppe>'); pro Segment
  # sicher bereinigt (max. 2 Ebenen), damit Bilder-Gruppen als Unterordner moeglich sind.
  $folderRaw = if ([string]::IsNullOrWhiteSpace($ForcedFolder)) {
    Get-JsonStringField -Body $Body -Field 'folder'
  } else {
    $ForcedFolder
  }
  if ([string]::IsNullOrWhiteSpace($folderRaw)) { $folderRaw = 'uploads' }
  $segs = @(($folderRaw -replace '\\', '/').Split('/') | ForEach-Object { Get-SafeGroupFolderName $_ } | Where-Object { $_ })
  if ($segs.Count -eq 0) { $segs = @('uploads') }
  if ($segs.Count -gt 2) { $segs = @($segs[0], $segs[1]) }
  $folder = ($segs -join '/')

  try {
    $contentRoot = [System.IO.Path]::GetFullPath(($ContentRoot))
    $uploadsDir = Join-Path $contentRoot ($folder -replace '/', [System.IO.Path]::DirectorySeparatorChar)
    if (-not (Test-Path $uploadsDir)) { New-Item -ItemType Directory -Path $uploadsDir -Force | Out-Null }

    $fileName = $base + $ext
    $target = Join-Path $uploadsDir $fileName
    $i = 1
    while (Test-Path $target) {
      $fileName = $base + '_' + $i + $ext
      $target = Join-Path $uploadsDir $fileName
      $i++
    }

    $bytes = [System.Convert]::FromBase64String($b64)
    if ($MaxBytes -gt 0 -and $bytes.LongLength -gt $MaxBytes) {
      return '{"ok":false,"error":"file too large"}'
    }
    [System.IO.File]::WriteAllBytes($target, $bytes)
  } catch {
    return '{"ok":false,"error":"write failed"}'
  }

  $displayName = [System.IO.Path]::GetFileNameWithoutExtension($fileName)
  return (([ordered]@{ ok = $true; path = ($folder + '/' + $fileName); name = $displayName } | ConvertTo-Json -Compress))
}

# Benennt eine bereits hochgeladene Bilddatei um (behaelt den Ordner + die Endung).
# oldPath ist relativ zu Content/ (z. B. "bilder/x.jpeg"); newName wird sicher bereinigt.
function Rename-UploadedFile {
  param([string]$Body)
  if ([string]::IsNullOrWhiteSpace($Body)) { return '{"ok":false,"error":"no data"}' }
  $oldPath = Get-JsonStringField -Body $Body -Field 'oldPath'
  $newName = Get-JsonStringField -Body $Body -Field 'newName'
  if ([string]::IsNullOrWhiteSpace($oldPath) -or [string]::IsNullOrWhiteSpace($newName)) { return '{"ok":false,"error":"missing"}' }
  $oldRel = ($oldPath -replace '\\', '/').TrimStart('/')
  if ($oldRel -match '\.\.') { return '{"ok":false,"error":"bad path"}' }
  $ext = ([System.IO.Path]::GetExtension($oldRel)).ToLowerInvariant()
  $folder = ([System.IO.Path]::GetDirectoryName($oldRel) -replace '\\', '/')
  $base = ($newName -replace '[^A-Za-z0-9_\-]', '_').Trim('_')
  if ([string]::IsNullOrWhiteSpace($base)) { return '{"ok":false,"error":"bad name"}' }
  try {
    $contentRoot = [System.IO.Path]::GetFullPath(($ContentRoot))
    $srcFull = Join-Path $contentRoot ($oldRel -replace '/', '\')
    if (-not (Test-Path -LiteralPath $srcFull)) { return '{"ok":false,"error":"not found"}' }
    $dir = Split-Path -Parent $srcFull
    $fileName = $base + $ext
    $target = Join-Path $dir $fileName
    $i = 1
    while ((Test-Path -LiteralPath $target) -and ($target -ne $srcFull)) {
      $fileName = $base + '_' + $i + $ext; $target = Join-Path $dir $fileName; $i++
    }
    if ($target -ne $srcFull) { Move-Item -LiteralPath $srcFull -Destination $target -Force }
    $rel = if ([string]::IsNullOrWhiteSpace($folder)) { $fileName } else { $folder + '/' + $fileName }
    return (([ordered]@{ ok = $true; path = $rel; name = [System.IO.Path]::GetFileNameWithoutExtension($fileName) } | ConvertTo-Json -Compress))
  } catch {
    return '{"ok":false,"error":"rename failed"}'
  }
}

# --- Bilder-Gruppenordner (Phase 2): Gruppe = Unterordner von images/ ---
# Gruppennamen ordnersicher machen: Buchstaben/Ziffern/_/- behalten, Leerzeichen -> _,
# alles andere raus. Deterministisch, damit Move/Rename/Delete denselben Ordner treffen.
function Get-SafeGroupFolderName {
  param([string]$Name)
  $n = ([string]$Name).Trim()
  if ([string]::IsNullOrWhiteSpace($n)) { return '' }
  $n = [regex]::Replace($n, '[^\w \-]', '')
  $n = [regex]::Replace($n, '\s+', '_')
  return $n.Trim('_', '.', '-')
}
function Get-ImagesContentRoot {
  return ([System.IO.Path]::GetFullPath(($ContentRoot)).TrimEnd('\', '/'))
}
# Verschiebt Bilddatei(en) in den Ordner ihrer Gruppe. Erlaubte Roots sind
# images/, backgrounds/ und notes/backgrounds/.
# Erwartet { items: [ { path, group } ] }, liefert { ok, moved: [ { old, new } ] } zurueck.
function Get-SafeRootName {
  param([object]$Incoming)
  $requested = if ($null -ne $Incoming) { ([string]$Incoming.root -replace '\\', '/').Trim('/') } else { '' }
  if ($requested -eq 'notes/backgrounds') { return 'notes/backgrounds' }
  if ($requested -eq 'backgrounds') { return 'backgrounds' }
  return 'images'
}
function Move-ImagesToGroup {
  param([object]$Incoming)
  $contentRoot = Get-ImagesContentRoot
  $sep = [System.IO.Path]::DirectorySeparatorChar
  $rootName = Get-SafeRootName $Incoming
  $imagesRoot = Join-Path $contentRoot $rootName
  if (-not (Test-Path -LiteralPath $imagesRoot)) { New-Item -ItemType Directory -Path $imagesRoot -Force | Out-Null }
  $moved = @()
  if ($null -ne $Incoming -and $null -ne $Incoming.items) {
    foreach ($it in @($Incoming.items)) {
      try {
        $rel = ([string]$it.path -replace '\\', '/').TrimStart('/')
        if ([string]::IsNullOrWhiteSpace($rel) -or $rel -match '\.\.') { continue }
        $srcAbs = [System.IO.Path]::GetFullPath((Join-Path $contentRoot ($rel -replace '/', $sep)))
        if (-not $srcAbs.StartsWith($contentRoot + $sep, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        if (-not (Test-Path -LiteralPath $srcAbs -PathType Leaf)) { continue }
        $grp = Get-SafeGroupFolderName ([string]$it.group)
        $targetDir = if ($grp) { Join-Path $imagesRoot $grp } else { $imagesRoot }
        if (-not (Test-Path -LiteralPath $targetDir)) { New-Item -ItemType Directory -Path $targetDir -Force | Out-Null }
        $fileName = [System.IO.Path]::GetFileName($srcAbs)
        $targetAbs = Join-Path $targetDir $fileName
        $newRel = if ($grp) { $rootName + '/' + $grp + '/' + $fileName } else { $rootName + '/' + $fileName }
        if (([System.IO.Path]::GetFullPath($targetAbs)).TrimEnd($sep) -ieq $srcAbs.TrimEnd($sep)) {
          $moved += @{ old = $rel; new = $newRel }; continue
        }
        $baseN = [System.IO.Path]::GetFileNameWithoutExtension($fileName); $ext = [System.IO.Path]::GetExtension($fileName); $i = 1
        while (Test-Path -LiteralPath $targetAbs) { $fileName = $baseN + '_' + $i + $ext; $targetAbs = Join-Path $targetDir $fileName; $newRel = if ($grp) { $rootName + '/' + $grp + '/' + $fileName } else { $rootName + '/' + $fileName }; $i++ }
        Move-Item -LiteralPath $srcAbs -Destination $targetAbs -Force
        $moved += @{ old = $rel; new = $newRel }
      } catch {}
    }
  }
  $parts = @()
  foreach ($m in $moved) { $parts += ('{"old":"' + ($m.old.Replace('\', '\\').Replace('"', '\"')) + '","new":"' + ($m.new.Replace('\', '\\').Replace('"', '\"')) + '"}') }
  return ('{"ok":true,"moved":[' + ($parts -join ',') + ']}')
}
# Benennt den Gruppenordner um: images/<alt> -> images/<neu>. Liefert die (bereinigten) Ordnerpfade.
function Rename-ImageGroupFolder {
  param([object]$Incoming)
  $contentRoot = Get-ImagesContentRoot
  $rootName = Get-SafeRootName $Incoming
  $imagesRoot = Join-Path $contentRoot $rootName
  $oldG = Get-SafeGroupFolderName ([string]$Incoming.oldName)
  $newG = Get-SafeGroupFolderName ([string]$Incoming.newName)
  if ([string]::IsNullOrWhiteSpace($oldG) -or [string]::IsNullOrWhiteSpace($newG)) { return '{"ok":false,"error":"bad name"}' }
  $oldDir = Join-Path $imagesRoot $oldG
  $newDir = Join-Path $imagesRoot $newG
  if ([string]::Equals($oldDir, $newDir, [StringComparison]::OrdinalIgnoreCase)) {
    return ('{"ok":true,"oldFolder":"' + $rootName + '/' + $oldG + '","newFolder":"' + $rootName + '/' + $newG + '"}')
  }
  try {
    if (Test-Path -LiteralPath $oldDir -PathType Container) {
      if (Test-Path -LiteralPath $newDir) {
        # A merge handles direct images only. Never remove unprocessed subfolders.
        if (@(Get-ChildItem -LiteralPath $oldDir -Directory -Force).Count -gt 0) {
          return '{"ok":false,"error":"source group contains subfolders"}'
        }
        Get-ChildItem -LiteralPath $oldDir -File | ForEach-Object {
          $t = Join-Path $newDir $_.Name; $b = [System.IO.Path]::GetFileNameWithoutExtension($_.Name); $e = [System.IO.Path]::GetExtension($_.Name); $i = 1
          while (Test-Path -LiteralPath $t) { $t = Join-Path $newDir ($b + '_' + $i + $e); $i++ }
          Move-Item -LiteralPath $_.FullName -Destination $t -Force
        }
        # Remove only an empty source; nested or hidden files must survive.
        if (@(Get-ChildItem -LiteralPath $oldDir -Force).Count -eq 0) { [IO.Directory]::Delete($oldDir, $false) }
      } else {
        Move-Item -LiteralPath $oldDir -Destination $newDir -Force
      }
    } elseif (-not (Test-Path -LiteralPath $newDir)) {
      New-Item -ItemType Directory -Path $newDir -Force | Out-Null
    }
    return ('{"ok":true,"oldFolder":"' + $rootName + '/' + $oldG + '","newFolder":"' + $rootName + '/' + $newG + '"}')
  } catch { return '{"ok":false,"error":"rename failed"}' }
}
# Loescht den Gruppenordner inkl. Dateien. Liefert die geloeschten relativen Pfade.
function Remove-ImageGroupFolder {
  param([object]$Incoming)
  $contentRoot = Get-ImagesContentRoot
  $rootName = Get-SafeRootName $Incoming
  $imagesRoot = Join-Path $contentRoot $rootName
  $grp = Get-SafeGroupFolderName ([string]$Incoming.name)
  if ([string]::IsNullOrWhiteSpace($grp)) { return '{"ok":false,"error":"bad name"}' }
  $dir = Join-Path $imagesRoot $grp
  $deleted = @()
  try {
    if (Test-Path -LiteralPath $dir -PathType Container) {
      Get-ChildItem -LiteralPath $dir -File | ForEach-Object {
        $deleted += ('"' + (($rootName + '/' + $grp + '/' + $_.Name).Replace('\', '\\').Replace('"', '\"')) + '"')
      }
      Remove-Item -LiteralPath $dir -Recurse -Force
    }
    return ('{"ok":true,"folder":"' + $rootName + '/' + $grp + '","deleted":[' + ($deleted -join ',') + ']}')
  } catch { return '{"ok":false,"error":"delete failed"}' }
}

Ensure-SettingsFile
Ensure-PositionPreviewFile
# Die Positionsvorschau ist nur ein kurzlebiger Laufzeitzustand. Nach einem
# Neustart darf ein zuvor gespeicherter blauer Rahmen nicht erneut erscheinen,
# wenn der Schalter in der Oberfläche bereits aus ist.
[void](Write-PositionPreviewJson ([pscustomobject]@{ visible = $false; items = @() }))
Ensure-ExternalLinksFile
Ensure-VideoOverlaysFile
Ensure-EmoteRainUsersFile

$positionPreviewAck = [ordered]@{
  ok = $true
  seen = $false
  frames = 0
  scriptVersion = ''
  width = 0
  height = 0
  updatedAt = 0
}

$videoTrigger = [ordered]@{
  ok = $true
  id = ''
  token = 0
  updatedAt = 0
}

$outputSoundTest = [ordered]@{
  ok = $true
  token = 0
  updatedAt = 0
}

# Kennung dieses Bridge-Starts. Die Ausgabeseite (/freakshow, z. B. als
# OBS-Browserquelle) erkennt daran einen Neustart von FreakShow und laedt sich
# dann selbst neu - sonst bliebe die Quelle auf der alten, toten Seite stehen
# und muesste in OBS von Hand aktualisiert werden.
$BridgeBootId = Get-NowMilliseconds

$emoteRainTest = [ordered]@{
  ok = $true
  name = ''
  token = 0
  updatedAt = 0
}

# Kurzlebiger Live-Zustand der externen Overlay-Links. Das echte Overlay meldet
# hierhin zurueck, was nach Streamer.bot-Triggern gerade wirklich sichtbar ist.
$externalLinksRuntime = [ordered]@{
  ok = $true
  items = @()
  updatedAt = 0
}

Initialize-ProgramOutput

# --- Alte Instanzen wegraeumen, damit beim Start immer die neueste Version laeuft ---
if (-not $EmbeddedHost) { try {
  # Alte Bridge auf Port 18081 beenden (nicht sich selbst) -> Port wird frei.
  Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue |
    Select-Object -ExpandProperty OwningProcess -Unique |
    Where-Object { $_ -ne $PID } |
    ForEach-Object { Stop-Process -Id $_ -Force -ErrorAction SilentlyContinue }
} catch {} }
if (-not $EmbeddedHost) { try {
  # Sicherheitsnetz: alte EmoteRainBridge-Prozesse beenden (nicht sich selbst).
  Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*EmoteRainBridge.ps1*' -and $_.ProcessId -ne $PID } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
} catch {} }
if (-not $EmbeddedHost) { try {
  # Alten Waechter beenden (gleich startet ein frischer).
  Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*OverlayWatchdog.ps1*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
} catch {} }
if (-not $EmbeddedHost) { try {
  # WICHTIG: alte Bridge-Instanz(en) beenden (NICHT sich selbst). Sonst haelt die alte
  # Bridge den Port 18081, die neue kann ihn nicht binden und beendet sich -> es laeuft
  # weiter ALTER Code (z.B. ohne groupTrigger). So uebernimmt ein Neustart zuverlaessig
  # den frischen Code.
  Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*EmoteRainBridge.ps1*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  Start-Sleep -Milliseconds 300
} catch {} }
if (-not $EmbeddedHost) { try {
  # Alte Overlay-EXEs beenden, die VOR dieser Bridge gestartet wurden. Das neue
  # Overlay startet nach der Bridge und bleibt. Verhindert doppelte Fenster ->
  # sonst reagieren zwei Overlays auf denselben Trigger (mehrfaches Abspielen).
  $bridgeStart = (Get-Process -Id $PID -ErrorAction SilentlyContinue).StartTime
  if ($bridgeStart) {
    $cutoff = $bridgeStart.AddSeconds(-10)
    Get-Process -Name 'HtmlWindowsOverlayModern', 'HtmlWindowsOverlay' -ErrorAction SilentlyContinue |
      Where-Object { $_.StartTime -and $_.StartTime -lt $cutoff } |
      ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
  }
} catch {} }
Start-Sleep -Milliseconds 500

# Auf ALLEN IPv4-Adressen lauschen (0.0.0.0) statt nur 127.0.0.1 -> auch im LAN erreichbar
# (z. B. Handy/anderer PC unter 192.168.x.x:$Port). Enthaelt weiterhin 127.0.0.1.
# Aenderungen bleiben durch das Kontroll-Token geschuetzt (Test-ControlToken).
$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Any, $Port)
$bridgeStarted = $false
for ($startTry = 0; $startTry -lt 12; $startTry++) {
  try { $listener.Start(); $bridgeStarted = $true; break }
  catch { Start-Sleep -Milliseconds 400; $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Any, $Port) }
}
if (-not $bridgeStarted) {
  Write-Host "EmoteRainBridge konnte Port $Port nicht starten."
  exit 0
}

Write-Host "EmoteRainBridge laeuft auf http://127.0.0.1:$Port/"

# Lokalen WebSocket-Relay-Proxy starten (fuer HTTPS-Overlays wie ChatRD, die kein
# ws:// zur LAN-IP duerfen). Best effort - schlaegt es fehl, laeuft der Rest weiter.
Start-WsRelayProxy
Initialize-ObsConnection
Initialize-FreakShowAutostart

# Zusaetzlich auf IPv6-Loopback (::1) lauschen. Grund: "localhost" wird unter Windows
# oft zuerst ueber IPv6 (::1) aufgeloest; lauscht dort nichts, entsteht beim Twitch-Login
# ueber localhost eine spuerbare Wartezeit. Best effort - klappt es nicht, laeuft alles
# wie bisher nur ueber IPv4 (127.0.0.1) weiter. ::1 ist wie 127.0.0.1 rein lokal.
$listener6 = $null
try {
  $listener6 = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::IPv6Loopback, $Port)
  $listener6.Start()
  Write-Host "EmoteRainBridge lauscht zusaetzlich auf http://[::1]:$Port/ (localhost schneller)"
} catch {
  $listener6 = $null
}

# Die portable AutoHotkey-v2-Laufzeit im Hintergrund bereitstellen. Die Bridge ist
# zu diesem Zeitpunkt bereits erreichbar; der erste Start wird dadurch nicht blockiert.
Start-AutoHotkeyV2Bootstrap

# Waechter starten: beendet die Bridge, sobald die Overlay-EXE geschlossen wird.
# So laeuft der Waechter automatisch mit - egal ob per Start-Overlay.exe oder .bat.
if (-not $EmbeddedHost) { try {
  $wd = Join-Path $PSScriptRoot 'OverlayWatchdog.ps1'
  if (Test-Path -LiteralPath $wd) {
    Start-Process powershell.exe -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $wd + '"') -WindowStyle Hidden
  }
} catch {} }

# Lebenszeichen des Overlays: es meldet sich per POST /heartbeat. Bleibt das ~15s aus
# (Overlay/EXE geschlossen), raeumt die Bridge auf und beendet sich selbst - zusaetzliches
# Sicherheitsnetz UNABHAENGIG vom OverlayWatchdog (gegen haengende Prozesse).
$OverlayBeatLast    = 0
$OverlaySeen        = $false
$HeartbeatTimeoutMs = 15000
$HeartbeatNextCheck = 0
$OverlaySbConnected = $false   # zuletzt gemeldeter Streamer.bot-Verbindungsstatus des Host-Overlays
$OverlaySbAt        = 0        # Zeitpunkt der Meldung (fuer "frisch?"-Pruefung)
$OverlaySbLastConnectedAt = ''
$OverlaySbLastError = ''
$OverlayViewportWidth  = 0     # echte CSS-Viewportbreite der Overlay-WebView (DPI/Zoom bereits enthalten)
$OverlayViewportHeight = 0
$OverlayDevicePixelRatio = 1.0

# Angenommene, aber noch STUMME Verbindungen: Browser oeffnen "Vorrats"-Sockets (Preconnect),
# auf denen erst spaeter (oder nie) eine Anfrage kommt. Ein blockierendes ReadLine darauf wuerde
# die EINFAEDIGE Bridge fuer ALLE Klienten einfrieren (tote Knoepfe/Verzoegerungen) -> solche
# Sockets werden hier geparkt und nebenbei geprueft, statt zu blockieren.
$ParkedClients = New-Object System.Collections.Generic.List[object]

while ($true) {
  $client = $null
  $stream = $null
  try {
    # 0) Geparkte Verbindungen: Daten eingetroffen -> jetzt verarbeiten; zu lange stumm/tot -> weg.
    for ($pi = $ParkedClients.Count - 1; $pi -ge 0; $pi--) {
      $pk = $ParkedClients[$pi]
      $drop = $false
      try {
        if (Test-HttpHeaderAvailable -Client $pk.Client) { $client = $pk.Client; $stream = $pk.Stream; $ParkedClients.RemoveAt($pi); break }
        if (((Get-NowMilliseconds) -gt $pk.Deadline) -or (-not $pk.Client.Connected)) { $drop = $true }
      } catch { $drop = $true }
      if ($drop) { try { $pk.Client.Close() } catch {}; $ParkedClients.RemoveAt($pi) }
    }

    if ($null -eq $client) {
    # Beide Listener (IPv4 0.0.0.0 + IPv6 ::1) nicht-blockierend abfragen.
    if ($listener.Pending()) {
      $client = $listener.AcceptTcpClient()
    } elseif ($null -ne $listener6 -and $listener6.Pending()) {
      $client = $listener6.AcceptTcpClient()
    } else {
      # 50 ms reichen fuer eine reaktionsschnelle lokale Bedienung und verhindern,
      # dass die PowerShell-Bridge im Leerlauf permanent CPU-Zeit verbraucht.
      Start-Sleep -Milliseconds 50
      # Lebenszeichen-Check (gedrosselt ~alle 2s): kommt vom Overlay ~15s nichts mehr,
      # ist es geschlossen -> aufraeumen und Bridge beenden.
      $hbNow = Get-NowMilliseconds
      if ($hbNow -ge $HeartbeatNextCheck) {
        $HeartbeatNextCheck = $hbNow + 2000
        # Direkt am EXE-Prozess erkennen, ob das Overlay noch laeuft - zuverlaessiger als
        # nur der Heartbeat und faengt auch haengende WebView2-Reste, die noch rendern.
        $exeAlive = if ($EmbeddedHost) { $true } else { [bool](Get-Process -Name 'HtmlWindowsOverlayModern','HtmlWindowsOverlay' -ErrorAction SilentlyContinue) }
        if ($exeAlive) { $OverlaySeen = $true }
        # Heartbeat-Ausfall nur werten, wenn ueberhaupt schon welche kamen (alte Overlay-
        # Version ohne Heartbeat-Skript soll nicht faelschlich beendet werden).
        $beatStale = ($OverlayBeatLast -gt 0 -and (($hbNow - $OverlayBeatLast) -gt $HeartbeatTimeoutMs))
        if ((-not $EmbeddedHost) -and $OverlaySeen -and ((-not $exeAlive) -or $beatStale)) {
          Stop-KappiOverlayProcesses
          break
        }
      }
      continue
    }
    # Sicherheits-Timeouts fuer Request-Body/Antwort. Unvollstaendige HTTP-Header werden
    # darunter vor jedem ReadLine nicht-blockierend erkannt und weiter geparkt.
    try { $client.ReceiveTimeout = 3000; $client.SendTimeout = 3000; $client.NoDelay = $true } catch {}
    # IP-Freigabe pruefen: nicht freigegebene Geraete bekommen eine verstaendliche 403-Antwort
    # (statt eines nackten Verbindungsresets) und werden dann getrennt. Loopback + die eigenen
    # Adressen dieses PCs sind immer erlaubt.
    $remoteIp = ''
    try { $remoteIp = $client.Client.RemoteEndPoint.Address.ToString() } catch {}
    if (-not (Test-IpAllowed $remoteIp)) {
      try { Write-HttpResponse -Stream $client.GetStream() -StatusCode 403 -Reason 'Forbidden' -Body ('{"ok":false,"error":"Dieses Geraet ist nicht freigegeben (Einstellungen -> Verbindungen -> Erlaubte Geraete).","ip":"' + (Escape-JsonString ($remoteIp -replace '^::ffff:', '')) + '"}') } catch {}
      try { $client.Close() } catch {}
      $client = $null
      continue
    }

    $stream = $client.GetStream()
    # Erst lesen, wenn CRLF CRLF komplett im Socket liegt. DataAvailable allein reicht
    # bei teilweise gesendeten Browser-Preconnects nicht und verursachte 3s-Stalls.
    if (-not (Test-HttpHeaderAvailable -Client $client)) {
      Start-Sleep -Milliseconds 4
      if (-not (Test-HttpHeaderAvailable -Client $client)) {
        $ParkedClients.Add([pscustomobject]@{ Client = $client; Stream = $stream; Deadline = ((Get-NowMilliseconds) + 6000) })
        $client = $null
        continue
      }
    }
    } else {
      # Geparkter Client ist aktiv geworden: Absender-IP (fuer /allowed-ips) neu bestimmen.
      $remoteIp = ''
      try { $remoteIp = $client.Client.RemoteEndPoint.Address.ToString() } catch {}
    }

    $reader = [System.IO.StreamReader]::new($stream, [System.Text.Encoding]::UTF8, $false, 4096, $true)

    $requestLine = $reader.ReadLine()
    if ([string]::IsNullOrWhiteSpace($requestLine)) {
      Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false}'
      continue
    }

    $parts = $requestLine.Split(' ')
    $method = if ($parts.Length -gt 0) { $parts[0].ToUpperInvariant() } else { '' }
    $path = if ($parts.Length -gt 1) { $parts[1].Split('?')[0] } else { '/' }
    $rawUrl = if ($parts.Length -gt 1) { $parts[1] } else { '/' }
    $headers = @{}

    while ($true) {
      $line = $reader.ReadLine()
      if ($null -eq $line -or $line -eq '') { break }
      $idx = $line.IndexOf(':')
      if ($idx -gt 0) {
        $headers[$line.Substring(0, $idx).Trim().ToLowerInvariant()] = $line.Substring($idx + 1).Trim()
      }
    }

    # CORS nur fuer die eigene lokale/LAN-Steuerseite freigeben. Fremde Webseiten
    # koennen dadurch Antworten und das eingebettete Kontroll-Token nicht auslesen.
    $script:ResponseCorsOrigin = ''
    if ($headers.ContainsKey('origin') -and (Test-LocalOrigin -Headers $headers)) {
      $script:ResponseCorsOrigin = [string]$headers['origin']
    }

    $contentLength = 0
    if ($headers.ContainsKey('content-length')) {
      [void][int]::TryParse($headers['content-length'], [ref]$contentLength)
    }

    if ($method -eq 'OPTIONS') {
      if ($headers.ContainsKey('origin') -and -not (Test-LocalOrigin -Headers $headers)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"forbidden origin"}'
        continue
      }
      Write-HttpResponse -Stream $stream -StatusCode 204 -Reason 'No Content' -Body '' -ContentType 'text/plain'
      continue
    }

    # Alle Konfigurations- und Bedien-Schreibzugriffe brauchen das pro Installation
    # erzeugte Token. Nur klar abgegrenzte Meldungen aus der Overlay-Laufzeit bleiben
    # tokenlos und besitzen teilweise zusaetzliche Laufzeitpruefungen.
    $runtimePostPaths = @(
      '/heartbeat', '/overlay/heartbeat',
      '/game-control/runtime-trigger',
      '/overlay-instance', '/overlay/overlay-instance',
      '/external-links/runtime', '/overlay/external-links/runtime',
      '/position-preview-ack'
    )
    if ($method -eq 'POST' -and -not ($runtimePostPaths -contains $path) -and -not (Test-ControlToken -Headers $headers)) {
      Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"forbidden"}'
      continue
    }

    # Audio settings API: ordinary playback controls for approved local/LAN clients.
    # The global IP allowlist still runs before this route. Reuse the OBS control
    # same-origin/own-host check without widening the administrative settings API.
    if ($path -eq '/audio-settings') {
      if (-not (Test-ControlToken -Headers $headers) -or -not (Test-ObsRequestOrigin -Headers $headers)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"Same-origin audio request required"}'
        continue
      }
      if ($method -ne 'POST') {
        Write-HttpResponse -Stream $stream -StatusCode 405 -Reason 'Method Not Allowed' -Body '{"ok":false,"error":"Method not allowed"}'
        continue
      }
      try {
        if ($contentLength -le 0 -or $contentLength -gt 4096) { throw 'Audio settings request exceeds limit' }
        $incoming = (Read-RequestBody -Reader $reader -Length $contentLength) | ConvertFrom-Json -ErrorAction Stop
        $audio = Save-ProgramAudioSettings $incoming
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ($audio | ConvertTo-Json -Compress)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"Audio settings could not be saved","code":"audio_save_failed"}'
      }
      continue
    }
    # End audio settings API.

    # Program settings API: changes, backups and local paths are host-only even
    # when another device has permission to operate ordinary overlay controls.
    if (@('/program-settings','/program-info','/program-folder','/content-root','/config-backup','/config-restore','/program-update-check') -contains $path) {
      if(($method -ne 'GET' -or $path -ne '/program-settings') -and -not (Test-ProgramLocalRequest $headers $remoteIp $ControlToken)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"Local trusted settings request required"}'
        continue
      }
      try {
        $result=$null
        if($method -eq 'GET' -and $path -eq '/program-settings'){$result=Read-ProgramSettings}
        elseif($method -eq 'GET' -and $path -eq '/program-info') {
          $programRoot=Split-Path -Parent $OverlayExePath;$pending=Get-PendingContentRoot
          $restart=Test-ProgramContentRootChanged $pending $ContentRoot
          $result=@{ok=$true;version=$ProgramVersion;programRoot=$programRoot;contentRoot=$ContentRoot;logsRoot=(Join-Path $programRoot 'Logs');pendingContentRoot=$(if($restart){$pending}else{''});requiresRestart=[bool]$restart}
        }
        elseif($method -eq 'GET' -and $path -eq '/config-backup'){$result=Get-ProgramBackup}
        elseif($method -eq 'POST') {
          if($contentLength -lt 0 -or $contentLength -gt 4194304){throw 'Settings request exceeds 4 MiB'}
          $incoming=(Read-RequestBody -Reader $reader -Length $contentLength)|ConvertFrom-Json -ErrorAction Stop
          if($null -eq $incoming){throw 'JSON object required'}
          switch($path) {
            '/program-settings' {$result=Save-ProgramSettings $incoming}
            '/content-root' {Assert-ProgramObject $incoming @('path');$result=Set-ProgramContentRoot ([string]$incoming.path)}
            '/config-restore' {$result=Restore-ProgramBackup $incoming}
            '/program-folder' {
              Assert-ProgramObject $incoming @('kind')
              $folder=switch([string]$incoming.kind){'content'{$ContentRoot};'logs'{Join-Path (Split-Path -Parent $OverlayExePath) 'Logs'};default{throw 'Unknown folder kind'}}
              if(-not [IO.Directory]::Exists($folder)){throw 'Folder does not exist'}
              Start-Process -FilePath 'explorer.exe' -ArgumentList ('"'+$folder+'"') -WindowStyle Normal | Out-Null
              $result=@{ok=$true}
            }
            '/program-update-check' {
              Assert-ProgramObject $incoming @()
              if(-not $EmbeddedHost){throw 'Update check requires the FreakShow host'}
              $files=[ordered]@{};$files[(Join-Path (Split-Path -Parent $OverlayOutputPath) 'program-update-request.json')]=@{id=[guid]::NewGuid().ToString('N');createdAt=(Get-NowMilliseconds)}|ConvertTo-Json -Compress
              Write-ProgramFilesTransaction $files;$result=@{ok=$true;queued=$true}
            }
          }
        }
        if($null -eq $result){Write-HttpResponse -Stream $stream -StatusCode 405 -Reason 'Method Not Allowed' -Body '{"ok":false,"error":"Method not allowed"}'}
        else{Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ($result|ConvertTo-Json -Depth 40 -Compress)}
      }catch{Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body (@{ok=$false;error=$_.Exception.Message}|ConvertTo-Json -Compress)}
      continue
    }
    # End program settings API.

    if ($method -eq 'GET' -and ($path -eq '/' -or $path -eq '/overlay-settings' -or $path -eq '/overlay-settings.html')) {
      Write-SettingsPageResponse -Stream $stream -Path $SettingsPagePath
      continue
    }

    if ($method -eq 'GET' -and $path -eq '/overlay-config.js') {
      Write-StaticFileResponse -Stream $stream -Path (Join-Path $AppRoot 'overlay-config.js') -ContentType 'text/javascript'
      continue
    }

    # Der Chat-Import muss schon vor einer Streamer.bot- oder Twitch-Verbindung
    # erreichbar sein. Der Code ist als EXE-Ressource eingebettet; beim direkten
    # PowerShell-Start wird dieselbe .sb-Datei aus dem Projekt-Root geladen.
    if ($method -eq 'GET' -and $path -eq '/chat-import-code') {
      if (!$StreamerBotImportComplete) {
        Write-HttpResponse -Stream $stream -StatusCode 503 -Reason 'Service Unavailable' -Body 'Complete FreakShow import unavailable. Update FreakShow program files.' -ContentType 'text/plain'
      } else {
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body $ChatImportCode -ContentType 'text/plain'
      }
      continue
    }

    # Einmaliger Import fuer die zentrale Aktion "FreakShow - Process Event".
    # FreakShow ruft sie spaeter direkt per Streamer.bot-WebSocket (DoAction) auf;
    # der Benutzer muss deshalb weder Trigger noch Unteraktionen selbst anlegen.
    if ($method -eq 'GET' -and $path -eq '/game-event-import-code') {
      if ([string]::IsNullOrWhiteSpace($ProcessEventImportCode)) {
        Write-HttpResponse -Stream $stream -StatusCode 404 -Reason 'Not Found' -Body 'game event import unavailable' -ContentType 'text/plain'
      } else {
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body $ProcessEventImportCode -ContentType 'text/plain'
      }
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/video-delete' -or $path -eq '/overlay/video-delete')) {
      if (-not (Test-ControlToken -Headers $headers)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"forbidden"}'
        continue
      }
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        $rel = if ($incoming -and $incoming.sourceFile) { [string]$incoming.sourceFile } elseif ($incoming -and $incoming.videoPath) { [string]$incoming.videoPath } else { '' }
        if ([string]::IsNullOrWhiteSpace($rel)) { throw 'kein Pfad' }
        $contentRoot = [System.IO.Path]::GetFullPath(($ContentRoot)).TrimEnd('\', '/')
        $sep = [System.IO.Path]::DirectorySeparatorChar
        $abs = [System.IO.Path]::GetFullPath((Join-Path $contentRoot ($rel.Replace('/', $sep))))
        # SICHERHEIT: Ziel MUSS strikt innerhalb von Content liegen - sonst nichts loeschen.
        if (-not $abs.StartsWith($contentRoot + $sep, [System.StringComparison]::OrdinalIgnoreCase)) { throw 'ausserhalb Content' }
        $fileOnly = ($incoming -and $incoming.fileOnly -eq $true)
        $deletedWhat = 'nichts'
        # A path's depth does not prove that its parent belongs to one effect.
        # Validate both named files before deleting either; preserve neighboring content.
        $targets = @($abs)
        if (-not $fileOnly -and -not [string]::IsNullOrWhiteSpace([string]$incoming.videoPath)) {
          $videoAbs = [IO.Path]::GetFullPath((Join-Path $contentRoot (([string]$incoming.videoPath).Replace('/', $sep))))
          if (-not $videoAbs.StartsWith($contentRoot + $sep, [StringComparison]::OrdinalIgnoreCase)) { throw 'ausserhalb Content' }
          if ($videoAbs -ine $abs) { $targets += $videoAbs }
        }
        foreach ($target in $targets) {
          if (Test-Path -LiteralPath $target -PathType Leaf) { Remove-Item -LiteralPath $target -Force; $deletedWhat = 'file' }
        }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ('{"ok":true,"deleted":"' + $deletedWhat + '"}')
      } catch {
        $m = ([string]$_.Exception.Message).Replace('\', '\\').Replace('"', '\"').Replace("`r", ' ').Replace("`n", ' ')
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body ('{"ok":false,"error":"' + $m + '"}')
      }
      continue
    }

    if ($method -eq 'GET' -and $path -eq '/emote-rain-extended.js') {
      Write-StaticFileResponse -Stream $stream -Path (Join-Path $AppRoot 'emote-rain-extended.js') -ContentType 'text/javascript'
      continue
    }

    # Gemeinsame Emoji-Regen-Animation (auch fuer die Kontrollpanel-Vorschau).
    if ($method -eq 'GET' -and ($path -eq '/emote-rain-anim.js' -or $path.StartsWith('/emote-rain-anim.js?', [System.StringComparison]::OrdinalIgnoreCase))) {
      Write-StaticFileResponse -Stream $stream -Path (Join-Path $AppRoot 'emote-rain-anim.js') -ContentType 'text/javascript'
      continue
    }

    # Dateilose Vorschau bekannter Anbieter. Der Query-String bleibt in der
    # Browser-Adresse erhalten, damit ChatRD/Tawmae ihre Streamer.bot-Parameter
    # wie beim Original-Link aus window.location.search lesen koennen.
    if ($method -eq 'GET' -and $path.StartsWith('/external-preview/', [System.StringComparison]::OrdinalIgnoreCase)) {
      $previewKind = $path.Substring('/external-preview/'.Length).Trim('/').ToLowerInvariant()
      Write-ExternalPreviewResponse -Stream $stream -Kind $previewKind
      continue
    }

    # Vorschau-Proxy (Anbieter mit Einbettungssperre, previewProxy=true in der Tabelle).
    if ($method -eq 'GET' -and $path.StartsWith('/preview-proxy/', [System.StringComparison]::OrdinalIgnoreCase)) {
      $proxyQuery = ''
      $proxyQm = $rawUrl.IndexOf('?')
      if ($proxyQm -ge 0) { $proxyQuery = $rawUrl.Substring($proxyQm) }
      Write-PreviewProxyResponse -Stream $stream -RequestPath $path -Query $proxyQuery
      continue
    }

    # Wurzel-absolute Nachlade-Pfade solcher Anbieter (z. B. /assets/... von Voicemod).
    if ($method -eq 'GET') {
      $rootProxyProvider = Get-PreviewProxyRootProvider -RequestPath $path
      if ($null -ne $rootProxyProvider) {
        $proxyQuery = ''
        $proxyQm = $rawUrl.IndexOf('?')
        if ($proxyQm -ge 0) { $proxyQuery = $rawUrl.Substring($proxyQm) }
        try {
          $fetched = Invoke-PreviewProxyFetch -TargetUrl ('https://' + [string]$rootProxyProvider.host + $path + $proxyQuery)
          $rootType = if ([string]::IsNullOrWhiteSpace($fetched.ContentType)) { 'application/octet-stream' } else { $fetched.ContentType }
          Write-BytesResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Bytes $fetched.Bytes -ContentType $rootType
        } catch {
          Write-HttpResponse -Stream $stream -StatusCode 502 -Reason 'Bad Gateway' -Body '{"ok":false,"error":"preview proxy fetch failed"}'
        }
        continue
      }
    }

    # index.html liegt jetzt in app/, wird aber weiter unter /content/index.html
    # ausgeliefert, damit der relative Basis-Pfad (/content/) fuer die 82 Video-Module
    # und die Effekt-Skripte korrekt bleibt.
    if ($method -eq 'GET' -and ($path -eq '/freakshow' -or $path -eq '/freakshow.html' -or $path -eq '/output' -or $path -eq '/output.html' -or $path -eq '/overlay-output' -or $path -eq '/overlay-output.html')) {
      # Der OBS-Teil der Einstellung wird hier eingesetzt. Steht in der Adresse
      # bereits ein eigenes "only", hat dieses Vorrang (getrennte Ausgaben).
      $outputHtml = [System.IO.File]::ReadAllText((Join-Path $AppRoot 'overlay-output.html'), [System.Text.Encoding]::UTF8)
      $outputHtml = $outputHtml.Replace('__OUTPUT_AREA_FILTER__', (Escape-JsonString (Get-OutputAreaFilter)))
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body $outputHtml -ContentType 'text/html; charset=utf-8'
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/content/index.html' -or $path.StartsWith('/content/index.html?', [System.StringComparison]::OrdinalIgnoreCase))) {
      # Der Bereichs-Filter des GAMING-PCs wird hier eingesetzt - genau wie der
      # Control-Token in der Steuerseite. Er kann nicht nachtraeglich geholt werden,
      # weil er VOR den Modul-Skripten stehen muss. Fuer die Ausgabe (outputViewer)
      # gilt er NICHT: dort entscheidet allein deren eigenes "only".
      $indexHtml = [System.IO.File]::ReadAllText((Join-Path $AppRoot 'index.html'), [System.Text.Encoding]::UTF8)
      $localOnly = ''
      if ($rawUrl -notmatch 'outputViewer=1') { $localOnly = Get-LocalAreaFilter }
      $indexHtml = $indexHtml.Replace('__LOCAL_AREA_FILTER__', (Escape-JsonString $localOnly))
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body $indexHtml -ContentType 'text/html; charset=utf-8'
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/output-areas' -or $path -eq '/overlay/output-areas')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-OutputAreasJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/output-areas' -or $path -eq '/overlay/output-areas')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Write-OutputAreasJson $incoming)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'GET' -and $path.StartsWith('/content/', [System.StringComparison]::OrdinalIgnoreCase)) {
      $contentRoot = [System.IO.Path]::GetFullPath(($ContentRoot)).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
      $relativePath = [System.Uri]::UnescapeDataString($path.Substring(9)).Replace('/', [System.IO.Path]::DirectorySeparatorChar)
      $candidatePath = [System.IO.Path]::GetFullPath((Join-Path $contentRoot $relativePath))
      if (-not $candidatePath.StartsWith($contentRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"forbidden"}'
      } else {
        Write-BinaryFileResponse -Stream $stream -Path $candidatePath -Headers $headers
      }
      continue
    }

    # Overlay-Code liegt jetzt AUSSERHALB von Content (Projekt-Root\app). Eigene Route
    # mit Traversal-Schutz, damit index.html seine Skripte per /app/<datei> laden kann.
    if ($method -eq 'GET' -and $path.StartsWith('/app/', [System.StringComparison]::OrdinalIgnoreCase)) {
      $appRootFull = [System.IO.Path]::GetFullPath($AppRoot).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
      $relativePath = [System.Uri]::UnescapeDataString($path.Substring(5)).Replace('/', [System.IO.Path]::DirectorySeparatorChar)
      $candidatePath = [System.IO.Path]::GetFullPath((Join-Path $appRootFull $relativePath))
      if (-not $candidatePath.StartsWith($appRootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"forbidden"}'
      } else {
        Write-BinaryFileResponse -Stream $stream -Path $candidatePath -Headers $headers
      }
      continue
    }

    if ($method -eq 'GET' -and $path -eq '/health') {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body '{"ok":true}'
      continue
    }

    if ($method -eq 'GET' -and $path -eq '/position-preview-ack') {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ($positionPreviewAck | ConvertTo-Json -Depth 4 -Compress)
      continue
    }

    if ($path.StartsWith('/obs/', [StringComparison]::Ordinal) -and $path -notmatch '^/obs/frame/') {
      if (-not (Test-ObsRequestOrigin $headers)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"error":"Same-origin OBS request required"}'
        continue
      }
      try {
        $obsResult = $null
        if ($method -eq 'GET' -and $path -eq '/obs/status') {
          if ($script:ObsConnectionError) { throw 'OBS connection unavailable' }
          $obsPublicStatus = $script:ObsConnection.GetStatusJson() | ConvertFrom-Json
          $obsPublicStatus | Add-Member -NotePropertyName mode -NotePropertyValue $(if ([IO.File]::Exists((Get-ObsConnectionPath))) { 'configured' } else { 'legacy' })
          if (-not $obsPublicStatus.configured -and $obsPublicStatus.mode -eq 'configured') { $obsPublicStatus.mode = 'disabled' }
          $obsResult = $obsPublicStatus | ConvertTo-Json -Depth 5 -Compress
        } elseif ($method -eq 'POST' -and $path -eq '/obs/connection') {
          if ($contentLength -le 0 -or $contentLength -gt 8192) { throw 'Invalid OBS configuration size' }
          $obsBody = Read-RequestBody -Reader $reader -Length $contentLength
          $obsResult = Set-ObsConnectionConfig ($obsBody | ConvertFrom-Json -ErrorAction Stop)
        } elseif ($method -eq 'GET' -and $path -eq '/obs/session') {
          if ($script:ObsConnectionError) { throw 'OBS connection unavailable' }
          if ($script:ObsConnection.Configured) {
            if ($rawUrl -notmatch '^/obs/session\?scene=([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})$') { throw 'Invalid scene UUID' }
            $obsScene = $Matches[1].ToLowerInvariant()
            $obsOrigin = ([Uri]('http://' + $headers['host'])).GetLeftPart([UriPartial]::Authority)
            $obsResult = $script:ObsConnection.GetSessionJson($obsScene, $obsOrigin, $remoteIp)
          } elseif (-not [IO.File]::Exists((Get-ObsConnectionPath))) {
            $obsResult = '{"protocol":1}'
          } else { throw 'OBS connection disabled' }
        } elseif ($method -eq 'GET' -and $path -eq '/obs/scenes' -and ($script:ObsConnection.Configured -or $script:ObsConnectionError -or [IO.File]::Exists((Get-ObsConnectionPath)))) {
          if ($script:ObsConnectionError -or -not $script:ObsConnection.Configured) { throw 'OBS connection unavailable' }
          $obsResult = $script:ObsConnection.GetScenesJson()
        }
        if ($null -ne $obsResult) {
          Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body $obsResult
          continue
        }
      } catch {
        $code = if ($method -eq 'POST') { 400 } else { 503 }
        Write-HttpResponse -Stream $stream -StatusCode $code -Reason 'OBS unavailable' -Body '{"error":"OBS connection unavailable or invalid configuration"}'
        continue
      }
    }

    if ($method -eq 'GET' -and $path.StartsWith('/obs/', [StringComparison]::Ordinal)) {
      $localObsHost = '^(127\.0\.0\.1|localhost|\[::1\]):' + $Port + '$'
      if (($remoteIp -replace '^::ffff:', '') -notin @('127.0.0.1', '::1') -or
          $headers['host'] -notmatch $localObsHost -or
          ($headers.ContainsKey('sec-fetch-site') -and $headers['sec-fetch-site'] -notin @('same-origin', 'none')) -or
          ($headers.ContainsKey('origin') -and $headers['origin'] -notmatch ('^http://' + $localObsHost.Substring(1)))) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"error":"OBS scenes are available locally only"}'
        continue
      }
      if ($path -eq '/obs/scenes') {
        $payload = Read-ObsPluginPayload -Command 'LIST' -MaxLength (256 * 1024)
        if ($payload) {
          Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ([Text.Encoding]::UTF8.GetString($payload))
          continue
        }
      } elseif ($path -match '^/obs/frame/([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\.png$') {
        $payload = Read-ObsPluginPayload -Command ('FRAME ' + $Matches[1].ToLowerInvariant()) -MaxLength (2 * 1024 * 1024 + 16384)
        if ($payload -and $payload.Length -ge 8 -and [BitConverter]::ToString($payload, 0, 8) -eq '89-50-4E-47-0D-0A-1A-0A') {
          Write-BinaryBytesResponse -Stream $stream -BodyBytes $payload -ContentType 'image/png'
          continue
        }
      } else {
        Write-HttpResponse -Stream $stream -StatusCode 404 -Reason 'Not Found' -Body '{"error":"unknown OBS endpoint"}'
        continue
      }
      Write-HttpResponse -Stream $stream -StatusCode 503 -Reason 'Service Unavailable' -Body '{"error":"OBS scene service unavailable"}'
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/external-links' -or $path -eq '/overlay/external-links')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-ExternalLinksJson)
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/external-links/runtime' -or $path -eq '/overlay/external-links/runtime')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ($externalLinksRuntime | ConvertTo-Json -Depth 5 -Compress)
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/video-overlays' -or $path -eq '/overlay/video-overlays')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Get-VideoOverlaysJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/video-overlays' -or $path -eq '/overlay/video-overlays')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Write-VideoOverlaysJson $incoming)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/video-bubble-upload' -or $path -eq '/overlay/video-bubble-upload')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      $result = Save-UploadedVideo `
        -Body $body `
        -ForcedFolder 'video-bubbles' `
        -AllowedExtensions @('.html', '.htm', '.webm', '.txt') `
        -MaxBytes (15L * 1024L * 1024L)
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body $result
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/video-upload' -or $path -eq '/overlay/video-upload')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Save-UploadedVideo $body)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/image-rename' -or $path -eq '/overlay/image-rename')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Rename-UploadedFile $body)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/image-move' -or $path -eq '/overlay/image-move')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Move-ImagesToGroup $incoming)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/image-group-rename' -or $path -eq '/overlay/image-group-rename')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Rename-ImageGroupFolder $incoming)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/image-group-delete' -or $path -eq '/overlay/image-group-delete')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Remove-ImageGroupFolder $incoming)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/video-pause' -or $path -eq '/overlay/video-pause')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (([ordered]@{ ok = $true; paused = (Read-VideoPaused) } | ConvertTo-Json -Compress))
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/video-pause' -or $path -eq '/overlay/video-pause')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        $p = if ($null -ne $incoming -and $null -ne $incoming.paused) { [System.Convert]::ToBoolean($incoming.paused) } else { $false }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Write-VideoPaused $p)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/overlay-layers' -or $path -eq '/overlay/overlay-layers')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-OverlayLayersJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/overlay-layers' -or $path -eq '/overlay/overlay-layers')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Write-OverlayLayersJson $incoming)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/image-overlays' -or $path -eq '/overlay/image-overlays')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-ImageOverlaysJson)
      continue
    }

    if ($method -eq 'GET' -and $path -eq '/audio-output-device') {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Get-AudioOutputJson)
      continue
    }

    if ($method -eq 'POST' -and $path -eq '/audio-output-device/discover') {
      if (($remoteIp -replace '^::ffff:', '') -notin @('127.0.0.1', '::1') -or
          $headers['origin'] -notmatch ('^http://(127\.0\.0\.1|localhost|\[::1\]):' + $Port + '$')) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"error":"local FreakShow settings required"}'
        continue
      }
      $now = Get-NowMilliseconds
      if ($now -ge $script:AudioDiscoveryUntil) {
        $script:AudioDiscoveryRequest = [Guid]::NewGuid().ToString('N')
        $script:AudioDiscoveryUntil = $now + 20000
      }
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Get-AudioOutputJson)
      continue
    }

    if ($method -eq 'POST' -and $path -eq '/audio-output-device') {
      try {
        if ($contentLength -lt 1 -or $contentLength -gt 2048) { throw 'invalid request size' }
        $body = Read-RequestBody -Reader $reader -Length $contentLength
        $incoming = $body | ConvertFrom-Json -ErrorAction Stop
        $id = $incoming.deviceId
        if ($id -isnot [string] -or $id.Length -gt 256) { throw 'invalid device ID' }
        if ($id -and (-not $script:AudioOutputStatus -or
            (Get-NowMilliseconds) - $script:AudioOutputStatus.updatedAt -gt 10000 -or
            $id -notin $script:AudioOutputStatus.devices.id)) {
          Write-HttpResponse -Stream $stream -StatusCode 409 -Reason 'Conflict' -Body '{"ok":false,"error":"audio device unavailable"}'
          continue
        }
        $pending = "$AudioOutputPath.tmp"
        @{ deviceId = $id } | ConvertTo-Json -Compress | Set-Content -LiteralPath $pending -Encoding UTF8 -ErrorAction Stop
        Move-Item -LiteralPath $pending -Destination $AudioOutputPath -Force -ErrorAction Stop
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Get-AudioOutputJson)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"audio output could not be saved"}'
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/autostart' -or $path -eq '/overlay/autostart')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Build-AutostartJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/heartbeat' -or $path -eq '/overlay/heartbeat')) {
      $hbBody = if ($contentLength -gt 0) { Read-RequestBody -Reader $reader -Length $contentLength } else { '' }
      $OverlayBeatLast = Get-NowMilliseconds
      $OverlaySeen = $true
      # SB-Verbindungsstatus des Host-Overlays merken (fuer /host-status auf jedem PC).
      try {
        $hb = if ([string]::IsNullOrWhiteSpace($hbBody)) { $null } else { $hbBody | ConvertFrom-Json -ErrorAction Stop }
        if ($hb -and ($remoteIp -replace '^::ffff:', '') -in @('127.0.0.1', '::1')) { Update-AudioOutputStatus $hb.audioOutput }
        if ($null -ne $hb -and $hb.sbConnected -is [bool]) { Update-ProgramConnectionStatus $hb.sbConnected $OverlayBeatLast }
        if ($null -ne $hb -and $null -ne $hb.viewportWidth) {
          $vw = 0
          if ([int]::TryParse(([string]$hb.viewportWidth), [ref]$vw) -and $vw -ge 100 -and $vw -le 20000) { $OverlayViewportWidth = $vw }
        }
        if ($null -ne $hb -and $null -ne $hb.viewportHeight) {
          $vh = 0
          if ([int]::TryParse(([string]$hb.viewportHeight), [ref]$vh) -and $vh -ge 100 -and $vh -le 20000) { $OverlayViewportHeight = $vh }
        }
        if ($null -ne $hb -and $null -ne $hb.devicePixelRatio) {
          $dpr = 0.0
          if ([double]::TryParse(([string]$hb.devicePixelRatio), [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$dpr) -and $dpr -ge 0.5 -and $dpr -le 8.0) { $OverlayDevicePixelRatio = $dpr }
        }
      } catch {}
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body '{"ok":true}'
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/host-status' -or $path -eq '/overlay/host-status')) {
      $nowMs = Get-NowMilliseconds
      $age = if ($OverlaySbAt -gt 0) { [int64]($nowMs - $OverlaySbAt) } else { -1 }
      $fresh = ($OverlaySbAt -gt 0 -and $age -ge 0 -and $age -lt $HeartbeatTimeoutMs)   # Overlay meldet sich noch?
      $conn = ($fresh -and $OverlaySbConnected)
      if(-not $fresh -and $OverlaySbConnected -and $OverlaySbLastConnectedAt){$OverlaySbLastError='Overlay heartbeat timed out'}
      $dprJson = $OverlayDevicePixelRatio.ToString([Globalization.CultureInfo]::InvariantCulture)
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ('{"ok":true,"overlayRunning":' + $(if ($fresh) { 'true' } else { 'false' }) + ',"sbConnected":' + $(if ($conn) { 'true' } else { 'false' }) + ',"lastConnectedAt":"' + (Escape-JsonString $OverlaySbLastConnectedAt) + '","lastError":"' + (Escape-JsonString $OverlaySbLastError) + '","ageMs":' + $age + ',"viewportWidth":' + $OverlayViewportWidth + ',"viewportHeight":' + $OverlayViewportHeight + ',"devicePixelRatio":' + $dprJson + '}')
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/allowed-ips' -or $path -eq '/overlay/allowed-ips')) {
      $list = Read-AllowedIps
      $parts = @(); foreach ($i in @($list)) { $parts += ('"' + (Escape-JsonString ([string]$i)) + '"') }
      $cip = ''; try { $cip = ($remoteIp -replace '^::ffff:', '') } catch {}
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ('{"ok":true,"ips":[' + ($parts -join ',') + '],"clientIp":"' + (Escape-JsonString $cip) + '"}')
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/allowed-ips' -or $path -eq '/overlay/allowed-ips')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        $clean = @()
        if ($null -ne $incoming -and $null -ne $incoming.ips) {
          foreach ($i in @($incoming.ips)) {
            $s = (([string]$i).Trim() -replace '^::ffff:', '')
            if ($s -match '^[0-9A-Fa-f:.]{3,45}$' -and ($clean -notcontains $s)) { $clean += $s }
          }
        }
        $partsF = @(); foreach ($i in $clean) { $partsF += ('"' + (Escape-JsonString $i) + '"') }
        $json = '{"ips":[' + ($partsF -join ',') + ']}'
        $dir = Split-Path -Parent $AllowedIpsPath
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Set-Content -LiteralPath $AllowedIpsPath -Value $json -Encoding UTF8
        $script:AllowedIpsMt = -1   # Cache beim naechsten Read neu laden
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ('{"ok":true,"ips":[' + ($partsF -join ',') + ']}')
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/autostart' -or $path -eq '/overlay/autostart')) {
      if (-not (Test-LocalOrigin -Headers $headers)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"forbidden origin"}'
        continue
      }
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        $en = ($null -ne $incoming -and $incoming.enabled -eq $true)
        $changed = Set-AutostartState -Enabled $en
        if ($changed) { Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Build-AutostartJson) }
        else { Write-HttpResponse -Stream $stream -StatusCode 500 -Reason 'Internal Server Error' -Body '{"ok":false,"error":"autostart update failed"}' }
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/monitors' -or $path -eq '/overlay/monitors')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Get-MonitorsJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/screen-capture' -or $path -eq '/overlay/screen-capture')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        $captureBytes = Get-ScreenCaptureBytes $incoming
        Write-BytesResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Bytes $captureBytes -ContentType 'image/png'
      } catch {
        $message = ([string]$_.Exception.Message).Replace('\\', '\\\\').Replace('"', '\"').Replace("`r", ' ').Replace("`n", ' ')
        Write-HttpResponse -Stream $stream -StatusCode 500 -Reason 'Internal Server Error' -Body ('{"ok":false,"error":"' + $message + '"}')
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/overlay-monitor' -or $path -eq '/overlay/overlay-monitor')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-OverlayMonitorJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/overlay-monitor' -or $path -eq '/overlay/overlay-monitor')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Write-OverlayMonitorJson $incoming)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/pause-hotkey' -or $path -eq '/overlay/pause-hotkey')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-PauseHotkeyJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/pause-hotkey' -or $path -eq '/overlay/pause-hotkey')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Write-PauseHotkeyJson $incoming)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/ui-state' -or $path -eq '/overlay/ui-state')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-UiStateJson)
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/ui-private-state' -or $path -eq '/overlay/ui-private-state')) {
      if (-not (Test-ControlToken -Headers $headers)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"forbidden"}'
        continue
      }
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-PrivateUiStateJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/ui-state' -or $path -eq '/overlay/ui-state')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      # Delta-Merge {"set":{...},"del":[...]} statt Ersetzen -> mehrere Tabs ueberschreiben sich nicht.
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Merge-UiStateJson $body)
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/game-controls' -or $path -eq '/overlay/game-controls')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-GameControlsJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/game-controls' -or $path -eq '/overlay/game-controls')) {
      if (-not (Test-ControlToken -Headers $headers)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"forbidden"}'
        continue
      }
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Write-GameControlsJson $incoming)
      } catch {
        $message = ([string]$_.Exception.Message).Replace('\', '\\').Replace('"', '\"').Replace("`r", ' ').Replace("`n", ' ')
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body ('{"ok":false,"error":"' + $message + '"}')
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/game-control/processes' -or $path -eq '/overlay/game-control/processes')) {
      if (-not (Test-ControlToken -Headers $headers)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"forbidden"}'
        continue
      }
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Get-GameControlProcessesJson)
      continue
    }

    # Das echte Overlay empfaengt General.Custom von Streamer.bot und reicht nur
    # gespeicherte Trigger lokal an die AHK-Engine weiter. Der Endpunkt ist bewusst
    # ausschliesslich fuer die Loopback-WebView2-Instanz zugaenglich; externe
    # Browser/PCs koennen dadurch keine Tastendruecke starten.
    if ($method -eq 'POST' -and $path -eq '/game-control/runtime-trigger') {
      if (-not (Test-GameControlRuntimeRequest -Headers $headers -RemoteIp $remoteIp)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"runtime only"}'
        continue
      }
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Invoke-GameControlsByTrigger $incoming)
      } catch {
        $message = ([string]$_.Exception.Message).Replace('\', '\\').Replace('"', '\"').Replace("`r", ' ').Replace("`n", ' ')
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body ('{"ok":false,"error":"' + $message + '"}')
      }
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/game-control/run' -or $path -eq '/overlay/game-control/run')) {
      if (-not (Test-ControlToken -Headers $headers)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"forbidden"}'
        continue
      }
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Invoke-GameControl $incoming)
      } catch {
        $message = ([string]$_.Exception.Message).Replace('\', '\\').Replace('"', '\"').Replace("`r", ' ').Replace("`n", ' ')
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body ('{"ok":false,"error":"' + $message + '"}')
      }
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/game-control/stop' -or $path -eq '/overlay/game-control/stop')) {
      if (-not (Test-ControlToken -Headers $headers)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"forbidden"}'
        continue
      }
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Stop-GameControl $incoming)
      } catch {
        $message = ([string]$_.Exception.Message).Replace('\', '\\').Replace('"', '\"').Replace("`r", ' ').Replace("`n", ' ')
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body ('{"ok":false,"error":"' + $message + '"}')
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/websocket-config' -or $path -eq '/overlay/websocket-config')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-WebSocketConfigJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/websocket-config' -or $path -eq '/overlay/websocket-config')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Write-WebSocketConfigJson $incoming)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/backgrounds' -or $path -eq '/overlay/backgrounds')) {
      $bgGroup = ''
      $qm = $rawUrl.IndexOf('?')
      if ($qm -ge 0) {
        foreach ($kv in $rawUrl.Substring($qm + 1).Split('&')) {
          $pair = $kv.Split('=', 2)
          if ($pair.Length -eq 2 -and $pair[0] -eq 'group') { try { $bgGroup = [System.Uri]::UnescapeDataString($pair[1]) } catch { $bgGroup = $pair[1] } }
        }
      }
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-BackgroundsJson $bgGroup)
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/excluded-apps' -or $path -eq '/overlay/excluded-apps')) {
      # Heissester Endpunkt (Overlay pollt alle 150ms; kostet Get-Process + Datei-Lesen).
      # Ergebnis ~120ms cachen: entlastet die einfaedige Bridge, bleibt praktisch Echtzeit.
      $exclNow = Get-NowMilliseconds
      if (($null -eq $script:ExclCacheAt) -or (($exclNow - $script:ExclCacheAt) -gt 120)) {
        $script:ExclCacheJson = Build-ExcludedAppsJson
        $script:ExclCacheAt = $exclNow
      }
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body $script:ExclCacheJson
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/excluded-apps' -or $path -eq '/overlay/excluded-apps')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        $script:ExclCacheAt = $null   # Cache verwerfen -> Aenderung wirkt sofort
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Write-ExcludedApps $incoming)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/cheatsheet' -or $path -eq '/overlay/cheatsheet')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-CheatsheetJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/cheatsheet' -or $path -eq '/overlay/cheatsheet')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Write-CheatsheetJson $incoming)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/running-processes' -or $path -eq '/overlay/running-processes')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Get-RunningProcessesJson)
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/overlay-instance' -or $path -eq '/overlay/overlay-instance')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ('{"ok":true,"id":"' + (Escape-JsonString $script:OverlayInstanceId) + '"}')
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/overlay-instance' -or $path -eq '/overlay/overlay-instance')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        $newId = if ($null -ne $incoming -and $null -ne $incoming.id) { ([string]$incoming.id).Trim() } else { '' }
        if ($newId) { $script:OverlayInstanceId = $newId }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ('{"ok":true,"id":"' + (Escape-JsonString $script:OverlayInstanceId) + '"}')
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/image-overlays' -or $path -eq '/overlay/image-overlays')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
        continue
      }
      try {
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Write-ImageOverlaysJson $incoming)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 500 -Reason 'Internal Server Error' -Body '{"ok":false,"error":"image settings could not be saved"}'
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/emote-rain-users' -or $path -eq '/overlay/emote-rain-users')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-EmoteRainUsersJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/emote-rain-users' -or $path -eq '/overlay/emote-rain-users')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Write-EmoteRainUsersJson $incoming)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/organize-groups' -or $path -eq '/overlay/organize-groups')) {
      if (-not (Test-ControlToken -Headers $headers)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"forbidden"}'
        continue
      }
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Invoke-GroupOrganizer $incoming)
      } catch {
        $message = ([string]$_.Exception.Message).Replace('\', '\\').Replace('"', '\"').Replace("`r", ' ').Replace("`n", ' ')
        Write-HttpResponse -Stream $stream -StatusCode 500 -Reason 'Internal Server Error' -Body ('{"ok":false,"error":"' + $message + '"}')
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/trigger-video' -or $path -eq '/overlay/trigger-video')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ($videoTrigger | ConvertTo-Json -Compress)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/trigger-video' -or $path -eq '/overlay/trigger-video')) {
      if (-not (Test-ControlToken -Headers $headers)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"forbidden"}'
        continue
      }
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        $triggerId = if ($null -ne $incoming) { [string]$incoming.id } else { '' }
        $nextToken = [int64]$videoTrigger.token + 1
        $videoTrigger = [ordered]@{
          ok = $true
          id = $triggerId
          token = $nextToken
          updatedAt = Get-NowMilliseconds
        }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ($videoTrigger | ConvertTo-Json -Compress)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/emote-rain-test' -or $path -eq '/overlay/emote-rain-test')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ($emoteRainTest | ConvertTo-Json -Compress)
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/output-sound-test' -or $path -eq '/overlay/output-sound-test')) {
      # bootId mitgeben: daran erkennt die Ausgabeseite einen Neustart.
      $soundState = [ordered]@{
        ok = $true
        token = $outputSoundTest.token
        updatedAt = $outputSoundTest.updatedAt
        bootId = $BridgeBootId
      }
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ($soundState | ConvertTo-Json -Compress)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/output-sound-test' -or $path -eq '/overlay/output-sound-test')) {
      $outputSoundTest = [ordered]@{
        ok = $true
        token = ([int64]$outputSoundTest.token + 1)
        updatedAt = Get-NowMilliseconds
      }
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ($outputSoundTest | ConvertTo-Json -Compress)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/emote-rain-test' -or $path -eq '/overlay/emote-rain-test')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        $testName = if ($null -ne $incoming) { [string]$incoming.name } else { '' }
        $emoteRainTest = [ordered]@{ ok = $true; name = $testName; token = ([int64]$emoteRainTest.token + 1); updatedAt = Get-NowMilliseconds }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ($emoteRainTest | ConvertTo-Json -Compress)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/external-links' -or $path -eq '/overlay/external-links')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Write-ExternalLinksJson $incoming)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/external-links/runtime' -or $path -eq '/overlay/external-links/runtime')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        $runtimeItems = @()
        foreach ($runtimeItem in @($incoming.items)) {
          $runtimeId = [string]$runtimeItem.id
          if ([string]::IsNullOrWhiteSpace($runtimeId)) { continue }
          $runtimeItems += [ordered]@{
            id = $runtimeId
            visible = [bool]$runtimeItem.visible
            triggered = [bool]$runtimeItem.triggered
            # Meldung des Overlay-Dokuments: Hintergrund wurde dort wirklich entfernt.
            backgroundRemoved = [bool]$runtimeItem.backgroundRemoved
            # Kurzer Befund aus dem Overlay-Dokument (Farbschema, Flaechen) zur
            # Zuordnung gemeldeter Rest-Hintergruende.
            backgroundSurvey = if ($null -ne $runtimeItem.backgroundSurvey) {
              $s = [string]$runtimeItem.backgroundSurvey
              if ($s.Length -gt 200) { $s.Substring(0, 200) } else { $s }
            } else { '' }
          }
        }
        $externalLinksRuntime = [ordered]@{
          ok = $true
          items = $runtimeItems
          updatedAt = Get-NowMilliseconds
        }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ($externalLinksRuntime | ConvertTo-Json -Depth 5 -Compress)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'POST' -and $path -eq '/position-preview-ack') {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        $positionPreviewAck = [ordered]@{
          ok = $true
          seen = $true
          frames = Clamp-Int -Value $incoming.frames -Fallback 0 -Min 0 -Max 100
          scriptVersion = [string]$incoming.scriptVersion
          width = Clamp-Int -Value $incoming.width -Fallback 0 -Min 0 -Max 20000
          height = Clamp-Int -Value $incoming.height -Fallback 0 -Min 0 -Max 20000
          updatedAt = Get-NowMilliseconds
        }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body ($positionPreviewAck | ConvertTo-Json -Depth 4 -Compress)
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'GET' -and $path -eq '/overlay/status') {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Get-OverlayStatusJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/overlay/start' -or $path -eq '/overlay/stop')) {
      if (-not (Test-ControlToken -Headers $headers)) {
        Write-HttpResponse -Stream $stream -StatusCode 403 -Reason 'Forbidden' -Body '{"ok":false,"error":"forbidden"}'
        continue
      }
      try {
        $overlayStatus = if ($path -eq '/overlay/start') { Start-OverlayProcess } else { Stop-OverlayProcess }
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body $overlayStatus
      } catch {
        $message = ([string]$_.Exception.Message).Replace('\', '\\').Replace('"', '\"').Replace("`r", ' ').Replace("`n", ' ')
        Write-HttpResponse -Stream $stream -StatusCode 500 -Reason 'Internal Server Error' -Body ('{"ok":false,"error":"' + $message + '"}')
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/settings' -or $path -eq '/emote-rain-settings' -or $path -eq '/emote-rain-settings.json')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-SettingsJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/settings' -or $path -eq '/emote-rain-settings' -or $path -eq '/emote-rain-settings.json')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        $json = Write-SettingsJson $incoming
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body $json
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    if ($method -eq 'GET' -and ($path -eq '/position-preview' -or $path -eq '/overlay/position-preview')) {
      Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body (Read-PositionPreviewJson)
      continue
    }

    if ($method -eq 'POST' -and ($path -eq '/position-preview' -or $path -eq '/overlay/position-preview')) {
      $body = Read-RequestBody -Reader $reader -Length $contentLength
      try {
        $incoming = if ([string]::IsNullOrWhiteSpace($body)) { $null } else { $body | ConvertFrom-Json -ErrorAction Stop }
        $json = Write-PositionPreviewJson $incoming
        Write-HttpResponse -Stream $stream -StatusCode 200 -Reason 'OK' -Body $json
      } catch {
        Write-HttpResponse -Stream $stream -StatusCode 400 -Reason 'Bad Request' -Body '{"ok":false,"error":"invalid json"}'
      }
      continue
    }

    Write-HttpResponse -Stream $stream -StatusCode 404 -Reason 'Not Found' -Body '{"ok":false,"error":"not found"}'
  } catch {
    if ($client -and $client.Connected) {
      try {
        Write-HttpResponse -Stream $client.GetStream() -StatusCode 500 -Reason 'Internal Server Error' -Body '{"ok":false}'
      } catch {}
    }
  } finally {
    if ($client) { $client.Close() }
  }
}
if ($script:ObsConnection) { $script:ObsConnection.Dispose() }
