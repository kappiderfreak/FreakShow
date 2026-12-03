$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$fixture=Join-Path 'G:/ki/temp' ('freakshow-program-host-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory((Join-Path $fixture 'data/config'))
$environmentBefore=$env:FREAKSHOW_CONTENT_ROOT
$alias=$fixture+'-alias'
function Check($condition,$message){if(-not $condition){throw $message}}
try {
  $compiler=Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
  $assembly=Join-Path $fixture 'HostPreferences.dll'
  $references=@('System.dll','System.Core.dll','System.Drawing.dll','System.Windows.Forms.dll','System.Web.Extensions.dll','C:/Windows/Microsoft.NET/assembly/GAC_MSIL/System.Management.Automation/v4.0_3.0.0.0__31bf3856ad364e35/System.Management.Automation.dll',(Join-Path $root 'Microsoft.Web.WebView2.Core.dll'),(Join-Path $root 'Microsoft.Web.WebView2.WinForms.dll'))
  $compileArgs=@('/nologo','/target:library','/platform:x64',('/out:'+$assembly))
  foreach($reference in $references){$compileArgs+=('/reference:'+$reference)}
  $compileArgs+=@((Join-Path $root 'Host.cs'),(Join-Path $root 'UpdateService.cs'),(Join-Path $root 'ObsConnection.cs'),(Join-Path $root 'VersionInfo.cs'))
  & $compiler $compileArgs
  if($LASTEXITCODE -ne 0){throw 'Host preferences compile failed'}
  $compiled=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($assembly))
  $compiled.GetType('HostLog',$true).GetField('FilePath',[Reflection.BindingFlags]'Static,Public').SetValue($null,(Join-Path $fixture 'fixture.log'))
  $program=$compiled.GetType('Program',$true)
  $flags=[Reflection.BindingFlags]'Static,NonPublic'
  $resolve=$program.GetMethod('ResolveContentRoot',$flags)
  $delay=$program.GetMethod('ReadStartupDelaySeconds',$flags)
  $next=Join-Path $fixture "Bob's & Media";[void][IO.Directory]::CreateDirectory($next)
  [IO.File]::WriteAllText((Join-Path $fixture 'data/config/content-root.json'),(@{path=$next}|ConvertTo-Json -Compress))
  [IO.File]::WriteAllText((Join-Path $fixture 'FreakShow.config.json'),'{"ContentRoot":"OldContent"}')
  $env:FREAKSHOW_CONTENT_ROOT=Join-Path $fixture 'EnvironmentContent'
  $actual=$resolve.Invoke($null,@([string[]]@('--autostart','--content-root',(Join-Path $fixture 'TaskFallback')),[string]$fixture))
  Check ($actual -eq $next) 'Selected root not applied at next Windows start'
  New-Item -ItemType Junction -Path $alias -Target $fixture|Out-Null
  try{
    $aliasContent=Join-Path $alias "Bob's & Media"
    [IO.File]::WriteAllText((Join-Path $alias 'data/config/content-root.json'),(@{path=$aliasContent}|ConvertTo-Json -Compress))
    $actual=$resolve.Invoke($null,@([string[]]@('--autostart'),[string]$alias))
    Check ($actual -eq $aliasContent) 'Trusted installation alias was rejected by the host'
  }finally{[IO.Directory]::Delete($alias)}
  [IO.File]::WriteAllText((Join-Path $fixture 'data/config/content-root.json'),(@{path=$next}|ConvertTo-Json -Compress))
  $explicit=Join-Path $fixture 'ExplicitContent'
  $actual=$resolve.Invoke($null,@([string[]]@('--content-root',$explicit),[string]$fixture))
  Check ($actual -eq $explicit) 'Explicit one-off CLI root changed'
  [IO.File]::WriteAllText((Join-Path $fixture 'data/config/program-settings.json'),'{"startup":{"delaySeconds":25}}')
  Check ($delay.Invoke($null,@([string]$fixture)) -eq 25) 'Startup delay not read'
  [IO.File]::WriteAllText((Join-Path $fixture 'data/config/program-settings.json'),'{"startup":{"delaySeconds":"bad"}}')
  Check ($delay.Invoke($null,@([string]$fixture)) -eq 0) 'Invalid startup delay not rejected'
  [IO.File]::WriteAllText((Join-Path $fixture 'data/config/content-root.json'),'{"path":"\\\\untrusted\\share"}')
  $actual=$resolve.Invoke($null,@([string[]]@('--autostart'),[string]$fixture))
  Check ($actual -eq $env:FREAKSHOW_CONTENT_ROOT) 'Untrusted root was accepted'
  $unavailable=Join-Path $fixture 'missing-drive-folder'
  [IO.File]::WriteAllText((Join-Path $fixture 'data/config/content-root.json'),(@{path=$unavailable}|ConvertTo-Json -Compress))
  $actual=$resolve.Invoke($null,@([string[]]@('--autostart'),[string]$fixture))
  Check ($actual -eq $env:FREAKSHOW_CONTENT_ROOT -and [IO.File]::ReadAllText((Join-Path $fixture 'fixture.log')).Contains('Reconnect its drive')) 'Unavailable selected root did not log an actionable fallback'
  $until=$program.GetField('startupDelayUntil',$flags)
  $toggle=$program.GetMethod('NextOutputToggleTarget',$flags)
  $cancel=$program.GetMethod('CancelStartupDelay',$flags)
  $until.SetValue($null,[DateTime]::UtcNow.AddMinutes(2))
  Check ($toggle.Invoke($null,@($true)) -eq $true -and $toggle.Invoke($null,@($false)) -eq $true) 'Hotkey did not turn on the effectively disabled delayed output'
  $cancel.Invoke($null,@())|Out-Null
  Check ($toggle.Invoke($null,@($true)) -eq $false) 'Hotkey no longer toggles normal enabled output off'
  # Exercise the actual production WinForms wait method without a WebView, tray,
  # shown window or application startup. Closing must finish, not cancel/fault.
  $hostSource=[IO.File]::ReadAllText((Join-Path $root 'Host.cs'))
  $start=$hostSource.IndexOf('    private System.Threading.Tasks.Task WaitForStartupDelayAsync()')
  $end=$hostSource.IndexOf('    private async System.Threading.Tasks.Task CheckForUpdatesAsync',$start)
  $waitMethod=$hostSource.Substring($start,$end-$start)
  $harness=@'
using System;
using System.IO;
using System.Threading.Tasks;
using System.Windows.Forms;
internal static class Program {
 public static int StartupDelayRemainingMilliseconds { get { return 60000; } }
 public static void CancelStartupDelay() {}
 [STAThread] public static int Main() {
  using(var form=new DelayFixture()) {
   Task wait=form.StartWait();form.FinishForTest();
   if(wait.Status!=TaskStatus.RanToCompletion || !form.ClosingForTest) throw new Exception("Closing delayed startup faulted or remained pending");
  }
  return 0;
 }
}
internal sealed class DelayFixture:Form {
 private bool shuttingDown;
 public bool ClosingForTest {get{return shuttingDown;}}
 public Task StartWait(){return WaitForStartupDelayAsync();}
 public void FinishForTest(){OnFormClosed(new FormClosedEventArgs(CloseReason.ApplicationExitCall));}
__METHOD__
}
'@
  $harnessFile=Join-Path $fixture 'DelayFixture.cs';$harnessExe=Join-Path $fixture 'DelayFixture.exe'
  [IO.File]::WriteAllText($harnessFile,$harness.Replace('__METHOD__',$waitMethod))
  & $compiler /nologo /target:exe ('/out:'+$harnessExe) /reference:System.dll /reference:System.Windows.Forms.dll /reference:System.Drawing.dll $harnessFile
  if($LASTEXITCODE -ne 0){throw 'Startup cancellation fixture compile failed'}
  & $harnessExe
  if($LASTEXITCODE -ne 0){throw 'Startup cancellation fixture failed'}
  Write-Host 'PASS .NET Framework host compile, selected root on restart, CLI fallback, startup delay'
} finally {
  $env:FREAKSHOW_CONTENT_ROOT=$environmentBefore
  if([IO.Directory]::Exists($alias)){[IO.Directory]::Delete($alias)}
  $full=[IO.Path]::GetFullPath($fixture)
  if($full.StartsWith([IO.Path]::GetFullPath('G:/ki/temp')+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $full)){Remove-Item -LiteralPath $full -Recurse -Force}
}
