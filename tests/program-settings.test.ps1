$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$source = Get-Content -LiteralPath (Join-Path $root 'EmbeddedBridge.ps1') -Raw
$tokens=$null; $errors=$null
$ast=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$tokens,[ref]$errors)
function Check($condition,$message) { if(-not $condition){throw $message} }
function Reject($action,$message) { $rejected=$false; try { & $action } catch { $rejected=$true }; Check $rejected $message }
$functions=@('Get-ProgramSettingsPath','Assert-ProgramObject','ConvertTo-ProgramNumber','ConvertTo-ProgramBoolean','Normalize-ProgramSettings','Read-ProgramSettings','Get-ProgramInstallationRoot','Assert-ProgramWritePath','Assert-ProgramMediaDirectory','Write-ProgramFilesTransaction','Save-ProgramSettings','Normalize-ProgramBackupFiles','Get-ProgramBackup','Restore-ProgramBackup','Test-ProgramContentRootChanged','Set-ProgramContentRoot','Get-PendingContentRoot','Test-ObsRequestOrigin','Test-ProgramControlRequest','Initialize-ProgramOutput','Read-OverlayOutputEnabled','ConvertTo-SafeDouble','Clamp-Int','Build-ImageOverlayJson','Normalize-VideoOverlayItem','Escape-JsonString','Update-ProgramConnectionStatus')
foreach($name in $functions) {
  $fn=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
  Check ($null -ne $fn) ('Missing behavior: '+$name)
  . ([scriptblock]::Create($fn.Extent.Text))
}
$Port=18081
function Get-LocalMachineIps {return @('192.0.2.10')}
$fixture=Join-Path 'G:/ki/temp' ('freakshow-program-test-'+[Guid]::NewGuid().ToString('N'))
$UiStatePath=Join-Path $fixture 'data/config/ui-state.json'
$ContentRoot=Join-Path $fixture 'Content'
$OverlayOutputPath=Join-Path $fixture 'data/state/overlay-output.json'
$script:OutputAreasPath=Join-Path $fixture 'data/config/output-areas.json'
$OverlayLayersPath=Join-Path $fixture 'data/config/overlay-layers.json'
$SettingsPath=Join-Path $fixture 'data/config/emote-rain-settings.json'
$VideoOverlaysPath=Join-Path $fixture 'data/config/video-overlay-settings.json'
$ImageOverlaysPath=Join-Path $fixture 'data/config/image-overlays.json'
$script:OutputAreaNames=@('videos','images','notes','overlays','carpet')
$OverlayLayerKeys=@('videos','images','notes')
function Read-OverlayLayersJson { return '{"order":["videos","images","notes"]}' }
function Read-OutputAreasJson { return '{"areas":{"videos":{"local":true,"output":false}}}' }
function Write-OverlayOutputEnabled($Enabled) { $script:writtenOutput=$Enabled }
function Get-NowMilliseconds { return [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }
try {
  [void][IO.Directory]::CreateDirectory((Split-Path -Parent $UiStatePath))
  [void][IO.Directory]::CreateDirectory($ContentRoot)
  [IO.File]::WriteAllText($UiStatePath,'{"secret":"sentinel-private","kappi.twitch.token":"excluded-secret","kappi.ui.theme":"dark","kappi.ui.font":"system"}')
  [IO.File]::WriteAllText($VideoOverlaysPath,'{"items":[{"id":"video-a","videoPath":"media/videos/a.mp4","volume":42,"password":"excluded-secret"}]}')
  [IO.File]::WriteAllText($ImageOverlaysPath,'{"images":[{"id":"image-a","path":"images/a.png","durationSeconds":7}]}')
  [IO.File]::WriteAllText($SettingsPath,'{"enabled":true,"sizeLevel":8,"speedLevel":3}')
  $settings=Read-ProgramSettings
  Check ($settings.startup.outputMode -eq 'last' -and $settings.audio.volume -eq 100 -and $settings.defaults.video.width -eq 0) 'Missing compatible defaults'
  Reject { Normalize-ProgramSettings ('{"audio":{"volume":101}}' | ConvertFrom-Json) } 'Out-of-range volume accepted'
  Reject { Normalize-ProgramSettings ('{"audio":{"muted":"false"}}' | ConvertFrom-Json) } 'String boolean accepted'
  Reject { Normalize-ProgramSettings ('{"startup":{"outputMode":"bad"}}' | ConvertFrom-Json) } 'Unknown startup mode accepted'
  Reject { Normalize-ProgramSettings ('{"secret":"bad"}' | ConvertFrom-Json) } 'Unknown/credential properties accepted'
  $settings=Save-ProgramSettings ('{"startup":{"outputMode":"off","delaySeconds":300},"audio":{"volume":37,"muted":true}}' | ConvertFrom-Json)
  Check ((Read-ProgramSettings).audio.volume -eq 37) 'Settings not persisted'
  Save-ProgramSettings ('{"defaults":{"video":{"duration":8}}}' | ConvertFrom-Json) | Out-Null
  Check ((Read-ProgramSettings).audio.volume -eq 37 -and (Read-ProgramSettings).defaults.video.duration -eq 8) 'Partial settings lost another section'
  $backup=Get-ProgramBackup
  Check (($backup | ConvertTo-Json -Depth 20) -notmatch 'sentinel-private|excluded-secret|ContentRoot|content-root|ui-state|password') 'Backup leaked excluded data'
  Check ($backup.files.'video-overlay-settings.json'.items[0].volume -eq 42 -and $backup.files.'image-overlays.json'.images[0].durationSeconds -eq 7) 'Media preferences missing'
  $before=[IO.File]::ReadAllText((Get-ProgramSettingsPath))
  $bad=$backup | ConvertTo-Json -Depth 20 | ConvertFrom-Json
  $bad.files | Add-Member NoteProperty '../ui-private-state.dat' 'bad'
  Reject { Restore-ProgramBackup $bad } 'Traversal entry accepted'
  Check ([IO.File]::ReadAllText((Get-ProgramSettingsPath)) -eq $before) 'Rejected restore mutated settings'
  $bad=$backup | ConvertTo-Json -Depth 30 | ConvertFrom-Json
  $bad.files.'video-overlay-settings.json'.items[0].videoPath='C:\private\outside.mp4'
  Reject { Restore-ProgramBackup $bad } 'Absolute media path accepted'
  $bad=$backup | ConvertTo-Json -Depth 20 | ConvertFrom-Json
  $bad.files.'program-settings.json'.audio.volume=-1
  Reject { Restore-ProgramBackup $bad } 'Invalid backup value accepted'
  Restore-ProgramBackup $backup | Out-Null
  Check ((Read-ProgramSettings).audio.volume -eq 37) 'Backup roundtrip failed'
  Check (([IO.File]::ReadAllText($UiStatePath)|ConvertFrom-Json).'kappi.twitch.token' -eq 'excluded-secret') 'Restore changed excluded credentials'
  $a=Join-Path $fixture 'data/config/a.json';$b=Join-Path $fixture 'data/config/b.json'
  [IO.File]::WriteAllText($a,'old-a');[IO.File]::WriteAllText($b,'old-b')
  $lock=[IO.File]::Open($b,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
  try { Reject { Write-ProgramFilesTransaction ([ordered]@{$a='new-a';$b='new-b'}) } 'Locked transaction should fail' } finally {$lock.Dispose()}
  Check ([IO.File]::ReadAllText($a) -eq 'old-a' -and [IO.File]::ReadAllText($b) -eq 'old-b') 'Partial restore not rolled back'
  $next=Join-Path $fixture 'NextContent';[void][IO.Directory]::CreateDirectory($next)
  [IO.File]::WriteAllText((Join-Path $ContentRoot 'keep.txt'),'keep')
  $result=Set-ProgramContentRoot $next
  Check ($result.requiresRestart -and (Get-PendingContentRoot) -eq $next -and [IO.File]::Exists((Join-Path $ContentRoot 'keep.txt'))) 'Staging root moved files or failed'
  Reject { Set-ProgramContentRoot '../relative' } 'Relative media root accepted'
  Reject { Set-ProgramContentRoot '\\server\share' } 'Remote media root accepted'
  Reject { Set-ProgramContentRoot $fixture } 'Parent folder exposing configuration accepted'
  Reject { Set-ProgramContentRoot (Split-Path -Parent $UiStatePath) } 'Private config as media root accepted'
  Check (Test-ProgramControlRequest @{ 'x-kappi-token'='ok';host='127.0.0.1:18081';origin='http://127.0.0.1:18081' } '127.0.0.1' 'ok') 'Trusted request rejected'
  Check (-not (Test-ProgramControlRequest @{ 'x-kappi-token'='ok';origin='https://evil.invalid' } '127.0.0.1' 'ok')) 'Foreign origin accepted'
  Check (-not (Test-ProgramControlRequest @{ 'x-kappi-token'='ok' } '192.168.1.5' 'ok')) 'Missing Host accepted'
  $Port=18181
  Check (Test-ProgramControlRequest @{ 'x-kappi-token'='ok';host='127.0.0.1:18181';origin='http://127.0.0.1:18181' } '127.0.0.1' 'ok') 'Configured Origin port rejected'
  Check (-not (Test-ProgramControlRequest @{ 'x-kappi-token'='ok';host='127.0.0.1:18081';origin='http://127.0.0.1:18081' } '127.0.0.1' 'ok')) 'Foreign Origin port accepted'
  Check (-not (Test-ProgramControlRequest @{ 'x-kappi-token'='wrong';host='127.0.0.1:18181';origin='http://127.0.0.1:18181' } '127.0.0.1' 'ok')) 'Configured port bypassed token validation'
  $Port=18081
  $AutostartLaunch=$true
  Initialize-ProgramOutput
  Check ($script:writtenOutput -eq $false -and $script:ProgramOutputUntil -gt (Get-NowMilliseconds)) 'Startup mode/delay not applied'
  Check (-not (Read-OverlayOutputEnabled)) 'Delayed startup output was visible'
  $AutostartLaunch=$false;Initialize-ProgramOutput
  Check ($script:ProgramOutputUntil -eq 0) 'Manual launch was delayed'
  Save-ProgramSettings ('{"startup":{"outputMode":"last"}}'|ConvertFrom-Json)|Out-Null
  [void][IO.Directory]::CreateDirectory((Split-Path -Parent $OverlayOutputPath))
  [IO.File]::WriteAllText($OverlayOutputPath,'{"enabled":true}')
  $AutostartLaunch=$true;Initialize-ProgramOutput
  Check (-not (Read-OverlayOutputEnabled)) 'Remembered on-state bypassed startup delay'
  [IO.File]::SetLastWriteTimeUtc($OverlayOutputPath,[DateTime]::UtcNow.AddSeconds(1))
  Check (Read-OverlayOutputEnabled) 'Deliberate output activation did not override startup delay'
  $routeStart=$source.IndexOf('    # Program settings API:')
  $routeEnd=$source.IndexOf('    # End program settings API.',$routeStart)
  $route=[scriptblock]::Create('do {'+$source.Substring($routeStart,$routeEnd-$routeStart)+'} while ($false)')
  function Read-RequestBody { param($Reader,$Length) return $script:requestBody }
  function Write-HttpResponse { param($Stream,$StatusCode,$Reason,$Body) $script:responseCode=$StatusCode;$script:responseBody=$Body }
  $method='POST';$path='/config-restore';$headers=@{'x-kappi-token'='ok';host='127.0.0.1:18081';origin='http://127.0.0.1:18081'};$ControlToken='ok';$remoteIp='192.168.1.5';$contentLength=1
  $script:requestBody=$backup|ConvertTo-Json -Depth 30 -Compress
  & $route
  Check ($responseCode -eq 200) 'Restore route rejected approved LAN client'
  $remoteIp='127.0.0.1';$path='/program-settings';$script:requestBody='{"audio":{"volume":24}}'
  & $route
  Check ($responseCode -eq 200 -and ($responseBody|ConvertFrom-Json).audio.volume -eq 24) 'Program POST route failed'
  $method='GET';$path='/program-settings'
  & $route
  Check (($responseBody|ConvertFrom-Json).startup.outputMode -eq $backup.files.'program-settings.json'.startup.outputMode) 'GET lost existing section'
  $method='POST';$path='/program-update-check';$EmbeddedHost=$true;$script:requestBody='{}'
  & $route
  Check ($responseCode -eq 200 -and ($responseBody|ConvertFrom-Json).queued -eq $true) 'Update check was not queued'
  $script:OverlaySbConnected=$false;$script:OverlaySbLastConnectedAt='';$script:OverlaySbLastError=''
  Update-ProgramConnectionStatus $false (Get-NowMilliseconds)
  Check ($script:OverlaySbLastConnectedAt -eq '' -and $script:OverlaySbLastError -eq '') 'Initial connection state invented an error'
  Update-ProgramConnectionStatus $true (Get-NowMilliseconds)
  Check ($script:OverlaySbLastConnectedAt -match '^\d{4}-.*Z$') 'Last successful connection timestamp missing'
  Update-ProgramConnectionStatus $false (Get-NowMilliseconds)
  Check ($script:OverlaySbLastError -eq 'Streamer.bot connection lost') 'Connection loss did not record generic error'
  Write-Host 'PASS program settings validation, backup, transactional rollback, media staging, trust, startup'
} finally {
  $full=[IO.Path]::GetFullPath($fixture)
  if($full.StartsWith([IO.Path]::GetFullPath('G:/ki/temp')+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $full)) { Remove-Item -LiteralPath $full -Recurse -Force }
}
