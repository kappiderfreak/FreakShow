$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$bridge = Get-Content -LiteralPath (Join-Path $root 'EmbeddedBridge.ps1') -Raw
$tokens=$null; $errors=$null
$ast=[Management.Automation.Language.Parser]::ParseInput($bridge,[ref]$tokens,[ref]$errors)
foreach($name in @('Get-SafeGroupFolderName','Get-ImagesContentRoot','Get-SafeRootName','Rename-ImageGroupFolder','Sync-EffectFilesFromItems')) {
  $function = $ast.Find({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name},$true)
  . ([scriptblock]::Create($function.Extent.Text))
}
$fixture = Join-Path 'G:/ki/temp' ('freakshow-media-test-'+[Guid]::NewGuid().ToString('N'))
$ContentRoot = Join-Path $fixture 'Content'
function Check($condition,$message) { if(-not $condition){throw $message} }
try {
  $group=Join-Path $ContentRoot 'images/Group_A'
  [void][IO.Directory]::CreateDirectory($group)
  [IO.File]::WriteAllText((Join-Path $group 'image.png'),'original image')
  $same=Rename-ImageGroupFolder ([pscustomobject]@{oldName='Group A';newName='Group_A';root='images'}) | ConvertFrom-Json
  Check $same.ok 'Equivalent folder rename failed'
  Check ([IO.File]::Exists((Join-Path $group 'image.png'))) 'Equivalent sanitized group names deleted the image directory'
  Check ([IO.File]::ReadAllText((Join-Path $group 'image.png')) -eq 'original image') 'Equivalent rename changed the file'
  Write-Host 'PASS equivalent group names preserve all files'

  $old=Join-Path $ContentRoot 'images/old'
  $new=Join-Path $ContentRoot 'images/new'
  [void][IO.Directory]::CreateDirectory((Join-Path $old 'nested'))
  [void][IO.Directory]::CreateDirectory($new)
  [IO.File]::WriteAllText((Join-Path $old 'top.png'),'top')
  [IO.File]::WriteAllText((Join-Path $old 'nested/private.png'),'nested')
  $result=Rename-ImageGroupFolder ([pscustomobject]@{oldName='old';newName='new';root='images'}) | ConvertFrom-Json
  Check (-not $result.ok) 'Merge with nested folders must be rejected before files move'
  Check ([IO.File]::Exists((Join-Path $old 'top.png'))) 'Failed merge moved files'
  Check ([IO.File]::Exists((Join-Path $old 'nested/private.png'))) 'Failed merge deleted nested files'
  Write-Host 'PASS nested directory merge preserves original files'

  $renamed=Rename-ImageGroupFolder ([pscustomobject]@{oldName='old';newName='fresh';root='images'}) | ConvertFrom-Json
  Check $renamed.ok 'Ordinary directory rename failed'
  Check ([IO.File]::Exists((Join-Path $ContentRoot 'images/fresh/nested/private.png'))) 'Ordinary rename lost nested files'
  Write-Host 'PASS ordinary rename carries nested files'

  $outside=Join-Path $fixture 'outside'
  [void][IO.Directory]::CreateDirectory($outside)
  [IO.File]::WriteAllText((Join-Path $outside 'outside.json'),'preserved')
  $script="var config={rewardTitle:'old',videoPath:'old.mp4',volume:1.0}; function playVideo(){}; var eventName='General.Custom';"
  [IO.File]::WriteAllText((Join-Path $outside 'effect.js'),$script)
  Sync-EffectFilesFromItems @([pscustomobject]@{id='outside';sourceFile='../outside/effect.js';name='changed';trigger='changed';videoPath='new.mp4';volume=50}) @{}
  Check ([IO.File]::ReadAllText((Join-Path $outside 'outside.json')) -eq 'preserved') 'Effect synchronization wrote outside Content'
  Check ([IO.File]::ReadAllText((Join-Path $outside 'effect.js')) -eq $script) 'Effect synchronization rewrote an external script'
  $inside=Join-Path $ContentRoot 'effect'
  [void][IO.Directory]::CreateDirectory($inside)
  [IO.File]::WriteAllText((Join-Path $inside 'effect.js'),$script)
  Sync-EffectFilesFromItems @([pscustomobject]@{id='inside';sourceFile='effect/effect.js';name='changed';trigger='changed';videoPath='new.mp4';volume=50}) @{}
  Check ([IO.File]::Exists((Join-Path $inside 'effect.json'))) 'Valid effect synchronization stopped working'
  Check ([IO.File]::ReadAllText((Join-Path $inside 'effect.js')).Contains("rewardTitle: 'changed'")) 'Valid effect script not synchronized'
  Write-Host 'PASS effect synchronization stays within Content'

  # Execute the actual deletion route body with only its HTTP response boundary replaced.
  $routeStart=$bridge.IndexOf("    if (`$method -eq 'POST' -and (`$path -eq '/video-delete'")
  $route=$bridge.Substring($routeStart,$bridge.IndexOf("    if (`$method -eq 'GET' -and `$path -eq '/emote-rain-extended.js')",$routeStart)-$routeStart)
  function Test-ControlToken { param($Headers) return $true }
  function Read-RequestBody { param($Reader,$Length) return $script:requestBody }
  function Write-HttpResponse { param($Stream,$StatusCode,$Reason,$Body) $script:responseCode=$StatusCode }
  $method='POST';$path='/video-delete';$headers=@{};$stream=$null;$reader=$null;$contentLength=1
  $shared=Join-Path $ContentRoot 'media/videos'
  [void][IO.Directory]::CreateDirectory($shared)
  [IO.File]::WriteAllText((Join-Path $shared 'one.mp4'),'one')
  [IO.File]::WriteAllText((Join-Path $shared 'two.mp4'),'two')
  $script:requestBody='{"videoPath":"media/videos/one.mp4"}'
  & ([scriptblock]::Create('do {'+$route+'} while ($false)'))
  Check ($responseCode -eq 200) 'Video deletion failed'
  Check (-not [IO.File]::Exists((Join-Path $shared 'one.mp4'))) 'Selected video was not removed'
  Check ([IO.File]::Exists((Join-Path $shared 'two.mp4'))) 'Deleting one video removed its shared directory'
  Write-Host 'PASS video deletion preserves neighboring videos'
  [IO.File]::WriteAllText((Join-Path $shared 'effect.js'),'effect')
  [IO.File]::WriteAllText((Join-Path $shared 'one.mp4'),'one')
  $script:requestBody='{"sourceFile":"media/videos/effect.js","videoPath":"../outside/outside.json"}'
  & ([scriptblock]::Create('do {'+$route+'} while ($false)'))
  Check ($responseCode -eq 400) 'External second path was not rejected'
  Check ([IO.File]::Exists((Join-Path $shared 'effect.js'))) 'First file deleted before validating second path'
  $script:requestBody='{"sourceFile":"media/videos/effect.js","videoPath":"media/videos/one.mp4"}'
  & ([scriptblock]::Create('do {'+$route+'} while ($false)'))
  Check ($responseCode -eq 200) 'Effect pair deletion failed'
  Check (-not [IO.File]::Exists((Join-Path $shared 'effect.js'))) 'Effect script remained'
  Check (-not [IO.File]::Exists((Join-Path $shared 'one.mp4'))) 'Effect video remained'
  Check ([IO.File]::Exists((Join-Path $shared 'two.mp4'))) 'Effect pair deletion removed neighboring file'
  Write-Host 'PASS effect pair validates both paths before deletion'
} finally {
  $full=[IO.Path]::GetFullPath($fixture)
  if($full.StartsWith([IO.Path]::GetFullPath('G:/ki/temp')+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $full)) { Remove-Item -LiteralPath $full -Recurse -Force }
}
