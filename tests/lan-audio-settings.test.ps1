$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$source=Get-Content -LiteralPath (Join-Path $root 'EmbeddedBridge.ps1') -Raw
$ast=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$null,[ref]$null)
function Check($condition,$message){if(-not $condition){throw $message}}
foreach($name in @('Assert-ProgramObject','ConvertTo-ProgramNumber','ConvertTo-ProgramBoolean','Normalize-ProgramSettings','Save-ProgramSettings','Get-ProgramSettingsPath','Save-ProgramAudioSettings','Test-ObsRequestOrigin','Test-ProgramControlRequest','Test-ControlToken')){
 $fn=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
 Check ($null -ne $fn) ('Missing behavior: '+$name)
 . ([scriptblock]::Create($fn.Extent.Text))
}
$Port=18081;$ControlToken='qa-token';$UiStatePath='G:/ki/temp/qa-audio-unused/data/config/ui-state.json'
function Get-LocalMachineIps {return @('192.0.2.10')}
function Read-ProgramSettings {return ($script:stored|ConvertTo-Json -Depth 10|ConvertFrom-Json|ConvertTo-ProgramFixture)}
# Match the production normalized dictionary without sharing mutable references.
function ConvertTo-ProgramFixture {param([Parameter(ValueFromPipeline)]$Value) process {return (Normalize-ProgramSettings $Value)}}
function Write-ProgramFilesTransaction {param($Files) if($script:failWrite){throw 'Cannot write G:\private-fixture\settings.json'};$script:stored=($Files.Values|Select-Object -First 1)|ConvertFrom-Json;$script:writes++}
$script:stored=Normalize-ProgramSettings ('{"startup":{"outputMode":"off","delaySeconds":12},"defaults":{"video":{"volume":77}}}'|ConvertFrom-Json)
$script:writes=0
$start=$source.IndexOf('    # Audio settings API:');$end=$source.IndexOf('    # End audio settings API.',$start)
Check ($start -gt 0 -and $end -gt $start) 'Missing isolated audio route'
$route=[scriptblock]::Create('do {'+$source.Substring($start,$end-$start)+'} while ($false)')
function Read-RequestBody {param($Reader,$Length) return $script:requestBody}
function Write-HttpResponse {param($Stream,$StatusCode,$Reason,$Body) $script:code=$StatusCode;$script:body=$Body}
$headers=@{host='192.0.2.10:18081';origin='http://192.0.2.10:18081';'x-kappi-token'='qa-token';'sec-fetch-site'='same-origin'}
$method='POST';$path='/audio-settings';$contentLength=29;$remoteIp='192.0.2.20';$script:requestBody='{"volume":25,"muted":true}'
Check (Test-ControlToken $headers) 'Fixture token gate'
& $route
Check ($code -eq 200 -and ($body|ConvertFrom-Json).volume -eq 25 -and ($body|ConvertFrom-Json).muted) 'LAN audio save failed'
Check ($stored.startup.outputMode -eq 'off' -and $stored.startup.delaySeconds -eq 12 -and $stored.defaults.video.volume -eq 77) 'Audio save changed another section'
Check (Test-ProgramControlRequest $headers $remoteIp $ControlToken) 'Trusted LAN settings request rejected'
foreach($invalid in @('{"volume":101,"muted":false}','{"volume":"25","muted":false}','{"volume":25,"muted":"false"}','{"volume":null,"muted":false}','{"volume":25,"muted":null}','{}','{"startup":{"outputMode":"on"}}','{"audio":{"volume":10}}','null','[]')){
 $script:requestBody=$invalid;$before=$writes;& $route;Check ($code -eq 400 -and $writes -eq $before) ('Invalid audio payload accepted: '+$invalid)
}
$script:requestBody='{"volume":50,"muted":false}'
foreach($invalidHeaders in @(
 @{host='192.0.2.10:18081';origin='https://evil.invalid';'x-kappi-token'='qa-token'},
 @{host='evil.invalid:18081';origin='http://evil.invalid:18081';'x-kappi-token'='qa-token'},
 @{host='192.0.2.10:18082';origin='http://192.0.2.10:18082';'x-kappi-token'='qa-token'},
 @{host='192.0.2.10:18081';origin='http://192.0.2.10:18081';'x-kappi-token'='wrong'}
)){$headers=$invalidHeaders;$before=$writes;& $route;Check ($code -eq 403 -and $writes -eq $before) 'Untrusted audio request accepted'}
$headers=@{host='localhost:18081';origin='http://localhost:18081';'x-kappi-token'='qa-token'};& $route
Check ($code -eq 200 -and -not ($body|ConvertFrom-Json).muted) 'Local audio unmute failed'
$script:failWrite=$true;$before=$writes;& $route
Check ($code -eq 400 -and $writes -eq $before -and $body -notmatch 'private-fixture|settings.json|G:') 'Save failure exposed a private path'
Write-Host 'LAN audio route: gain/mute persist, unrelated settings preserved, strict payload and origin/host/port/token guards passed'
