$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'Create-UpdatePackage.ps1'),[ref]$null,[ref]$null)
$fn=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'New-FreakShowObsPackage'},$true)
if($null -eq $fn){throw 'Missing OBS package builder'}
. ([scriptblock]::Create($fn.Extent.Text))
Add-Type -AssemblyName System.IO.Compression.FileSystem
$fixture=Join-Path 'G:/ki/temp' ('freakshow-obs-package-'+[Guid]::NewGuid().ToString('N'))
try {
 $plugin=Join-Path $fixture 'obs-plugin';$build=Join-Path $fixture 'build';$out=Join-Path $fixture 'out'
 [void][IO.Directory]::CreateDirectory($plugin);[void][IO.Directory]::CreateDirectory($build);[void][IO.Directory]::CreateDirectory($out)
 foreach($name in @('freakshow-obs.c','Build.ps1','Read-PE.ps1','README.txt','COPYING')){[IO.File]::WriteAllText((Join-Path $plugin $name),'fixture '+$name)}
 $dll=Join-Path $build 'freakshow-obs.dll';[IO.File]::WriteAllBytes($dll,[byte[]]@(77,90,1,2,3))
 $report=@{schema=1;sdk=@{version='33.0.3';commit='test'};compiler=@{version='0.15.2'};source=@{sha256=(Get-FileHash (Join-Path $plugin 'freakshow-obs.c')).Hash};result=@{sha256=(Get-FileHash $dll).Hash}}
 $report|ConvertTo-Json -Depth 6|Set-Content (Join-Path $build 'build-report.json')
 $result=New-FreakShowObsPackage -Root $fixture -BuildDirectory $build -OutputDirectory $out -AppVersion '1.5.7'
 $zip=[IO.Compression.ZipFile]::OpenRead($result.path)
 try{$entries=@($zip.Entries|ForEach-Object{$_.FullName -replace '\\','/'})
  foreach($required in @('obs-plugins/64bit/freakshow-obs.dll','README.txt','COPYING','source/freakshow-obs.c','source/Read-PE.ps1','BUILD-INFO.json')){if($entries -notcontains $required){throw "Missing package entry: $required"}}
  if(@($entries|Where-Object{$_ -match 'config|profile|build-report'}).Count){throw 'Private/local build files included'}
 }finally{$zip.Dispose()}
 [IO.File]::AppendAllText((Join-Path $plugin 'freakshow-obs.c'),'changed')
 $rejected=$false;try{New-FreakShowObsPackage -Root $fixture -BuildDirectory $build -OutputDirectory $out -AppVersion '1.5.7'|Out-Null}catch{$rejected=$true}
 if(-not $rejected){throw 'Stale source artifact accepted'}
 Write-Host 'OBS package content and stale-source rejection: OK'
}finally{
 if([IO.Directory]::Exists($fixture) -and [IO.Path]::GetFullPath($fixture).StartsWith('G:\ki\temp\freakshow-obs-package-',[StringComparison]::OrdinalIgnoreCase)){Remove-Item -LiteralPath $fixture -Recurse -Force}
}
