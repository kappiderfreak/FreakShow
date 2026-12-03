$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$scratch = Join-Path ([IO.Path]::GetTempPath()) ('FreakShow-startup-test-' + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
$OverlayExePath = Join-Path $scratch 'installed\FreakShow.exe'
[void][IO.Directory]::CreateDirectory((Split-Path -Parent $OverlayExePath))
[IO.File]::WriteAllText($OverlayExePath, '')
$ContentRoot = 'G:\Media Files\'
$EmbeddedHost = $true
$user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$script:tasks = @{}
$script:registrations = 0
$script:failRegistration = $false
$failures = [Collections.Generic.List[string]]::new()

# Replace only scheduler/Run-key boundaries. Never register or run a real task.
function Get-ScheduledTask { param($TaskName, $TaskPath, $ErrorAction) @($script:tasks.Values | Where-Object { $_.TaskName -like $TaskName }) }
function New-ScheduledTaskAction { param($Execute, $Argument, $WorkingDirectory) [pscustomobject]@{Execute=$Execute; Arguments=$Argument; WorkingDirectory=$WorkingDirectory} }
function New-ScheduledTaskTrigger { param([switch]$AtLogOn, $User) [pscustomobject]@{UserId=$User} }
function New-ScheduledTaskPrincipal { param($UserId, $LogonType, $RunLevel) [pscustomobject]@{UserId=$UserId; LogonType=$LogonType; RunLevel=$RunLevel} }
function New-ScheduledTaskSettingsSet { param([switch]$AllowStartIfOnBatteries, [switch]$DontStopIfGoingOnBatteries, [switch]$StartWhenAvailable, $MultipleInstances, $ExecutionTimeLimit) [pscustomobject]@{MultipleInstances=$MultipleInstances; ExecutionTimeLimit=$ExecutionTimeLimit} }
function Register-ScheduledTask {
  param($TaskName, $TaskPath, $Action, $Trigger, $Principal, $Settings, [switch]$Force, $ErrorAction)
  if ($script:failRegistration) { throw 'simulated scheduler failure' }
  $script:registrations++
  $script:tasks[$TaskName] = [pscustomobject]@{TaskName=$TaskName; State='Ready'; Actions=@($Action); Principal=$Principal; Triggers=@($Trigger); Settings=$Settings}
}
function Unregister-ScheduledTask { param($TaskName, $TaskPath, $Confirm, $ErrorAction) $script:tasks.Remove($TaskName) }
function Get-ItemProperty { param($LiteralPath, $Name, $ErrorAction) throw 'No legacy Run entry in fixture' }
function Assert($condition, [string]$message) { if (-not $condition) { throw $message } }
function Case([string]$name, [scriptblock]$body) {
  $script:tasks = @{}; $script:registrations = 0; $script:failRegistration = $false
  try { & $body; Write-Host ('PASS ' + $name) } catch { $failures.Add($name + ' - ' + $_.Exception.Message); Write-Host ('FAIL ' + $failures[$failures.Count-1]) }
}
function TaskFixture($name, $exe, $state='Ready', $owner=$user) {
  $script:tasks[$name] = [pscustomobject]@{TaskName=$name; State=$state; Actions=@([pscustomobject]@{Execute=$exe; Arguments='old'; WorkingDirectory='old'}); Principal=[pscustomobject]@{UserId=$owner}}
}
try {
  $bridge = Get-Content -LiteralPath (Join-Path $root 'EmbeddedBridge.ps1') -Raw
  $start = $bridge.IndexOf('# ---- Autostart mit Windows')
  $end = $bridge.IndexOf('# Beim Herunterfahren', $start)
  . ([scriptblock]::Create($bridge.Substring($start, $end-$start)))
  Case 'first start preserves opt-in' {
    Initialize-FreakShowAutostart
    Assert ($registrations -eq 0) 'Autostart unexpectedly enabled'
  }
  Case 'moved legacy installation is repaired after successful registration' {
    TaskFixture 'FreakShowOverlay' (Join-Path $scratch 'missing\FreakShow.exe')
    Initialize-FreakShowAutostart
    Assert ($registrations -eq 1) 'Stale enabled task was not repaired'
    Assert (-not $tasks.ContainsKey('FreakShowOverlay')) 'Old task remained'
    Assert ($tasks[$AutostartTaskName].Actions[0].Execute -eq $OverlayExePath) 'Wrong executable'
    Assert ($tasks[$AutostartTaskName].Principal.RunLevel -eq 'Highest') 'No highest privileges'
    Assert ($tasks[$AutostartTaskName].Principal.LogonType -eq 'Interactive') 'Wrong logon session'
  }
  Case 'moved hashed installation is repaired' {
    TaskFixture 'FreakShowOverlay-0123456789ABCDEF' (Join-Path $scratch 'missing\FreakShow.exe')
    Initialize-FreakShowAutostart
    Assert ($registrations -eq 1) 'Hashed stale task was not repaired'
  }
  Case 'disabled installation remains disabled' {
    TaskFixture $AutostartTaskName $OverlayExePath 'Disabled'
    Initialize-FreakShowAutostart
    Assert ($registrations -eq 0) 'Disabled task re-enabled'
  }
  Case 'healthy task retains its fallback during a one-off manual folder override' {
    TaskFixture $AutostartTaskName $OverlayExePath
    $tasks[$AutostartTaskName].Principal | Add-Member RunLevel 'Highest'
    $tasks[$AutostartTaskName].Principal | Add-Member LogonType 'Interactive'
    $tasks[$AutostartTaskName].Actions[0].Arguments='--autostart --content-root "G:\original-content"'
    $tasks[$AutostartTaskName].Actions[0].WorkingDirectory=Split-Path -Parent $OverlayExePath
    Initialize-FreakShowAutostart
    Assert ($registrations -eq 0) 'One-off override rewrote an existing task'
    Assert ($tasks[$AutostartTaskName].Actions[0].Arguments.Contains('original-content')) 'Saved fallback lost'
  }
  Case 'task with insufficient privileges is repaired' {
    TaskFixture $AutostartTaskName $OverlayExePath
    $tasks[$AutostartTaskName].Actions[0].Arguments='--autostart --content-root "G:\original-content"'
    $tasks[$AutostartTaskName].Actions[0].WorkingDirectory=Split-Path -Parent $OverlayExePath
    $tasks[$AutostartTaskName].Principal | Add-Member RunLevel 'Limited'
    $tasks[$AutostartTaskName].Principal | Add-Member LogonType 'Interactive'
    Initialize-FreakShowAutostart
    Assert ($registrations -eq 1) 'Limited task not repaired'
    Assert ($tasks[$AutostartTaskName].Principal.RunLevel -eq 'Highest') 'Repaired task is still limited'
  }
  Case 'disconnected drives and network shares are not stale installs' {
    TaskFixture 'FreakShowOverlay-0123456789ABCDEF' 'Z:\not-mounted\FreakShow.exe'
    TaskFixture 'FreakShowOverlay-FEDCBA9876543210' '\\offline-freakshow-test\share\FreakShow.exe'
    Initialize-FreakShowAutostart
    Assert ($registrations -eq 0) 'Offline installation was replaced'
  }
  Case 'other live installation and other user are preserved' {
    $live = Join-Path $scratch 'live\FreakShow.exe'
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $live)); [IO.File]::WriteAllText($live, '')
    TaskFixture 'FreakShowOverlay-0123456789ABCDEF' $live
    TaskFixture 'FreakShowOverlay-FEDCBA9876543210' (Join-Path $scratch 'missing\FreakShow.exe') 'Ready' 'S-1-5-18'
    Initialize-FreakShowAutostart
    Assert ($registrations -eq 0) 'Unrelated task changed'
  }
  Case 'failed registration retains existing task' {
    TaskFixture 'FreakShowOverlay' (Join-Path $scratch 'missing\FreakShow.exe')
    $script:failRegistration = $true
    Assert (-not (Set-AutostartState -Enabled $true)) 'Failure was hidden'
    Assert ($tasks.ContainsKey('FreakShowOverlay')) 'Old task deleted before successful replacement'
  }
  Case 'autostart argument uses fallback marker and escapes trailing backslash' {
    Assert (Set-AutostartState -Enabled $true) 'Registration failed'
    $arguments = $tasks[$AutostartTaskName].Actions[0].Arguments
    Assert ($arguments -eq '--autostart --content-root "G:\Media Files\\"') ('Incorrect command line ' + $arguments)
  }

  # Compile the actual resolver, without starting WinForms or the embedded bridge.
  $hostSource = Get-Content -LiteralPath (Join-Path $root 'Host.cs') -Raw
  $resolver = $hostSource.Substring($hostSource.IndexOf('    private static string ResolveContentRoot('))
  $resolver = $resolver.Substring(0, $resolver.IndexOf('    private static void EnsureHtmlOverlayFolder'))
  $normalize = $hostSource.Substring($hostSource.IndexOf('    private static string Normalize('))
  $normalize = $normalize.Substring(0, $normalize.LastIndexOf('}'))
  Add-Type -ReferencedAssemblies 'System.Web.Extensions.dll' -TypeDefinition ('using System; using System.IO; using System.Collections.Generic; using System.Web.Script.Serialization; using System.Text.RegularExpressions; public static class StartupRootFixture { public static string Resolve(string[] args, string dir) { return ResolveContentRoot(args, dir); } ' + $resolver + $normalize + '} internal static class HostLog { public static void Write(string s) {} }')
  $savedEnv = $env:FREAKSHOW_CONTENT_ROOT
  try {
    Remove-Item Env:FREAKSHOW_CONTENT_ROOT -ErrorAction SilentlyContinue
    [IO.File]::WriteAllText((Join-Path $scratch 'FreakShow.config.json'), '{"ContentRoot":"new-content"}')
    Case 'autostart loads current configuration before captured fallback' {
      $actual = [StartupRootFixture]::Resolve(@('--autostart','--content-root','old-content'), $scratch)
      Assert ($actual -eq (Join-Path $scratch 'new-content')) 'Captured folder overrides current config'
    }
    Case 'manual content override retains priority' {
      $actual = [StartupRootFixture]::Resolve(@('--content-root','manual-content'), $scratch)
      Assert ($actual -eq (Join-Path $scratch 'manual-content')) 'Manual override ignored'
    }
    Case 'autostart retains custom fallback without configuration' {
      [IO.File]::Delete((Join-Path $scratch 'FreakShow.config.json'))
      $actual = [StartupRootFixture]::Resolve(@('--autostart','--content-root','fallback-content'), $scratch)
      Assert ($actual -eq (Join-Path $scratch 'fallback-content')) 'Custom fallback ignored'
    }
    Case 'first start resolves default Content before the directory exists' {
      Assert (-not [IO.Directory]::Exists((Join-Path $scratch 'Content'))) 'Fixture Content already exists'
      $actual = [StartupRootFixture]::Resolve(@(), $scratch)
      Assert ($actual -eq (Join-Path $scratch 'Content')) 'Default Content path missing'
    }
  } finally { $env:FREAKSHOW_CONTENT_ROOT = $savedEnv }
  if ($failures.Count) { throw ($failures.Count.ToString() + ' startup regressions failed') }
} finally {
  # Only this freshly created, named fixture directory is removed.
  if ([IO.Path]::GetFullPath($scratch).StartsWith([IO.Path]::GetTempPath(), [StringComparison]::OrdinalIgnoreCase)) { Remove-Item -LiteralPath $scratch -Recurse -Force }
}
