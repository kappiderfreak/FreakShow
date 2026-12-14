$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$source=[IO.File]::ReadAllText((Join-Path $root 'EmbeddedBridge.ps1'))
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$tokens,[ref]$errors)
$names=@('Get-ProgramSettingsPath','Get-ProgramInstallationRoot','Assert-ProgramWritePath','Assert-ProgramMediaDirectory','Assert-ProgramObject','ConvertTo-ProgramNumber','ConvertTo-ProgramBoolean','Normalize-ProgramSettings','Read-ProgramSettings','Save-ProgramSettings','Write-ProgramFilesTransaction','Normalize-ProgramBackupFiles','Get-ProgramBackup','Restore-ProgramBackup','Test-ProgramContentRootChanged','Set-ProgramContentRoot','Test-ObsRequestOrigin','Test-ProgramControlRequest','ConvertTo-SafeDouble','Clamp-Int','Build-ImageOverlayJson','Normalize-VideoOverlayItem','Escape-JsonString')
foreach($name in $names){$fn=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true);if($fn){. ([scriptblock]::Create($fn.Extent.Text))}}
$Port=18081
function Get-LocalMachineIps {return @('192.0.2.10')}
$fixture=Join-Path 'G:/ki/temp' ('freakshow-review-'+[guid]::NewGuid().ToString('N'))
$install=Join-Path $fixture 'installation';$alias=Join-Path $fixture 'alias';$outside=Join-Path $fixture 'outside'
$failures=[Collections.Generic.List[string]]::new()
function Check($condition,$message){if(-not $condition){throw $message}}
function Case($name,$body){$script:caseSkipped=$false;try{& $body;if(-not $script:caseSkipped){Write-Host ('PASS '+$name)}}catch{$failures.Add($name+': '+$_.Exception.Message);Write-Host ('FAIL '+$failures[$failures.Count-1])}}
function Read-OverlayLayersJson{return '{"order":["videos"]}'}
function Read-OutputAreasJson{return '{"areas":{"videos":{"local":true,"output":true}}}'}
function Get-NowMilliseconds{return [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()}
$script:OutputAreaNames=@('videos');$OverlayLayerKeys=@('videos')
try{
  [void][IO.Directory]::CreateDirectory((Join-Path $install 'data/config'))
  [void][IO.Directory]::CreateDirectory($outside)
  New-Item -ItemType Junction -Path $alias -Target $install | Out-Null
  $OverlayExePath=Join-Path $alias 'FreakShow.exe';$UiStatePath=Join-Path $alias 'data/config/ui-state.json'
  $VideoOverlaysPath=Join-Path $alias 'data/config/video-overlay-settings.json'
  $SettingsPath=Join-Path $alias 'data/config/emote-rain-settings.json';$ImageOverlaysPath=Join-Path $alias 'data/config/image-overlays.json'
  Case 'trusted installation junction permits settings writes' {Save-ProgramSettings ('{"audio":{"volume":22}}'|ConvertFrom-Json)|Out-Null;Check ([IO.File]::Exists((Join-Path $install 'data/config/program-settings.json'))) 'Write did not reach trusted installation'}
  Case 'media directory below trusted installation alias is permitted' {
    [void][IO.Directory]::CreateDirectory((Join-Path $install 'Content'))
    $result=Set-ProgramContentRoot (Join-Path $alias 'Content')
    Check $result.ok 'Trusted installation alias was rejected as media root'
  }
  Case 'empty original survives transaction rollback' {
    $OverlayExePath=Join-Path $install 'FreakShow.exe';$UiStatePath=Join-Path $install 'data/config/ui-state.json'
    $a=Join-Path $install 'data/config/empty.json';$b=Join-Path $install 'data/config/locked.json'
    [IO.File]::WriteAllBytes($a,[byte[]]@());[IO.File]::WriteAllText($b,'original')
    $lock=[IO.File]::Open($b,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try{$failed=$false;try{Write-ProgramFilesTransaction ([ordered]@{$a='replacement';$b='new'})}catch{$failed=$true};Check $failed 'Locked write unexpectedly succeeded'}finally{$lock.Dispose()}
    Check ([IO.File]::Exists($a) -and ([IO.FileInfo]$a).Length -eq 0) 'Empty file removed during rollback'
  }
  Case 'export omits absolute bubble path and incomplete video with warnings' {
    [IO.File]::WriteAllText($VideoOverlaysPath,'{"items":[{"id":"valid","videoPath":"media/a.mp4","bubbleReadFromFile":true,"bubbleTextFile":"C:\\private\\text.txt"},{"id":"draft","videoPath":""}]}')
    $backup=Get-ProgramBackup
    Check ($backup.files.'video-overlay-settings.json'.items.Count -eq 1) 'Incomplete video not omitted'
    Check (-not $backup.files.'video-overlay-settings.json'.items[0].bubbleTextFile) 'Absolute bubble path exported'
    Check ($backup.warnings.Count -ge 2) 'Exact export omission warnings missing'
    Check (($backup|ConvertTo-Json -Depth 40) -notmatch 'C:\\\\private') 'Warning leaked omitted path'
    Check ([IO.File]::ReadAllText($VideoOverlaysPath).Contains('C:\\private')) 'Export mutated the original absolute file reference'
    $foreign=$backup|ConvertTo-Json -Depth 40|ConvertFrom-Json
    $foreign.files.'video-overlay-settings.json'.items[0].bubbleTextFile='C:\untrusted\file.txt'
    $rejected=$false;try{Restore-ProgramBackup $foreign|Out-Null}catch{$rejected=$true}
    Check $rejected 'Tolerant export weakened absolute-path rejection on restore'
    Restore-ProgramBackup $backup|Out-Null
  }
  Case 'program requests reject a foreign or missing Host header' {
    $Port=18181
    Check (-not (Test-ProgramControlRequest @{'x-kappi-token'='ok';host='attacker.invalid:18181'} '127.0.0.1' 'ok')) 'Foreign Host accepted'
    Check (-not (Test-ProgramControlRequest @{'x-kappi-token'='ok'} '127.0.0.1' 'ok')) 'Missing Host accepted'
    Check (Test-ProgramControlRequest @{'x-kappi-token'='ok';host='localhost:18181'} '127.0.0.1' 'ok') 'Actual local Host rejected'
  }
  Case 'config subtree junction cannot redirect writes' {
    $danger=Join-Path $install 'data/config/redirect'
    New-Item -ItemType Junction -Path $danger -Target $outside|Out-Null
    $failed=$false;try{Write-ProgramFilesTransaction ([ordered]@{(Join-Path $danger 'secret.json')='never'})}catch{$failed=$true}
    Check ($failed -and -not [IO.File]::Exists((Join-Path $outside 'secret.json'))) 'Config junction redirected write'
    Remove-Item -LiteralPath $danger -Force
  }
  Case 'config directory junction cannot redirect writes' {
    $isolated=Join-Path $fixture 'isolated-install';[void][IO.Directory]::CreateDirectory((Join-Path $isolated 'data'))
    $link=Join-Path $isolated 'data/config';New-Item -ItemType Junction -Path $link -Target $outside|Out-Null
    $OverlayExePath=Join-Path $isolated 'FreakShow.exe';$UiStatePath=Join-Path $link 'ui-state.json'
    try{$failed=$false;try{Save-ProgramSettings ('{"audio":{"volume":1}}'|ConvertFrom-Json)|Out-Null}catch{$failed=$true};Check ($failed -and -not [IO.File]::Exists((Join-Path $outside 'program-settings.json'))) 'Config root junction redirected settings'}finally{[IO.Directory]::Delete($link)}
  }
  Case 'config file symlink cannot redirect writes' {
    $isolated=Join-Path $fixture 'file-link-install';[void][IO.Directory]::CreateDirectory((Join-Path $isolated 'data/config'))
    $target=Join-Path $outside 'public-fixture.json';[IO.File]::WriteAllText($target,'{}')
    $link=Join-Path $isolated 'data/config/program-settings.json'
    try{New-Item -ItemType SymbolicLink -Path $link -Target $target|Out-Null}catch{
      if($_.Exception.Message -match 'Administrator|privilege|Berechtigung'){$script:caseSkipped=$true;Write-Host ('SKIP config file symlink: '+$_.Exception.Message);return}
      throw
    }
    $OverlayExePath=Join-Path $isolated 'FreakShow.exe';$UiStatePath=Join-Path $isolated 'data/config/ui-state.json'
    try{$failed=$false;try{Save-ProgramSettings ('{"audio":{"volume":1}}'|ConvertFrom-Json)|Out-Null}catch{$failed=$true};Check ($failed -and [IO.File]::ReadAllText($target) -eq '{}') 'Config file symlink redirected settings'}finally{[IO.File]::Delete($link)}
  }
  if($failures.Count){throw ($failures.Count.ToString()+' review regressions failed')}
}finally{
  # Remove our junctions themselves before the ordinary fixture tree; never recurse across them.
  foreach($link in @((Join-Path $install 'data/config/redirect'),$alias)){if(Test-Path -LiteralPath $link){[IO.Directory]::Delete($link)}}
  $full=[IO.Path]::GetFullPath($fixture)
  if($full.StartsWith([IO.Path]::GetFullPath('G:/ki/temp')+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $full)){Remove-Item -LiteralPath $full -Recurse -Force}
}
