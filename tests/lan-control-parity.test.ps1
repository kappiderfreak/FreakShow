$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$source=[IO.File]::ReadAllText((Join-Path $root 'EmbeddedBridge.ps1'))
$ast=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$null,[ref]$null)
foreach($name in @('Test-ProgramControlRequest','Test-ObsRequestOrigin','Test-ControlToken')){
 $fn=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
 . ([scriptblock]::Create($fn.Extent.Text))
}
function Check($condition,$message){if(-not $condition){throw $message}}
function Get-LocalMachineIps {return @('192.0.2.10')}
$Port=18081;$ControlToken='qa-token'
foreach($hostName in @('127.0.0.1','localhost','192.0.2.10')){
 $h=@{host=($hostName+':18081');origin=('http://'+$hostName+':18081');'x-kappi-token'='qa-token'}
 Check (Test-ProgramControlRequest $h '192.0.2.20' $ControlToken) ('Trusted control request rejected: '+$hostName)
 foreach($bad in @(@{host=($hostName+':18081');origin='https://evil.invalid';'x-kappi-token'='qa-token'},@{host=($hostName+':18081');origin=('http://'+$hostName+':18081');'x-kappi-token'='wrong'},@{host='evil.invalid:18081';origin='http://evil.invalid:18081';'x-kappi-token'='qa-token'})){
  Check (-not (Test-ProgramControlRequest $bad '192.0.2.20' $ControlToken)) 'Untrusted settings request accepted'
 }
}
# Run the real discovery route without touching devices or the user's configuration.
$start=$source.IndexOf("    if (`$method -eq 'POST' -and `$path -eq '/audio-output-device/discover')")
$end=$source.IndexOf("    if (`$method -eq 'POST' -and `$path -eq '/audio-output-device')",$start+1)
$route=[scriptblock]::Create('do {'+$source.Substring($start,$end-$start)+'} while ($false)')
function Get-NowMilliseconds {return 100}
function Get-AudioOutputJson {return '{"ok":true}'}
function Write-HttpResponse {param($Stream,$StatusCode,$Reason,$Body) $script:code=$StatusCode}
$path='/audio-output-device/discover';$method='POST';$script:AudioDiscoveryUntil=0
foreach($hostName in @('127.0.0.1','192.0.2.10')){
 $headers=@{host=($hostName+':18081');origin=('http://'+$hostName+':18081');'x-kappi-token'='qa-token'};$remoteIp='192.0.2.20'
 & $route;Check ($code -eq 200) ('Audio discovery rejected: '+$hostName)
 $headers['x-kappi-token']='wrong';& $route;Check ($code -eq 403) 'Discovery accepted wrong token'
}
Write-Host 'LAN/loopback trusted controls and discovery: OK'
# Exercise every administrative route with both page origins. All side effects use fixtures/spies.
$start=$source.IndexOf('    # Program settings API:');$end=$source.IndexOf('    # End program settings API.',$start)
$programRoute=[scriptblock]::Create('do {'+$source.Substring($start,$end-$start)+'} while ($false)')
$OverlayExePath=Join-Path $env:TEMP 'FreakShow.exe';$ContentRoot=$env:TEMP;$OverlayOutputPath=Join-Path $env:TEMP 'output.json';$ProgramVersion='qa';$EmbeddedHost=$true
function Read-ProgramSettings {return @{ok=$true;action='read'}}
function Get-PendingContentRoot {return ''}
function Test-ProgramContentRootChanged {return $false}
function Get-ProgramBackup {return @{ok=$true;action='backup'}}
function Save-ProgramSettings {param($Value) return @{ok=$true;action='save'}}
function Set-ProgramContentRoot {param($Path) return @{ok=$true;action='root'}}
function Restore-ProgramBackup {param($Value) return @{ok=$true;action='restore'}}
function Assert-ProgramObject {}
function Read-RequestBody {param($Reader,$Length) return $script:requestBody}
function Start-Process {param($FilePath,$ArgumentList,$WindowStyle) $script:folderOpened=$true}
function Write-ProgramFilesTransaction {param($Files) $script:updateRequested=$true}
$cases=@(
 @('GET','/program-settings','{}'),@('GET','/program-info','{}'),@('GET','/config-backup','{}'),
 @('POST','/program-settings','{}'),@('POST','/content-root','{"path":"fixture"}'),@('POST','/config-restore','{}'),
 @('POST','/program-folder','{"kind":"content"}'),@('POST','/program-update-check','{}')
)
foreach($hostName in @('127.0.0.1','192.0.2.10')){
 $headers=@{host=($hostName+':18081');origin=('http://'+$hostName+':18081');'x-kappi-token'='qa-token'};$remoteIp='192.0.2.20';$contentLength=2
 foreach($case in $cases){$method,$path,$script:requestBody=$case;& $programRoute;Check ($code -eq 200) ('Route parity failed: '+$hostName+' '+$path)}
 Check ($folderOpened -and $updateRequested) 'Folder/update dispatch not reached'
 $headers.origin='https://evil.invalid'
 foreach($case in $cases|Where-Object {$_[1] -ne '/program-settings' -or $_[0] -ne 'GET'}){$method,$path,$script:requestBody=$case;& $programRoute;Check ($code -eq 403) ('Foreign-origin access accepted: '+$path)}
}
Write-Host 'All program settings routes: LAN/loopback parity and foreign-origin rejection OK'
