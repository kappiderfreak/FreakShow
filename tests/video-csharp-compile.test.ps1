param([string]$Trigger='BA_TEST', [string]$NewtonsoftPath=(Join-Path $env:USERPROFILE '.codex/tools/dotnet10/sdk/10.0.403/Sdks/Microsoft.NET.Sdk/tools/net472/Newtonsoft.Json.dll'))
$ErrorActionPreference='Stop'
if($PSVersionTable.PSEdition -eq 'Core'){
 & (Join-Path $env:WINDIR 'System32/WindowsPowerShell/v1.0/powershell.exe') -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Trigger $Trigger -NewtonsoftPath $NewtonsoftPath
 if($LASTEXITCODE -ne 0){throw 'Windows PowerShell C# import compile test failed'}
 return
}
$root=Split-Path -Parent $PSScriptRoot
$fixtureDirectory=Join-Path ([IO.Path]::GetTempPath()) ('freakshow-video-compile-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($fixtureDirectory)
function Check($condition,$message){if(-not $condition){throw $message}}
try {
 Check (Test-Path -LiteralPath $NewtonsoftPath -PathType Leaf) 'Json.NET test fixture missing; provide -NewtonsoftPath to an existing Newtonsoft.Json.dll'
 $script=@'
const fs=require('node:fs'),path=require('node:path');const root=process.argv[2],out=process.argv[3];
const html=fs.readFileSync(path.join(root,'app/websocket-diagnose.html'),'utf8'),a=html.indexOf('function streamerbotActionCode(trigger)'),b=html.indexOf('function showStreamerbotCode()',a);
const trigger=Buffer.from(process.argv[4],'base64').toString('utf8');
const source=Function(html.slice(a,b)+'\nreturn streamerbotActionCode;')()(trigger);
const action=require(path.join(root,'app/video-command-import.js')).build(trigger,source,false).data.actions[0].subActions[0];
fs.writeFileSync(path.join(out,'action.json'),JSON.stringify(action));
'@
 $triggerBase64=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Trigger))
 $script | & node - $root $fixtureDirectory $triggerBase64
 Check ($LASTEXITCODE -eq 0) 'Could not extract actual generated action'
 $actionData=Get-Content -LiteralPath (Join-Path $fixtureDirectory 'action.json') -Raw|ConvertFrom-Json
 $code=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($actionData.byteCode))
 Check ($code -notmatch '(?m)^using ') 'Copied source must not need using directives'
 $code=$code.Replace('public bool Execute()', 'public System.Collections.Generic.Dictionary<string,object> args = new System.Collections.Generic.Dictionary<string,object>(); public FakeCPH CPH = new FakeCPH(); public bool Execute()')
 $code+="`npublic class FakeCPH { public string Payload; public string Error; public void LogError(string message) { Error=message; } public void WebsocketBroadcastJson(string value) { Payload=value; } }`n"
 $code+="`npublic class BadValue { public bool Fail; public object Value { get { throw new System.InvalidOperationException(); } } public override string ToString() { if(Fail) throw new System.InvalidOperationException(); return `"fallback`"; } }`n"
 $cs=Join-Path $fixtureDirectory 'action.cs';$dll=Join-Path $fixtureDirectory 'action.dll'
 [IO.File]::WriteAllText($cs,$code,[Text.UTF8Encoding]::new($false))
 $framework=Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319'
 $compilerArgs=@('/nologo','/codepage:65001','/nostdlib+','/target:library',('/out:'+$dll),('/reference:'+(Join-Path $framework 'mscorlib.dll')))
 # Intentionally compile like a fresh manual action: no Newtonsoft reference.
 $compilerArgs+=$cs
 & (Join-Path $framework 'csc.exe') @compilerArgs
 Check ($LASTEXITCODE -eq 0) 'Copied video C# must compile with only mscorlib, without manual Newtonsoft references'
 # A fresh process with no Json.NET available must report failure without broadcasting.
 $probe=$code+"`npublic class MissingSerializerProbe { public static int Main(string[] flags) { var action = new CPHInline(); bool result = action.Execute(); if(flags.Length > 0) return result && action.CPH.Payload != null && System.String.IsNullOrEmpty(action.CPH.Error) ? 0 : 1; return !result && action.CPH.Payload == null && !System.String.IsNullOrEmpty(action.CPH.Error) ? 0 : 1; } }`n"
 $probeCs=Join-Path $fixtureDirectory 'missing.cs';$probeExe=Join-Path $fixtureDirectory 'missing.exe'
 [IO.File]::WriteAllText($probeCs,$probe,[Text.UTF8Encoding]::new($false))
 & (Join-Path $framework 'csc.exe') /nologo /codepage:65001 /nostdlib+ /target:exe ('/reference:'+(Join-Path $framework 'mscorlib.dll')) ('/out:'+$probeExe) $probeCs
 Check ($LASTEXITCODE -eq 0) 'Missing serializer probe compile failed'
 & $probeExe
 Check ($LASTEXITCODE -eq 0) 'Missing serializer must log a failure and send no broadcast'
 Copy-Item -LiteralPath $NewtonsoftPath -Destination (Join-Path $fixtureDirectory 'Newtonsoft.Json.dll')
 & $probeExe available
 Check ($LASTEXITCODE -eq 0) 'Bundled serializer must resolve on first use from the host application directory'
 $sdk=Join-Path $env:USERPROFILE '.codex/tools/dotnet10'
 $roslyn=Join-Path $sdk 'sdk/10.0.403/Roslyn/bincore/csc.dll'
 if(Test-Path -LiteralPath $roslyn){
  & (Join-Path $sdk 'dotnet.exe') $roslyn /nologo /noconfig /nostdlib+ /langversion:9 /target:library ('/reference:'+(Join-Path $framework 'mscorlib.dll')) ('/out:'+(Join-Path $fixtureDirectory 'roslyn.dll')) $cs
  Check ($LASTEXITCODE -eq 0) 'Copied code must also compile with Roslyn C# 9 and no Newtonsoft reference'
 } else { Write-Host 'SKIP optional Roslyn C# 9 compiler: SDK not installed at fixture path' }
 [void][Reflection.Assembly]::Load([IO.File]::ReadAllBytes($NewtonsoftPath))
 $assembly=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($dll));$action=[Activator]::CreateInstance($assembly.GetType('CPHInline'))
 $userName='Name '+[char]0x00C4+' "quote"'+"`nline"
 $action.args.Add('userName',$userName);$action.args.Add('amount',[decimal]1.25);$action.args.Add('missing',$null)
 $action.args.Add('list',[object[]]@($true,7,'x'));$action.args.Add($Trigger,$false);if($Trigger.ToLowerInvariant() -cne $Trigger){$action.args.Add($Trigger.ToLowerInvariant(),$false)}
 $cycle=New-Object 'System.Collections.Generic.Dictionary[string,object]';$cycle.Add('self',$cycle);$action.args.Add('cycle',$cycle)
 $bad=[Activator]::CreateInstance($assembly.GetType('BadValue'));$action.args.Add('fallback',$bad)
 $throwing=[Activator]::CreateInstance($assembly.GetType('BadValue'));$throwing.Fail=$true;$action.args.Add('skipBad',$throwing);$action.args.Add('afterBad',$true)
 $action.args.Add(('key"'+[char]92+"`n"),'escaped')
 [Threading.Thread]::CurrentThread.CurrentCulture=[Globalization.CultureInfo]::GetCultureInfo('de-DE')
 Check ($action.Execute() -eq $true) ('Generated Execute failed: '+$action.CPH.Error)
 $payload=$action.CPH.Payload|ConvertFrom-Json
 Check ($payload.PSObject.Properties[$Trigger].Value -eq $true) 'Arguments replaced the trigger flag'
 Check ($payload.userName -ceq $userName -and $payload.amount -eq 1.25 -and $null -eq $payload.missing) 'Event arguments were not preserved'
 Check ($payload.list[0] -eq $true -and $payload.list[1] -eq 7 -and $payload.list[2] -eq 'x') 'Typed argument list changed'
 Check ($payload.fallback -ceq 'fallback' -and $payload.cycle -is [string] -and $payload.afterBad -eq $true -and $null -eq $payload.skipBad) 'Unsupported args must fall back or skip without dropping later args'
 Check ($payload.PSObject.Properties[('key"'+[char]92+"`n")].Value -ceq 'escaped') 'Argument key escaping changed'
 Check ([string]::IsNullOrEmpty($action.CPH.Error)) 'Unexpected serializer error'
 Write-Host ('Copied video C# compiles with mscorlib only and forwards trigger/typed args correctly: '+$Trigger+' (no live bot)')
} finally {
 $resolvedFixture=[IO.Path]::GetFullPath($fixtureDirectory)
 $prefix=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar+'freakshow-video-compile-'
 if($resolvedFixture.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and [IO.Directory]::Exists($resolvedFixture)){Remove-Item -LiteralPath $resolvedFixture -Recurse -Force}
}
