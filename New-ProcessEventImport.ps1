param(
    [string]$SourcePath = (Join-Path $PSScriptRoot 'streamerbot-process-event.cs'),
    [string]$JustChattingSourcePath = (Join-Path $PSScriptRoot 'streamerbot-just-chatting.cs'),
    [string]$OutputPath = (Join-Path $PSScriptRoot 'FreakShow-Process-Event.sb')
)
$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'New-StreamerBotImport.ps1') -Scope Process -ProcessSourcePath $SourcePath -JustChattingSourcePath $JustChattingSourcePath -OutputPath $OutputPath
