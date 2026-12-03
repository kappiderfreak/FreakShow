$ErrorActionPreference='Stop'
$source=Get-Content -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'EmbeddedBridge.ps1') -Raw
$ast=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$null,[ref]$null)
$fn=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Write-ImageOverlaysJson'},$true)
. ([scriptblock]::Create($fn.Extent.Text))
function Build-ImageOverlayJson($value){return ($value|ConvertTo-Json -Compress)}
$fixture=Join-Path 'G:/ki/temp' ('freakshow-image-confirmation-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($fixture)
$ImageOverlaysPath=Join-Path $fixture 'images.json'
$incoming=[pscustomobject]@{images=@([pscustomobject]@{id='qa';name='Bild';x=10;y=20})}
$incoming.images[0].name='Gr'+[char]0x00F6+[char]0x00DF+'e'
$reply=Write-ImageOverlaysJson $incoming|ConvertFrom-Json
if(-not $reply.ok -or (Get-Content -LiteralPath $ImageOverlaysPath -Raw|ConvertFrom-Json).images[0].id -ne 'qa'){throw 'Successful image save not persisted'}
if((Get-Content -LiteralPath $ImageOverlaysPath -Raw|ConvertFrom-Json).images[0].name -ne $incoming.images[0].name){throw 'Image name changed during Windows PowerShell UTF8 roundtrip'}
$before=[IO.File]::ReadAllBytes($ImageOverlaysPath)
$lock=[IO.File]::Open($ImageOverlaysPath,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
$rejected=$false
try { try { [void](Write-ImageOverlaysJson $incoming) } catch { $rejected=$true } } finally { $lock.Dispose() }
if(-not $rejected){throw 'Image save falsely confirmed a locked destination'}
if([Convert]::ToBase64String($before) -ne [Convert]::ToBase64String([IO.File]::ReadAllBytes($ImageOverlaysPath))){throw 'Failed write damaged previous image configuration'}
if(@(Get-ChildItem -LiteralPath $fixture -Filter '*.tmp').Count){throw 'Failed write left temporary files'}
Write-Output 'PASS image save confirms actual persistence and preserves previous config on write failure'
