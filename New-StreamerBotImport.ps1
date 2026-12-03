param(
    [string]$SourceDirectory = $PSScriptRoot,
    [string]$OutputDirectory = $PSScriptRoot,
    [ValidateSet('All','Chat','Output','Process','JustChatting','Status')][string]$Scope = 'All',
    [string]$OutputPath,
    [string]$ProcessSourcePath,
    [string]$JustChattingSourcePath
)

$ErrorActionPreference = 'Stop'
# This manifest is the only metadata source. No installed bot, user profile,
# original/private export or existing generated import is read by this generator.
$definitions = @(
    @('3b7055ed-ede0-4eca-bd05-450802984f3c','3535c927-48c6-4607-a50b-bb7921088f02','FreakShow - Chat Sender','streamerbot-chat-sender.cs',$false),
    @('2d652d07-1be0-49aa-a3f7-a42312841404','1df212e2-9239-40d6-bfb4-c6a1566b6024','FreakShow - Output Receiver Live','streamerbot-output-receiver.cs',$true),
    @('8e3f3ac7-0b6b-4ab4-8b90-4fa6230193ad','ddf57b47-7ae0-4ea5-9ac6-7c4318f81be7','FreakShow - Resolve Output','streamerbot-output-resolver.cs',$false),
    @('6b99b0b0-e72c-46a4-900d-a09c89483de1','76850621-0124-46a6-bc6c-cb86211b27b8','FreakShow - Process Event','streamerbot-process-event.cs',$false),
    @('f5c3bfa8-4ac8-445e-830d-683392d22566','dd6d97d2-2ca8-4577-9902-7bdca6c20bf0','FreakShow - Just Chatting','streamerbot-just-chatting.cs',$false),
    @('250af50d-8929-49e7-9c31-aee8cbb2b6cb','67112554-f810-4683-86f3-e57d73289a83','FreakShow - Integration Status','streamerbot-integration-status.cs',$false)
)
$bundles = @(
    @{ Scope='All'; File='FreakShow.sb'; Name='FreakShow'; Indexes=@(0,1,2,3,4,5); Description='Alle sechs zentralen FreakShow-Aktionen mit korrelierten Ergebnissen und lesender Integrationsdiagnose.' },
    @{ Scope='Chat'; File='FreakShow-Chat-Sender.sb'; Name='FreakShow Chat Sender'; Indexes=@(0); Description='Zentrale Streamer.bot-Aktion zum Senden von FreakShow-Chatnachrichten an Twitch, YouTube und Kick.' },
    @{ Scope='Output'; File='streamerbot-output-receiver.import.txt'; Name='FreakShow Output Module'; Indexes=@(1,2); Description='Zentrales FreakShow-Modul. Liefert Game-Steuerungs-Variablen und uebernimmt die FreakShow-Zeit im Format HH:MM:SS inline.' },
    @{ Scope='Process'; File='FreakShow-Process-Event.sb'; Name='FreakShow Process Event'; Indexes=@(3,4); Description='Zentrale FreakShow-Aktionen: automatischer Kategorienwechsel bei erkannten EXE-Dateien sowie manueller Wechsel zu Just Chatting per Hotkey oder Stream Deck.' },
    @{ Scope='JustChatting'; File='FreakShow-Just-Chatting.sb'; Name='FreakShow Just Chatting'; Indexes=@(4); Description='Manueller Kategorienwechsel zu Just Chatting. Die Aktion kann direkt ueber einen Stream-Deck-Knopf oder einen Streamer.bot-Hotkey gestartet werden.' },
    @{ Scope='Status'; File='FreakShow-Integration-Status.sb'; Name='FreakShow Integration Status'; Indexes=@(5); Description='Lesende Versions- und Faehigkeitsabfrage; keine Nachrichten und keine Kanal-Aenderungen.' }
)
if ($Scope -eq 'All' -and $OutputPath) { throw 'OutputPath requires a specific Scope; use OutputDirectory for all imports.' }
$selected = @($bundles | Where-Object { $Scope -eq 'All' -or $_.Scope -eq $Scope })
$utf8 = [Text.UTF8Encoding]::new($false)
foreach ($bundle in $selected) {
    $actions = @()
    foreach ($index in $bundle.Indexes) {
        $definition = $definitions[$index]
        $sourcePath = Join-Path $SourceDirectory $definition[3]
        if ($index -eq 3 -and $ProcessSourcePath) { $sourcePath = $ProcessSourcePath }
        if ($index -eq 4 -and $JustChattingSourcePath) { $sourcePath = $JustChattingSourcePath }
        $source = [IO.File]::ReadAllText($sourcePath, [Text.Encoding]::UTF8)
        $actions += [ordered]@{
            id=$definition[0]; queue='00000000-0000-0000-0000-000000000000'; enabled=$true
            excludeFromHistory=$false; excludeFromPending=$false; name=$definition[2]; group='FreakShow'
            alwaysRun=$false; randomAction=$false; concurrent=$definition[4]; triggers=@()
            subActions=@([ordered]@{
                name=$null; description=$null
                # Framework name rather than a path on the exporter's computer.
                # Newtonsoft.Json is included by Streamer.bot's C# environment.
                references=@('mscorlib.dll')
                byteCode=[Convert]::ToBase64String($utf8.GetBytes($source))
                precompile=$false; delayStart=$false; saveResultToVariable=$false; saveToVariable=$null
                id=$definition[1]; weight=0; type=99999; parentId=$null; enabled=$true; index=0
            })
            collapsedGroups=@()
        }
    }
    $import = [ordered]@{
        meta=[ordered]@{
            name=$bundle.Name; author='kappiderfreak'; version='1.1.0'; description=$bundle.Description
            autoRunAction=$null; minimumVersion=$null
        }
        data=[ordered]@{ actions=$actions; queues=@(); commands=@(); websocketServers=@(); websocketClients=@(); timers=@() }
        version=24
        # Preserve the existing stable generator baseline; no alpha requirement.
        exportedFrom='1.0.4'; minimumVersion='1.0.0'
    }
    $jsonBytes = $utf8.GetBytes(($import | ConvertTo-Json -Depth 100 -Compress))
    $output = [IO.MemoryStream]::new()
    try {
        $prefix = [Text.Encoding]::ASCII.GetBytes('SBAE')
        $output.Write($prefix,0,$prefix.Length)
        $gzip = [IO.Compression.GZipStream]::new($output,[IO.Compression.CompressionMode]::Compress,$true)
        try { $gzip.Write($jsonBytes,0,$jsonBytes.Length) } finally { $gzip.Dispose() }
        $destination = if ($OutputPath) { [IO.Path]::GetFullPath($OutputPath) } else { Join-Path $OutputDirectory $bundle.File }
        [IO.Directory]::CreateDirectory((Split-Path -Parent $destination)) | Out-Null
        [IO.File]::WriteAllText($destination,[Convert]::ToBase64String($output.ToArray()),$utf8)
        Write-Host "Created: $destination"
    } finally { $output.Dispose() }
}
