$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$temp=Join-Path 'G:/ki/temp' ('freakshow-obs-connection-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
try {
 $exe=Join-Path $temp 'obs-harness.exe'
 & 'C:/Windows/Microsoft.NET/Framework64/v4.0.30319/csc.exe' /nologo /target:exe /reference:System.dll /reference:System.Core.dll /reference:System.Web.Extensions.dll ('/out:'+$exe) (Join-Path $root 'ObsConnection.cs') (Join-Path $PSScriptRoot 'obs-connection-harness.cs')
 if($LASTEXITCODE -ne 0){throw 'OBS backend test compilation failed'}
 & node (Join-Path $PSScriptRoot 'obs-connection.runtime.cjs') $exe
 if($LASTEXITCODE -ne 0){throw 'OBS backend runtime tests failed'}
}finally{
 if([IO.Path]::GetFullPath($temp).StartsWith('G:\ki\temp\freakshow-obs-connection-',[StringComparison]::OrdinalIgnoreCase)){Remove-Item -LiteralPath $temp -Recurse -Force}
}
