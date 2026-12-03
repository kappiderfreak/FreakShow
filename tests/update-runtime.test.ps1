$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$testRoot = Join-Path $root ('.update-test\runtime-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

# Compile the production sources for the same .NET Framework/C# version as Build.ps1.
# Only HostLog is replaced; no application, private configuration, or updater runs.
$harness = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

internal static class HostLog { public static void Write(string message) { } }

internal sealed class LoopbackResponse : IDisposable
{
    private readonly TcpListener listener = new TcpListener(IPAddress.Loopback, 0);
    private readonly Thread worker;
    private readonly byte[] body;
    private readonly bool stall;
    private readonly bool truncate;
    private TcpClient connection;
    public readonly ManualResetEvent PeerClosed = new ManualResetEvent(false);
    public readonly string Url;

    public LoopbackResponse(byte[] response, bool stallAfterHeaders, bool truncateBody = false)
    {
        body = response;
        stall = stallAfterHeaders;
        truncate = truncateBody;
        listener.Start();
        Url = "http://127.0.0.1:" + ((IPEndPoint)listener.LocalEndpoint).Port + "/update";
        worker = new Thread(Serve);
        worker.IsBackground = true;
        worker.Start();
    }

    private void Serve()
    {
        try
        {
            connection = listener.AcceptTcpClient();
            using (NetworkStream stream = connection.GetStream())
            {
                string headers = "";
                while (!headers.EndsWith("\r\n\r\n", StringComparison.Ordinal))
                {
                    int next = stream.ReadByte();
                    if (next < 0) return;
                    headers += (char)next;
                }
                if (body != null)
                {
                    byte[] responseHeaders = Encoding.ASCII.GetBytes("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: " + (stall || truncate ? body.Length + 100 : body.Length) + "\r\nConnection: close\r\n\r\n");
                    stream.Write(responseHeaders, 0, responseHeaders.Length);
                    stream.Write(body, 0, body.Length);
                    stream.Flush();
                }
                if (stall)
                {
                    while (stream.ReadByte() >= 0) { }
                    PeerClosed.Set();
                }
            }
        }
        catch (IOException) { PeerClosed.Set(); }
        catch (SocketException) { }
        catch (ObjectDisposedException) { }
        finally { if (connection != null) connection.Close(); }
    }

    public void Dispose()
    {
        listener.Stop();
        if (connection != null) connection.Close();
        worker.Join(2000);
        PeerClosed.Dispose();
    }
}

internal static class UpdateRuntimeTests
{
    [DllImport("shell32.dll", SetLastError = true)]
    private static extern IntPtr CommandLineToArgvW([MarshalAs(UnmanagedType.LPWStr)] string commandLine, out int count);
    [DllImport("kernel32.dll")]
    private static extern IntPtr LocalFree(IntPtr memory);
    private static int failures;

    private static void Assert(bool condition, string message)
    {
        if (!condition) throw new Exception(message);
    }

    private static void Test(string name, Action action)
    {
        try { action(); Console.WriteLine("PASS " + name); }
        catch (Exception ex) { failures++; Console.Error.WriteLine("FAIL " + name + ": " + ex.Message); }
    }

    // Internal overloads keep production deadlines fixed, while exercising exactly
    // the same real network/download paths with a short deadline in this test.
    private static Task InvokeWithDeadline(string method, object[] arguments)
    {
        Type[] types = method == "CheckAsync" ? new[] { typeof(int) } : new[] { typeof(UpdateManifest), typeof(string), typeof(int) };
        MethodInfo timed = typeof(UpdateService).GetMethod(method, BindingFlags.Static | BindingFlags.NonPublic, null, types, null);
        if (timed != null)
        {
            List<object> values = new List<object>(arguments);
            values.Add(200);
            return (Task)timed.Invoke(null, values.ToArray());
        }
        // Baseline reproduction: the old 15s WebRequest timeout must have expired
        // before reporting failure. Once the overload exists this takes <2s.
        return (Task)typeof(UpdateService).GetMethod(method, BindingFlags.Public | BindingFlags.Static).Invoke(null, arguments);
    }

    private static void AssertTimeout(Task operation, LoopbackResponse server)
    {
        bool hasDeadline = typeof(UpdateService).GetMethod("CheckAsync", BindingFlags.NonPublic | BindingFlags.Static, null, new[] { typeof(int) }, null) != null;
        int wait = hasDeadline ? 2000 : 17000;
        Assert(Task.WhenAny(operation, Task.Delay(wait)).GetAwaiter().GetResult() == operation, "request stayed pending past its deadline");
        try { operation.GetAwaiter().GetResult(); throw new Exception("request unexpectedly succeeded"); }
        catch (TimeoutException) { }
        Assert(server.PeerClosed.WaitOne(2000), "timed-out request did not close the network connection");
    }

    private static string Sha256(byte[] bytes)
    {
        using (SHA256 sha = SHA256.Create()) return BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-", "");
    }

    private static void AssertQuotedRoundTrip(string value)
    {
        MethodInfo quote = typeof(UpdateService).GetMethod("Quote", BindingFlags.Static | BindingFlags.NonPublic);
        string quoted = (string)quote.Invoke(null, new object[] { value });
        int count;
        IntPtr parsed = CommandLineToArgvW("probe.exe --target " + quoted + " --sentinel tail", out count);
        Assert(parsed != IntPtr.Zero, "CommandLineToArgvW failed");
        try
        {
            Assert(count == 5, "quoted argument swallowed or split following arguments: " + quoted);
            Assert(Marshal.PtrToStringUni(Marshal.ReadIntPtr(parsed, 2 * IntPtr.Size)) == (value ?? ""), "argument changed during Windows command-line parsing: " + quoted);
            Assert(Marshal.PtrToStringUni(Marshal.ReadIntPtr(parsed, 3 * IntPtr.Size)) == "--sentinel", "following option changed");
        }
        finally { LocalFree(parsed); }
    }

    public static int Main(string[] args)
    {
        string oldOverride = Environment.GetEnvironmentVariable("FREAKSHOW_UPDATE_MANIFEST_URL");
        try
        {
            Test("bridge startup probe cancels a stalled response", delegate
            {
                using (LoopbackResponse server = new LoopbackResponse(null, true))
                {
                    Task task = HostBridgeProbe.Run(server.Url);
                    Assert(Task.WhenAny(task, Task.Delay(1500)).GetAwaiter().GetResult() == task, "bridge startup probe stayed pending past its 500ms request deadline");
                    try { task.GetAwaiter().GetResult(); throw new Exception("unresponsive bridge unexpectedly passed health check"); }
                    catch (InvalidOperationException) { }
                    Assert(server.PeerClosed.WaitOne(1000), "bridge timeout did not close the network connection");
                }
            });
            Test("healthy bridge startup probe", delegate
            {
                using (LoopbackResponse server = new LoopbackResponse(Encoding.UTF8.GetBytes("{}"), false))
                {
                    Task task = HostBridgeProbe.Run(server.Url);
                    Assert(Task.WhenAny(task, Task.Delay(1500)).GetAwaiter().GetResult() == task, "healthy bridge health check stayed pending");
                    task.GetAwaiter().GetResult();
                }
            });
            Test("manifest stalls before response headers", delegate
            {
                using (LoopbackResponse server = new LoopbackResponse(null, true))
                {
                    Environment.SetEnvironmentVariable("FREAKSHOW_UPDATE_MANIFEST_URL", server.Url);
                    AssertTimeout(InvokeWithDeadline("CheckAsync", new object[0]), server);
                }
            });
            Test("healthy manifest", delegate
            {
                string json = "{\"version\":\"99.0.0\",\"packageUrl\":\"http://127.0.0.1/package.zip\",\"sha256\":\"" + new string('0', 64) + "\"}";
                using (LoopbackResponse server = new LoopbackResponse(Encoding.UTF8.GetBytes(json), false))
                {
                    Environment.SetEnvironmentVariable("FREAKSHOW_UPDATE_MANIFEST_URL", server.Url);
                    Task<UpdateManifest> task = UpdateService.CheckAsync();
                    Assert(Task.WhenAny(task, Task.Delay(3000)).GetAwaiter().GetResult() == task, "healthy manifest did not finish");
                    Assert(task.GetAwaiter().GetResult().version == "99.0.0", "manifest contents changed");
                }
            });
            Test("package stalls after partial response", delegate
            {
                string target = Path.Combine(args[0], "stalled-package");
                using (LoopbackResponse server = new LoopbackResponse(Encoding.UTF8.GetBytes("partial"), true))
                {
                    Environment.SetEnvironmentVariable("FREAKSHOW_UPDATE_MANIFEST_URL", server.Url);
                    UpdateManifest manifest = new UpdateManifest { version = "99.0.0", packageUrl = server.Url, sha256 = new string('0', 64) };
                    Directory.CreateDirectory(target);
                    AssertTimeout(InvokeWithDeadline("DownloadPackageAsync", new object[] { manifest, target }), server);
                }
                Assert(Directory.GetFiles(Path.Combine(target, "Updates"), "*.download").Length == 0, "timed-out package left a partial download");
            });
            Test("healthy package and checksum", delegate
            {
                byte[] package = Encoding.UTF8.GetBytes("isolated package payload");
                using (LoopbackResponse server = new LoopbackResponse(package, false))
                {
                    Environment.SetEnvironmentVariable("FREAKSHOW_UPDATE_MANIFEST_URL", server.Url);
                    string target = Path.Combine(args[0], "healthy-package");
                    Directory.CreateDirectory(target);
                    UpdateManifest manifest = new UpdateManifest { version = "99.0.0", packageUrl = server.Url, sha256 = Sha256(package) };
                    Task<string> task = UpdateService.DownloadPackageAsync(manifest, target);
                    Assert(Task.WhenAny(task, Task.Delay(3000)).GetAwaiter().GetResult() == task, "healthy package did not finish");
                    Assert(File.ReadAllText(task.GetAwaiter().GetResult()) == Encoding.UTF8.GetString(package), "package contents changed");
                }
            });
            Test("failed package download discards partial file", delegate
            {
                string target = Path.Combine(args[0], "broken-package");
                using (LoopbackResponse server = new LoopbackResponse(Encoding.UTF8.GetBytes("partial"), false, true))
                {
                    Environment.SetEnvironmentVariable("FREAKSHOW_UPDATE_MANIFEST_URL", server.Url);
                    Directory.CreateDirectory(target);
                    UpdateManifest manifest = new UpdateManifest { version = "99.0.0", packageUrl = server.Url, sha256 = new string('0', 64) };
                    Task task = UpdateService.DownloadPackageAsync(manifest, target);
                    Assert(Task.WhenAny(task, Task.Delay(3000)).GetAwaiter().GetResult() == task, "broken response did not fail promptly");
                    try { task.GetAwaiter().GetResult(); throw new Exception("broken response unexpectedly succeeded"); }
                    catch (WebException) { }
                }
                Assert(Directory.GetFiles(Path.Combine(target, "Updates")).Length == 0, "failed package left a partial or final download");
            });
            Test("Windows command-line argument round trips", delegate
            {
                foreach (string value in new[] { null, "", "plain", "G:\\", "G:\\directory with spaces\\", "\\\\server\\share\\", "a\"b", "a\\\\\"b", "Gr\u00fc\u00dfe \\" }) AssertQuotedRoundTrip(value);
            });
            Test("PowerShell and updater quote arguments identically", delegate
            {
                MethodInfo quote = typeof(UpdateService).GetMethod("Quote", BindingFlags.Static | BindingFlags.NonPublic);
                foreach (string line in File.ReadAllLines(args[1]))
                {
                    string[] pair = line.Split(':');
                    string value = Encoding.UTF8.GetString(Convert.FromBase64String(pair[0]));
                    string expected = Encoding.UTF8.GetString(Convert.FromBase64String(pair[1]));
                    Assert((string)quote.Invoke(null, new object[] { value }) == expected, "PowerShell and updater escaping disagree");
                    AssertQuotedRoundTrip(value);
                }
            });
        }
        finally { Environment.SetEnvironmentVariable("FREAKSHOW_UPDATE_MANIFEST_URL", oldOverride); }
        return failures == 0 ? 0 : 1;
    }
}
'@

try {
  # Evaluate only the pure argument encoder from the production bridge.
  $tokens = $null
  $errors = $null
  $bridgeAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'EmbeddedBridge.ps1'), [ref]$tokens, [ref]$errors)
  $quoteFunction = $bridgeAst.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'ConvertTo-FreakShowCommandLineArgument' }, $true)
  if ($null -eq $quoteFunction) { throw 'Cannot locate the bridge argument encoder.' }
  . ([scriptblock]::Create($quoteFunction.Extent.Text))
  $quoteCases = @('', 'plain', 'G:\', 'G:\directory with spaces\', '\\server\share\', 'a"b', 'a\\"b', ([string]::Concat('Gr', [char]0xfc, [char]0xdf, 'e \')))
  $quotePairs = foreach ($value in $quoteCases) {
    [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($value)) + ':' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes((ConvertTo-FreakShowCommandLineArgument $value)))
  }
  $quoteFixture = Join-Path $testRoot 'quote-pairs.txt'
  [IO.File]::WriteAllLines($quoteFixture, [string[]]$quotePairs, [Text.UTF8Encoding]::new($false))
  # Extract only the production health probe, preserving its request/cancellation
  # logic. Reduce retry count/delay and point it at this test's ephemeral listener.
  $hostSource = [IO.File]::ReadAllText((Join-Path $root 'Host.cs'))
  $start = $hostSource.IndexOf('    private static async System.Threading.Tasks.Task WaitForBridge()')
  $end = $hostSource.IndexOf('    private int ReadMonitorIndex()', $start)
  if ($start -lt 0 -or $end -le $start) { throw 'Cannot locate Host.WaitForBridge for the runtime regression.' }
  $probe = $hostSource.Substring($start, $end - $start).
    Replace('i < 40', 'i < 1').
    Replace('Task.Delay(150)', 'Task.Delay(1)').
    Replace('"http://127.0.0.1:18081/health?t="', '(Url + "?t=")')
  $harness += "`ninternal static class HostBridgeProbe { private static string Url; public static Task Run(string url) { Url = url; return WaitForBridge(); }`n" + $probe + "`n}`n"
  $source = Join-Path $testRoot 'UpdateRuntimeTests.cs'
  $executable = Join-Path $testRoot 'UpdateRuntimeTests.exe'
  [IO.File]::WriteAllText($source, $harness, [Text.UTF8Encoding]::new($false))
  & $compiler /nologo /target:exe /platform:x64 /langversion:5 "/out:$executable" /reference:System.dll /reference:System.Core.dll /reference:System.Web.Extensions.dll $source (Join-Path $root 'UpdateService.cs') (Join-Path $root 'VersionInfo.cs')
  if ($LASTEXITCODE -ne 0) { throw 'Update runtime test compilation failed.' }
  & $executable $testRoot $quoteFixture
  if ($LASTEXITCODE -ne 0) { throw 'Update runtime tests failed.' }
} finally {
  $resolved = [IO.Path]::GetFullPath($testRoot)
  $allowed = [IO.Path]::GetFullPath((Join-Path $root '.update-test')).TrimEnd('\') + '\'
  if ($resolved.StartsWith($allowed, [StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $resolved)) {
    Remove-Item -LiteralPath $resolved -Recurse -Force
  }
}
