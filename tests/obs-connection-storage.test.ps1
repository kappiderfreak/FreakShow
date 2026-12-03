$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Security
$root=Split-Path -Parent $PSScriptRoot
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'EmbeddedBridge.ps1'),[ref]$null,[ref]$null)
foreach($name in @('Assert-ProgramObject','Get-ObsConnectionPath','Read-ObsConnectionConfig','Write-ObsConnectionConfig','Set-ObsConnectionConfig','Test-ObsRequestOrigin')){
 $fn=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
 if(-not $fn){throw ('Missing OBS function '+$name)}
 . ([scriptblock]::Create($fn.Extent.Text))
}
Add-Type @'
public class ObsConfigCapture {
 public string Config, Password;
 public void Configure(string config,string password){Config=config;Password=password;}
 public void Disconnect(){}
}
'@
$temp=Join-Path 'G:/ki/temp' ('freakshow-obs-storage-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
$UiStatePath=Join-Path $temp 'ui-state.json';$Port=18081
$script:ObsConnection=New-Object ObsConfigCapture
function Get-LocalMachineIps { return @('192.0.2.20') }
function Expect($condition,$text){if(-not $condition){throw $text}}
try{
 Write-ObsConnectionConfig @{config=@{enabled=$false};password='fixture'}
 Write-ObsConnectionConfig @{config=@{enabled=$false};password='fixture'}
 $config=[pscustomobject]@{enabled=$false;host='127.0.0.1';port=4455;password='synthetic-storage-secret'}
 Set-ObsConnectionConfig $config|Out-Null
 $path=Get-ObsConnectionPath;$raw=[IO.File]::ReadAllText($path)
 Expect (-not $raw.Contains('synthetic-storage-secret')) 'Password stored as plaintext'
 Expect ((Read-ObsConnectionConfig).password -ceq 'synthetic-storage-secret') 'DPAPI roundtrip failed'
 Set-ObsConnectionConfig ([pscustomobject]@{enabled=$false;host='127.0.0.1'})|Out-Null
 Expect ($script:ObsConnection.Password -ceq 'synthetic-storage-secret') 'Empty password field did not preserve saved secret'
 Set-ObsConnectionConfig ([pscustomobject]@{enabled=$false;clearPassword=$true})|Out-Null
 Expect ((Read-ObsConnectionConfig).password -ceq '') 'Explicit password removal failed'
 $rejected=$false;try{Set-ObsConnectionConfig ([pscustomobject]@{host='test'})|Out-Null}catch{$rejected=$true};Expect $rejected 'Missing enabled accepted'
 Expect (Test-ObsRequestOrigin @{host='127.0.0.1:18081';origin='http://127.0.0.1:18081';'sec-fetch-site'='same-origin'}) 'Local request rejected'
 Expect (Test-ObsRequestOrigin @{host='192.0.2.20:18081';origin='http://192.0.2.20:18081'}) 'Own LAN address rejected'
 Expect (Test-ObsRequestOrigin @{host='[::1]:18081';origin='http://[::1]:18081'}) 'IPv6 browser origin rejected'
 foreach($headers in @(@{host='evil.invalid:18081'},@{host='127.0.0.1:18081';origin='http://evil.invalid'},@{host='127.0.0.1:9999'},@{host='127.0.0.1:18081';'sec-fetch-site'='cross-site'},@{host='user@127.0.0.1:18081'})){
  Expect (-not (Test-ObsRequestOrigin $headers)) 'Untrusted origin/host accepted'
 }
 Write-Host 'OBS storage: DPAPI, password preservation/removal, strict enable and same-origin local/LAN guards passed'
}finally{
 if([IO.Path]::GetFullPath($temp).StartsWith('G:\ki\temp\freakshow-obs-storage-',[StringComparison]::OrdinalIgnoreCase)){Remove-Item -LiteralPath $temp -Recurse -Force}
}
