param(
    [string]$SourcePath = (Join-Path $PSScriptRoot 'streamerbot-just-chatting.cs'),
    [string]$OutputPath = (Join-Path $PSScriptRoot 'FreakShow-Just-Chatting.sb')
)
$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'New-StreamerBotImport.ps1') -Scope JustChatting -JustChattingSourcePath $SourcePath -OutputPath $OutputPath
