param([string]$NewtonsoftPath = (Join-Path $env:USERPROFILE '.codex/tools/dotnet10/sdk/10.0.403/Sdks/Microsoft.NET.Sdk/tools/net472/Newtonsoft.Json.dll'))
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core') {
    & "$env:WINDIR/System32/WindowsPowerShell/v1.0/powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -NewtonsoftPath $NewtonsoftPath
    exit $LASTEXITCODE
}
$root = Split-Path -Parent $PSScriptRoot
$temp = Join-Path ([IO.Path]::GetTempPath()) ('freakshow-actions-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($temp) | Out-Null
$failures = [Collections.Generic.List[string]]::new()
function Check($condition, [string]$label) { if (!$condition) { $failures.Add($label); Write-Host "FAIL $label" } else { Write-Host "PASS $label" } }
try {
    if (!(Test-Path -LiteralPath $NewtonsoftPath)) { throw 'Provide an existing .NET Framework compatible Newtonsoft.Json.dll with -NewtonsoftPath; no download is performed.' }
    Copy-Item -LiteralPath $NewtonsoftPath -Destination (Join-Path $temp 'Newtonsoft.Json.dll')
    $stub = @'
using System;
using System.Collections.Generic;
public class Broadcast { public string Id; public Broadcast(string id) { Id=id; } }
public class Stub {
 public Dictionary<string,object> Args=new Dictionary<string,object>();
 public List<string> Events=new List<string>(), Logs=new List<string>(), Sends=new List<string>();
 public List<Broadcast> Broadcasts=new List<Broadcast>();
 public bool ThrowTwitch, ThrowKick, ThrowBroadcastList, ThrowEvent, ThrowCategory, TwitchCategory=true, YouTubeCategory=true;
 public string FailBroadcast="";
 public int CategoryCalls, VersionCalls;
 public bool TryGetArg<T>(string name,out T value) {object x;if(Args.TryGetValue(name,out x)&&(x is T||typeof(T)==typeof(object))){value=(T)x;return true;}value=default(T);return false;}
 public void SetArgument(string key,object value){Args[key]=value;}
 public void LogWarn(string x){Logs.Add(x);} public void LogError(string x){Logs.Add(x);} public void LogInfo(string x){Logs.Add(x);}
 public void SendMessage(string x,bool b){Sends.Add("twitch");if(ThrowTwitch)throw new Exception("PRIVATE_MESSAGE");}
 public void SendKickMessage(string x,bool b){Sends.Add("kick");if(ThrowKick)throw new Exception("PRIVATE_MESSAGE");}
 public List<Broadcast> YouTubeGetMonitoredBroadcasts(){if(ThrowBroadcastList)throw new Exception("PRIVATE_MESSAGE");return Broadcasts;}
 public void SendYouTubeMessage(string x,bool b,bool f,string id){Sends.Add("youtube:"+id);if(id==FailBroadcast)throw new Exception("PRIVATE_MESSAGE");}
 public object SetChannelGame(string x){CategoryCalls++;if(ThrowCategory)throw new Exception("PRIVATE_MESSAGE");return TwitchCategory?new object():null;}
 public bool YouTubeSetCategory(string x){CategoryCalls++;return YouTubeCategory;}
 public void WebsocketBroadcastJson(string x){if(ThrowEvent)throw new Exception("PRIVATE_MESSAGE");Events.Add(x);}
 public string GetVersion(){VersionCalls++;return "1.0.4";}
}
'@
    $sources = $stub
    foreach ($pair in @(@('Chat','streamerbot-chat-sender.cs'),@('Process','streamerbot-process-event.cs'),@('Manual','streamerbot-just-chatting.cs'),@('Status','streamerbot-integration-status.cs'))) {
        $path = Join-Path $root $pair[1]
        if (!(Test-Path $path)) { Check $false "$($pair[0]) source exists"; continue }
        $source = [IO.File]::ReadAllText($path)
        # Compile the actual source, supplying only the host-provided CPH property.
        $source = $source.Replace('public bool Execute()', 'public Stub CPH; public bool Execute()')
        $sources += "`nnamespace $($pair[0]) {`n$source`n}`n"
    }
    $cs = Join-Path $temp 'actions.cs'; $dll = Join-Path $temp 'actions.dll'
    [IO.File]::WriteAllText($cs,$sources)
    & "$env:WINDIR/Microsoft.NET/Framework64/v4.0.30319/csc.exe" /nologo /target:library "/out:$dll" "/reference:$temp/Newtonsoft.Json.dll" $cs
    if ($LASTEXITCODE) { throw 'Controlled CPH fixture compilation failed.' }
    [Reflection.Assembly]::Load([IO.File]::ReadAllBytes((Join-Path $temp 'Newtonsoft.Json.dll'))) | Out-Null
    [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($dll)) | Out-Null
    function Invoke-Action([string]$kind, [hashtable]$argsMap, [scriptblock]$setup = {}) {
        $s=New-Object Stub; foreach($key in $argsMap.Keys){$s.Args[$key]=$argsMap[$key]}; & $setup $s
        $action=New-Object ($kind+'.CPHInline'); $action.CPH=$s; $returned=$action.Execute()
        $event=$null; if($s.Events.Count){$event=$s.Events[0] | ConvertFrom-Json}
        return @{stub=$s;event=$event;returned=$returned}
    }
    $r=Invoke-Action Chat @{message='PRIVATE_MESSAGE';platforms='twitch';dryRun=$true;freakShowRequestId='dry'}
    Check ($r.stub.Sends.Count -eq 0) 'dryRun never sends'
    Check ($r.event.freakShowResult.result -eq 'dry-run' -and $r.event.freakShowResult.success -eq $true -and $r.event.freakShowRequestId -eq 'dry') 'dryRun returns correlated validation'
    foreach($value in @('true',' TRUE ','1',1)) {
      $r=Invoke-Action Chat @{message='PRIVATE_MESSAGE';platforms='twitch';dryRun=$value;freakShowRequestId='dry-string'}
      Check ($r.stub.Sends.Count -eq 0 -and $r.event.freakShowResult.result -eq 'dry-run' -and $r.event.freakShowResult.dryRun -eq $true) "dryRun value [$value] never sends"
    }
    foreach($value in @('malformed','',2,$null)) {
      $r=Invoke-Action Chat @{message='PRIVATE_MESSAGE';platforms='twitch';dryRun=$value;freakShowRequestId='dry-invalid'}
      Check ($r.stub.Sends.Count -eq 0 -and $r.event.freakShowResult.result -eq 'error' -and $r.event.freakShowResult.success -eq $false -and $r.event.freakShowResult.error) 'present malformed dryRun fails closed without sending'
    }
    foreach($value in @($false,'false',' FALSE ','0',0)) {
      $r=Invoke-Action Chat @{message='PRIVATE_MESSAGE';platforms='twitch';dryRun=$value;freakShowRequestId='dry-false'}
      Check ($r.stub.Sends.Count -eq 1 -and $r.event.freakShowResult.result -eq 'accepted' -and $r.event.freakShowResult.dryRun -eq $false) "explicit false dryRun value [$value] permits normal send"
    }
    $r=Invoke-Action Chat @{message='PRIVATE_MESSAGE';platforms='twitch';freakShowRequestId='dry-absent'}
    Check ($r.stub.Sends.Count -eq 1 -and $r.event.freakShowResult.result -eq 'accepted' -and $r.event.freakShowResult.dryRun -eq $false) 'missing dryRun defaults to normal false'
    $r=Invoke-Action Chat @{message='PRIVATE_MESSAGE';platforms='twitch,typo';freakShowRequestId='bad'}
    Check ($r.stub.Sends.Count -eq 0 -and $r.event.freakShowResult.result -eq 'error') 'unknown mixed platform rejected before sending'
    $r=Invoke-Action Chat @{message=('x'*501);platforms='twitch';freakShowRequestId='long'}
    Check ($r.stub.Sends.Count -eq 0 -and $r.event.freakShowResult.result -eq 'error') '500 character limit enforced server side'
    $r=Invoke-Action Chat @{message='PRIVATE_MESSAGE';platforms='youtube';freakShowRequestId='partial'} {param($s) $s.Broadcasts.Add((New-Object Broadcast 'one'));$s.Broadcasts.Add((New-Object Broadcast 'two'));$s.Broadcasts.Add((New-Object Broadcast 'three'));$s.FailBroadcast='two'}
    Check ($r.event.freakShowResult.result -eq 'partial' -and $r.event.freakShowResult.success -eq $false -and $r.event.freakShowResult.platforms.youtube -eq $true) 'YouTube partial success stays visible'
    Check ($r.event.freakShowResult.youtube.attempted -eq 3 -and $r.event.freakShowResult.youtube.accepted -eq 2 -and $r.event.freakShowResult.youtube.failed -eq 1 -and $r.stub.Sends.Count -eq 3) 'each YouTube broadcast attempted once including after failure'
    Check ((($r.stub.Events+$r.stub.Logs) -join '') -notmatch 'PRIVATE_MESSAGE') 'chat contents and exception contents excluded from events and logs'
    $r=Invoke-Action Chat @{message='PRIVATE_MESSAGE';platforms='twitch';freakShowRequestId='ok'}
    Check ($r.event.freakShowResult.result -eq 'accepted' -and $r.event.freakShowResult.success -eq $true -and $r.stub.Args['freakShowChatSentTwitch'] -eq $true) 'accepted preserves legacy arguments without claiming delivery'
    Check ($r.event.freakShowProtocol -eq 1 -and $r.event.freakShowImportVersion -eq '1.1.0' -and $r.event.freakShowEvent -eq 'chat.result') 'chat protocol marker'
    Check (($r.event.PSObject.Properties.Name -join ',') -eq 'freakShowEvent,freakShowProtocol,freakShowImportVersion,freakShowRequestId,freakShowResult') 'result booleans are nested and cannot act as generic top level triggers'
    foreach($platforms in @('', 'unknown')) {
      $r=Invoke-Action Chat @{message='x';platforms=$platforms;freakShowRequestId='empty'}
      Check ($r.stub.Sends.Count -eq 0 -and $r.event.freakShowResult.result -eq 'error') 'empty or unknown platforms cannot send'
    }
    $r=Invoke-Action Chat @{message='  ';platform='twitch';freakShowRequestId='blank'}
    Check ($r.stub.Sends.Count -eq 0 -and $r.event.freakShowResult.result -eq 'error') 'empty message cannot send'
    $escapedId='quote" slash\ newline'+"`n"+'unicode-'+[char]0x00E4
    $r=Invoke-Action Chat @{message=('x'*500);platform='twitch';freakShowRequestId=$escapedId}
    Check ($r.stub.Sends.Count -eq 1 -and $r.event.freakShowResult.result -eq 'accepted' -and $r.event.freakShowRequestId -eq $escapedId) 'legacy platform alias, exact 500 boundary and safe JSON escaping'
    $r=Invoke-Action Chat @{message='x';platforms='youtube';dryRun=$true;freakShowRequestId='yt-dry'} {param($s) $s.Broadcasts.Add((New-Object Broadcast 'one'))}
    Check ($r.stub.Sends.Count -eq 0 -and $r.event.freakShowResult.result -eq 'dry-run' -and $r.event.freakShowResult.youtube.attempted -eq 0) 'YouTube dryRun checks broadcasts without sending'
    $r=Invoke-Action Chat @{message='x';platforms='youtube';dryRun=$true;freakShowRequestId='yt-missing'}
    Check ($r.stub.Sends.Count -eq 0 -and $r.event.freakShowResult.result -eq 'error' -and $r.event.freakShowResult.success -eq $false) 'YouTube dryRun detects missing broadcasts'
    $r=Invoke-Action Chat @{message='PRIVATE_MESSAGE';platforms='twitch,kick';freakShowRequestId='mixed'} {param($s) $s.ThrowKick=$true}
    Check ($r.event.freakShowResult.result -eq 'partial' -and $r.event.freakShowResult.success -eq $false -and $r.event.freakShowResult.platforms.twitch -eq $true -and $r.event.freakShowResult.platforms.kick -eq $false) 'cross platform partial failure stays visible'
    Check ((($r.stub.Events+$r.stub.Logs) -join '') -notmatch 'PRIVATE_MESSAGE') 'cross platform exceptions cannot expose text'
    foreach($id in @('',('x'*201))) { $r=Invoke-Action Chat @{message='x';platforms='twitch';freakShowRequestId=$id};Check ($r.stub.Events.Count -eq 0) 'invalid or absent request ID never broadcasts' }
    $r=Invoke-Action Chat @{message='x';platforms='twitch';freakShowRequestId='eventfail'} {param($s) $s.ThrowEvent=$true}
    Check ($r.returned -eq $true -and $r.stub.Sends.Count -eq 1) 'feedback failure does not retry or reverse accepted send'
    $r=Invoke-Action Process @{processState='started';processPlatform='twitch';processCategory='Game';freakShowRequestId='process'}
    Check ($r.event.freakShowEvent -eq 'process.result' -and $r.event.freakShowResult.result -eq 'accepted' -and $r.event.freakShowResult.success -eq $true -and $r.stub.Args['processCategoryResult'] -eq 'changed') 'process result correlated with legacy changed result'
    Check ($r.event.freakShowImportVersion -eq '1.1.0') 'process event import version is 1.1.0'
    $r=Invoke-Action Process @{processState='started';processPlatform='both';processTwitchCategory='Game';processYouTubeCategory='Gaming';freakShowRequestId='process-partial'} {param($s) $s.YouTubeCategory=$false}
    Check ($r.event.freakShowResult.result -eq 'partial' -and $r.event.freakShowResult.success -eq $false -and $r.event.freakShowResult.platforms.twitch -eq $true -and $r.stub.Args['processCategoryResult'] -eq 'error') 'process partial failure preserves legacy error'
    $r=Invoke-Action Process @{processState='started';processPlatform='twitch';processCategory='Game';freakShowRequestId='process-null'} {param($s) $s.TwitchCategory=$false}
    Check ($r.event.freakShowResult.result -eq 'error' -and !$r.returned) 'SetChannelGame null is failure'
    $r=Invoke-Action Process @{processState='started';processPlatform='invalid';freakShowRequestId='process-invalid'}
    Check ($r.event.freakShowResult.result -eq 'error' -and $r.stub.CategoryCalls -eq 0) 'process invalid platform never changes category'
    $r=Invoke-Action Process @{processState='started';processPlatform='both';processCategory='Game';freakShowRequestId='process-missing'}
    Check ($r.event.freakShowResult.result -eq 'error' -and $r.stub.CategoryCalls -eq 0) 'both platforms require separate category values'
    $r=Invoke-Action Process @{processState='stopped';processPlatform='twitch';freakShowRequestId='stop'}
    Check ($r.stub.CategoryCalls -eq 0 -and $r.event.freakShowResult.result -eq 'skipped') 'stopped process does not change category'
    $r=Invoke-Action Manual @{manualPlatform='unknown';freakShowRequestId='manual'}
    Check ($r.event.freakShowEvent -eq 'manual.result' -and $r.event.freakShowResult.result -eq 'error' -and $r.event.freakShowResult.error -and $r.stub.CategoryCalls -eq 0) 'manual invalid platform is explicit error'
    $r=Invoke-Action Manual @{freakShowRequestId='default'}
    Check ($r.returned -and $r.event.freakShowResult.result -eq 'accepted' -and $r.stub.CategoryCalls -eq 1) 'direct hotkey preserves default Twitch Just Chatting'
    Check ($r.event.freakShowImportVersion -eq '1.1.0') 'manual event import version is 1.1.0'
    $r=Invoke-Action Manual @{freakShowRequestId='category-exception'} {param($s) $s.ThrowCategory=$true}
    Check ($r.event.freakShowResult.result -eq 'error' -and (($r.stub.Events+$r.stub.Logs) -join '') -notmatch 'PRIVATE_MESSAGE') 'category exception text excluded from diagnostics'
    if ('Status.CPHInline' -as [type]) {
      $r=Invoke-Action Status @{freakShowRequestId='status'}
      Check ($r.event.freakShowEvent -eq 'integration.status' -and $r.event.freakShowResult.result -eq 'ready' -and $r.event.freakShowResult.botVersion -eq '1.0.4' -and $r.stub.CategoryCalls -eq 0 -and $r.stub.Sends.Count -eq 0 -and $r.stub.VersionCalls -eq 1) 'status is read only and reports actual version'
      Check (($r.event.freakShowResult.capabilities -join ',') -eq 'chat-result-v1,process-result-v1,dry-run-v1') 'status capabilities'
      Check ($r.event.freakShowImportVersion -eq '1.1.0') 'status event import version is 1.1.0'
      foreach($id in @('',('x'*201))) { $r=Invoke-Action Status @{freakShowRequestId=$id};Check ($r.stub.Events.Count -eq 0 -and $r.stub.VersionCalls -eq 0) 'invalid status ID neither broadcasts nor queries version' }
      $r=Invoke-Action Status @{freakShowRequestId=('x'*200)}
      Check ($r.event.freakShowRequestId.Length -eq 200) 'request ID exact 200 boundary accepted'
    }
    if($failures.Count){throw (($failures.Count.ToString())+' behavior checks failed: '+($failures -join '; '))}
    Write-Host 'Streamer.bot controlled CPH behavior: OK (no live bot or platform connection)'
} finally {
    # Only the freshly created, verified per-run fixture directory is removed.
    if($temp.StartsWith([IO.Path]::GetTempPath(),[StringComparison]::OrdinalIgnoreCase) -and (Split-Path $temp -Leaf).StartsWith('freakshow-actions-')) { Remove-Item -LiteralPath $temp -Recurse -Force }
}
