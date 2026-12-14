$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$source=[IO.File]::ReadAllText((Join-Path $root 'EmbeddedBridge.ps1'))
$ast=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$null,[ref]$null)
foreach($name in @('Test-ObsRequestOrigin','Test-IpAllowed')){
 $fn=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
 . ([scriptblock]::Create($fn.Extent.Text))
}
function Check($condition,$message){if(-not $condition){throw $message}}
function Get-LocalMachineIps {return @('192.0.2.10')}
function Read-AllowedIps {return $script:allowed}
function Read-ObsPluginPayload {param($Command,$MaxLength) $script:reads++;if($Command -eq 'LIST'){return ,([Text.Encoding]::UTF8.GetBytes('{"scenes":[]}'))};return ,([byte[]]@(137,80,78,71,13,10,26,10))}
function Write-HttpResponse {param($Stream,$StatusCode,$Reason,$Body) $script:code=$StatusCode}
function Write-BinaryBytesResponse {param($Stream,$BodyBytes,$ContentType) $script:code=200;$script:mime=$ContentType}
$start=$source.IndexOf("    if (`$method -eq 'GET' -and `$path.StartsWith('/obs/', [StringComparison]::Ordinal))")
$end=$source.IndexOf("    if (`$method -eq 'GET' -and (`$path -eq '/external-links'",$start)
Check ($start -gt 0 -and $end -gt $start) 'Legacy OBS route missing'
Check ($source.IndexOf('if (-not (Test-IpAllowed $remoteIp))') -lt $start) 'Client-IP gate must precede OBS routes'
$route=[scriptblock]::Create('do {'+$source.Substring($start,$end-$start)+'} while ($false)')
$Port=18081;$method='GET';$script:allowed=@('192.0.2.20')
function Invoke-Case {
 $script:code=0;$script:reads=0
 # Apply the production client-IP gate before the actual route, as the dispatcher does.
 if(-not (Test-IpAllowed $remoteIp)){$script:code=403;return}
 & $route
}
foreach($hostName in @('127.0.0.1','192.0.2.10')){
 foreach($path in @('/obs/scenes','/obs/frame/11111111-2222-3333-4444-555555555555.png')){
  $headers=@{host=($hostName+':18081');origin=('http://'+$hostName+':18081')};$remoteIp='192.0.2.20';Invoke-Case
  Check ($code -eq 200 -and $reads -eq 1) ('Approved OBS read rejected: '+$hostName+' '+$path)
  $headers.Remove('origin');Invoke-Case;Check ($code -eq 200) 'Approved non-browser read requires no control token'
  $remoteIp='192.0.2.90';Invoke-Case;Check ($code -eq 403 -and $reads -eq 0) 'Unapproved client read OBS data'
  $remoteIp='192.0.2.20';$headers.origin='https://evil.invalid';Invoke-Case;Check ($code -eq 403 -and $reads -eq 0) 'Foreign origin read OBS data'
  $headers=@{host='evil.invalid:18081'};Invoke-Case;Check ($code -eq 403 -and $reads -eq 0) 'Foreign Host read OBS data'
  $headers=@{host=($hostName+':18081');'sec-fetch-site'='cross-site'};Invoke-Case;Check ($code -eq 403 -and $reads -eq 0) 'Cross-site browser read OBS data'
 }
}
$script:allowed=@();Check (-not (Test-IpAllowed '192.0.2.20')) 'Empty allowlist must not enable remote clients'
Check (Test-IpAllowed '192.0.2.10') 'Own LAN address rejected with default settings'
Write-Host 'Legacy OBS reads: approved LAN/loopback, client-IP and own-origin guards passed'
