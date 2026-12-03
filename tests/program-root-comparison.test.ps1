$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'EmbeddedBridge.ps1'),[ref]$null,[ref]$null)
$fn=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-ProgramContentRootChanged'},$true)
if($null -eq $fn){throw 'Missing normalized media root comparison'}
. ([scriptblock]::Create($fn.Extent.Text))
if(Test-ProgramContentRootChanged 'G:/fixture/Content' 'G:\fixture\Content\'){throw 'Trailing separator incorrectly requires restart'}
if(Test-ProgramContentRootChanged '' 'G:\fixture\Content\'){throw 'No selection incorrectly requires restart'}
if(-not (Test-ProgramContentRootChanged 'G:/fixture/New' 'G:\fixture\Content\')){throw 'Changed folder was not recognized'}
if(-not (Test-ProgramContentRootChanged 'G:/fixture/New' '')){throw 'Staging without an active runtime must require restart'}
Write-Host 'Content-root comparison: OK'
