$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'EmbeddedBridge.ps1'),[ref]$null,[ref]$null)
$names=@('ConvertFrom-StreamerBotImportCode','ConvertTo-StreamerBotImportCode','Merge-StreamerBotImportCodes','Test-CompleteStreamerBotImportCode')
$functions=$ast.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $names},$false)
foreach($function in $functions){Invoke-Expression $function.Extent.Text}
if(!(Get-Command Test-CompleteStreamerBotImportCode -ErrorAction SilentlyContinue)){throw 'Complete-import validation is missing'}
$full=[IO.File]::ReadAllText((Join-Path $root 'FreakShow.sb')).Trim()
if(!(Test-CompleteStreamerBotImportCode $full)){throw 'Generated complete import rejected'}
$obj=ConvertFrom-StreamerBotImportCode $full
$obj.data.actions=@($obj.data.actions | Where-Object name -ne 'FreakShow - Integration Status')
if(Test-CompleteStreamerBotImportCode (ConvertTo-StreamerBotImportCode $obj)){throw 'Missing status action accepted'}
$obj=ConvertFrom-StreamerBotImportCode $full;$obj.data.actions[1].id=$obj.data.actions[0].id
if(Test-CompleteStreamerBotImportCode (ConvertTo-StreamerBotImportCode $obj)){throw 'Duplicate action id accepted'}
$obj=ConvertFrom-StreamerBotImportCode $full;$obj.meta.autoRunAction=$obj.data.actions[0].id
if(Test-CompleteStreamerBotImportCode (ConvertTo-StreamerBotImportCode $obj)){throw 'AutoRun action accepted'}
$receiver=[IO.File]::ReadAllText((Join-Path $root 'streamerbot-output-receiver.import.txt')).Trim()
$process=[IO.File]::ReadAllText((Join-Path $root 'FreakShow-Process-Event.sb')).Trim()
$merged=Merge-StreamerBotImportCodes -ChatCode $full -ReceiverCode $receiver -ProcessEventCode $process
if(!(Test-CompleteStreamerBotImportCode $merged)){throw 'Merged complete import rejected'}
if((ConvertFrom-StreamerBotImportCode $merged).data.actions.Count -ne 6){throw 'Duplicate bundled actions'}
Write-Host 'Streamer.bot complete import serving: 6 OK'
