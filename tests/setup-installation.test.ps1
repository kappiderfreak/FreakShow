$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$testRoot = Join-Path 'G:\ki\temp' ('freakshow-setup-test-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
$compiler = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$harnessPath = Join-Path $testRoot 'SetupInstallationTests.cs'
$assemblyPath = Join-Path $testRoot 'SetupInstallationTests.exe'
$harness = @'
using System;
using System.IO;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO.Compression;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Xml;

internal static class SetupInstallationTests
{
    private static void Check(bool condition, string message) { if (!condition) throw new Exception(message); }
    private static void InstallFixture(Stream payload, string target)
    {
        InstallFixture(payload, target, delegate(string source, string destination) { File.Copy(source, destination, false); });
    }
    private static void InstallFixture(Stream payload, string target, Action<string, string> copyFile)
    {
        FreakShowSetupInstaller.InstallFiles(payload, target, copyFile, delegate(string executable) {
            FreakShowSetupInstaller.EnsureApplicationStopped(executable, delegate { return new string[0]; });
        });
    }
    private static IEnumerable<string> ProtectedProcessAfter(string unrelatedPath)
    {
        yield return unrelatedPath;
        throw new Win32Exception(5, "Protected process after readable process fixture");
    }
    private static MemoryStream Zip(params string[] values)
    {
        MemoryStream stream = new MemoryStream();
        using (ZipArchive archive = new ZipArchive(stream, ZipArchiveMode.Create, true))
        {
            for (int i = 0; i < values.Length; i += 2)
                using (StreamWriter writer = new StreamWriter(archive.CreateEntry(values[i]).Open(), new UTF8Encoding(false)))
                    writer.Write(values[i + 1]);
        }
        stream.Position = 0;
        return stream;
    }
    private static void Rejected(string root, string entry)
    {
        string target = Path.Combine(root, Guid.NewGuid().ToString("N"));
        bool rejected = false;
        using (MemoryStream payload = Zip("FreakShow/FreakShow.exe", "program", entry, "unexpected"))
        {
            try { InstallFixture(payload, target); }
            catch (InvalidDataException) { rejected = true; }
        }
        Check(rejected, "Unsafe payload entry accepted: " + entry);
        Check(!Directory.Exists(target), "Rejected ZIP changed the destination: " + entry);
    }
    public static int Main(string[] args)
    {
        string root = args[0];
        string guardedTarget = Path.Combine(root, "process-guard");
        string guardedExecutable = Path.Combine(guardedTarget, "FreakShow.exe");
        FreakShowSetupInstaller.EnsureApplicationStopped(guardedExecutable, delegate { return new[] { Path.Combine(root, "other-install", "FreakShow.exe") }; });
        foreach (Func<IEnumerable<string>> processPaths in new Func<IEnumerable<string>>[] {
            delegate { return new[] { guardedExecutable.ToUpperInvariant() }; },
            delegate { throw new Win32Exception(5, "Protected process fixture"); },
            delegate { return ProtectedProcessAfter(Path.Combine(root, "other-install", "FreakShow.exe")); }
        })
        {
            bool rejected = false;
            int writes = 0;
            using (MemoryStream payload = Zip("FreakShow/FreakShow.exe", "program"))
                try {
                    FreakShowSetupInstaller.InstallFiles(payload, guardedTarget,
                        delegate(string source, string destination) { writes++; File.Copy(source, destination, false); },
                        delegate(string candidateExecutable) { FreakShowSetupInstaller.EnsureApplicationStopped(candidateExecutable, processPaths); });
                } catch (IOException) { rejected = true; }
            Check(rejected && writes == 0 && !Directory.Exists(guardedTarget), "Running/uninspectable process did not fail closed before writes");
        }
        Console.WriteLine("PASS: matching and uninspectable processes fail closed; unrelated installation permitted (controlled process inventory)");
        foreach (string entry in new[] {
            "FreakShow/../escaped.txt", "FreakShow/app/../../escaped.txt", "FreakShow/app\\..\\..\\escaped.txt",
            "/FreakShow/app/x.js", "FreakShow/FreakShow.config.json", "FreakShow/data/config/settings.json",
            "FreakShow/Content/private.png", "FreakShow/app/file.js:stream", "FreakShow/app/file.js.",
            "Other/app/file.js", "FreakShow/app/CON.js"
        }) Rejected(root, entry);
        Check(!File.Exists(Path.Combine(root, "escaped.txt")), "ZIP escaped its destination");
        string duplicateTarget = Path.Combine(root, "duplicate");
        using (MemoryStream duplicate = Zip("FreakShow/FreakShow.exe", "first", "FreakShow/FREAKSHOW.EXE", "second"))
        {
            bool rejected = false;
            try { InstallFixture(duplicate, duplicateTarget); } catch (InvalidDataException) { rejected = true; }
            Check(rejected && !Directory.Exists(duplicateTarget), "Case-insensitive duplicate was not rejected before writes");
        }
        Console.WriteLine("PASS: traversal and unexpected entries rejected before destination writes");

        string target = Path.Combine(root, "installed with spaces");
        Directory.CreateDirectory(Path.Combine(target, "Content", "html-overlays"));
        Directory.CreateDirectory(Path.Combine(target, "data", "config"));
        File.WriteAllText(Path.Combine(target, "FreakShow.config.json"), "private config");
        File.WriteAllText(Path.Combine(target, "data", "config", "settings.json"), "private state");
        File.WriteAllText(Path.Combine(target, "Content", "OverlayIcon.png"), "user icon");
        File.WriteAllText(Path.Combine(target, "Content", "my-video.mp4"), "user media");
        File.WriteAllText(Path.Combine(target, "Content", "html-overlays", "README-FIRST.txt"), "user notes");
        for (int version = 1; version <= 2; version++)
        {
            using (MemoryStream payload = Zip(
                "FreakShow/FreakShow.exe", "program " + version,
                "FreakShow/app/index.html", "page " + version,
                "FreakShow/Content/OverlayIcon.png", "packaged icon",
                "FreakShow/Content/README-MEDIA.txt", "neutral readme",
                "FreakShow/Content/html-overlays/README-FIRST.txt", "packaged notes"))
                InstallFixture(payload, target);
            Check(File.ReadAllText(Path.Combine(target, "FreakShow.exe")) == "program " + version, "Program update failed");
            Check(File.ReadAllText(Path.Combine(target, "app", "index.html")) == "page " + version, "App update failed");
            Check(File.ReadAllText(Path.Combine(target, "FreakShow.config.json")) == "private config", "Private config overwritten");
            Check(File.ReadAllText(Path.Combine(target, "data", "config", "settings.json")) == "private state", "Private state overwritten");
            Check(File.ReadAllText(Path.Combine(target, "Content", "OverlayIcon.png")) == "user icon", "Existing Content overwritten");
            Check(File.ReadAllText(Path.Combine(target, "Content", "my-video.mp4")) == "user media", "User media removed");
            Check(File.ReadAllText(Path.Combine(target, "Content", "html-overlays", "README-FIRST.txt")) == "user notes", "User Content notes overwritten");
        }
        Check(File.Exists(Path.Combine(target, "Content", "README-MEDIA.txt")), "Missing neutral Content was not installed");
        Console.WriteLine("PASS: initial install, repeat update, private configuration and Content preservation");

        using (FileStream held = new FileStream(Path.Combine(target, "app", "index.html"), FileMode.Open, FileAccess.ReadWrite, FileShare.None))
        using (MemoryStream payload = Zip("FreakShow/FreakShow.exe", "locked update", "FreakShow/app/index.html", "locked page"))
        {
            bool failed = false;
            try { InstallFixture(payload, target); } catch (IOException) { failed = true; }
            Check(failed, "Locked program file was accepted");
            Check(File.ReadAllText(Path.Combine(target, "FreakShow.exe")) == "program 2", "Lock preflight occurred after writes");
        }
        Console.WriteLine("PASS: locked files rejected before first program replacement");

        int copied = 0;
        using (MemoryStream payload = Zip("FreakShow/FreakShow.exe", "bad update", "FreakShow/app/index.html", "bad page"))
        {
            bool failed = false;
            try
            {
                InstallFixture(payload, target, delegate(string source, string destination) {
                    copied++;
                    if (copied == 2) throw new IOException("Simulated disk write failure");
                    File.Copy(source, destination, false);
                });
            }
            catch (IOException) { failed = true; }
            Check(failed && copied == 2, "Copy failure was not exercised after the first replacement");
        }
        Check(File.ReadAllText(Path.Combine(target, "FreakShow.exe")) == "program 2", "Rollback did not restore executable");
        Check(File.ReadAllText(Path.Combine(target, "app", "index.html")) == "page 2", "Rollback changed later app file");
        Check(Directory.GetFiles(target, "*.freakshow-new-*", SearchOption.AllDirectories).Length == 0, "Transaction files left in installation");
        string freshTarget = Path.Combine(root, "failed fresh install");
        copied = 0;
        using (MemoryStream payload = Zip("FreakShow/FreakShow.exe", "new program", "FreakShow/app/index.html", "new page"))
        {
            bool failed = false;
            try
            {
                InstallFixture(payload, freshTarget, delegate(string source, string destination) {
                    if (++copied == 2) throw new IOException("Simulated disk write failure");
                    File.Copy(source, destination, false);
                });
            }
            catch (IOException) { failed = true; }
            Check(failed && !Directory.Exists(freshTarget), "Fresh installation rollback left program files or empty directories");
        }
        Console.WriteLine("PASS: write failure rolls back replaced program files");

        string executable = Path.Combine(target, "FreakShow.exe");
        Check(FreakShowSetupInstaller.FindExistingTask(delegate { throw new FileNotFoundException("Mapped Task Scheduler missing task"); }) == null, "Missing task mapped to FileNotFoundException was not accepted");
        Check(FreakShowSetupInstaller.FindExistingTask(delegate { throw new COMException("Missing task", unchecked((int)0x80070002)); }) == null, "Missing task COM HRESULT was not accepted");
        foreach (Exception expected in new Exception[] { new UnauthorizedAccessException("Denied"), new IOException("Other I/O error"), new COMException("Scheduler unavailable", unchecked((int)0x800706BA)) })
        {
            Exception actual = null;
            try { FreakShowSetupInstaller.FindExistingTask(delegate { throw expected; }); } catch (Exception error) { actual = error; }
            Check(Object.ReferenceEquals(actual, expected), "Non-missing task failure was swallowed or replaced: " + expected.GetType().Name);
        }
        object foundTask = new object();
        Check(Object.ReferenceEquals(FreakShowSetupInstaller.FindExistingTask(delegate { return foundTask; }), foundTask), "Existing task was not returned");
        string expectedTask;
        using (SHA256 hash = SHA256.Create())
            expectedTask = "FreakShowOverlay-" + BitConverter.ToString(hash.ComputeHash(Encoding.UTF8.GetBytes(executable.ToUpperInvariant())), 0, 8).Replace("-", "");
        Check(FreakShowSetupInstaller.TaskName(executable) == expectedTask, "Task name differs from EmbeddedBridge hash");
        using (WindowsIdentity current = WindowsIdentity.GetCurrent())
        {
            Check(FreakShowSetupInstaller.TaskPrincipalMatches(current.Name, current.User.Value), "Current account name does not resolve to its SID");
            Check(FreakShowSetupInstaller.TaskPrincipalMatches(current.User.Value, current.User.Value), "Current account SID was rejected");
            Check(!FreakShowSetupInstaller.TaskPrincipalMatches("S-1-5-18", "S-1-5-19"), "Different task owner SIDs were accepted");
            Check(!FreakShowSetupInstaller.TaskPrincipalMatches("", current.User.Value), "Missing task owner was accepted");
        }
        XmlDocument xml = new XmlDocument();
        xml.LoadXml(FreakShowSetupInstaller.BuildTaskXml(target, @"DOMAIN\User & Test"));
        XmlNamespaceManager ns = new XmlNamespaceManager(xml.NameTable);
        ns.AddNamespace("t", "http://schemas.microsoft.com/windows/2004/02/mit/task");
        string[,] checks = {
            { "//t:LogonTrigger/t:UserId", @"DOMAIN\User & Test" },
            { "//t:Principal/t:UserId", @"DOMAIN\User & Test" },
            { "//t:Principal/t:LogonType", "InteractiveToken" },
            { "//t:Principal/t:RunLevel", "HighestAvailable" },
            { "//t:Settings/t:MultipleInstancesPolicy", "IgnoreNew" },
            { "//t:Settings/t:ExecutionTimeLimit", "PT0S" },
            { "//t:Settings/t:DisallowStartIfOnBatteries", "false" },
            { "//t:Settings/t:StopIfGoingOnBatteries", "false" },
            { "//t:Settings/t:StartWhenAvailable", "true" },
            { "//t:Exec/t:Command", executable },
            { "//t:Exec/t:WorkingDirectory", target },
            { "//t:Exec/t:Arguments", "--autostart --content-root \"" + Path.Combine(target, "Content") + "\"" }
        };
        for (int i = 0; i < checks.GetLength(0); i++)
            Check(xml.SelectSingleNode(checks[i, 0], ns).InnerText == checks[i, 1], "Task XML mismatch: " + checks[i, 0]);
        Check(FreakShowSetupInstaller.QuoteArgument("C:\\folder with spaces\\") == "\"C:\\folder with spaces\\\\\"", "Trailing backslash argument escaping failed");
        Check(FreakShowSetupInstaller.QuoteArgument("a\"b") == "\"a\\\"b\"", "Quote argument escaping failed");
        Console.WriteLine("PASS: task identity, logon/elevation settings and Windows command-line quoting (no task registered)");
        string importTarget = Path.Combine(root, "import-docs");
        using (MemoryStream payload = Zip("FreakShow/FreakShow.exe", "program", "FreakShow/FreakShow.sb", "import", "FreakShow/STREAMERBOT-IMPORT.md", "guide", "FreakShow/docs/STREAMERBOT-INFORMATIONEN.md", "information"))
            InstallFixture(payload, importTarget);
        Check(File.Exists(Path.Combine(importTarget, "FreakShow.sb")), "Complete import was not installed");
        Check(File.Exists(Path.Combine(importTarget, "docs/STREAMERBOT-INFORMATIONEN.md")), "Import information was not installed");
        if (args.Length > 1 && File.Exists(args[1]))
        {
            using (FileStream payload = File.OpenRead(args[1])) InstallFixture(payload, Path.Combine(root, "actual-package"));
            Console.WriteLine("PASS: actual full package accepted and installed in isolated directory (no app launched)");
        }
        return 0;
    }
}
'@
[IO.File]::WriteAllText($harnessPath, $harness, (New-Object Text.UTF8Encoding($false)))
$compilerArgs = @(
    '/nologo', '/target:exe', '/platform:x64', '/main:SetupInstallationTests', ('/out:' + $assemblyPath),
    '/reference:System.dll', '/reference:System.Core.dll', '/reference:System.Drawing.dll',
    '/reference:System.Windows.Forms.dll', '/reference:System.Xml.dll', '/reference:Microsoft.CSharp.dll',
    '/reference:System.IO.Compression.dll', '/reference:System.IO.Compression.FileSystem.dll',
    (Join-Path $projectRoot 'Setup.cs'), $harnessPath
)
& $compiler $compilerArgs
if ($LASTEXITCODE -ne 0) { throw 'Setup regression compilation failed.' }
$version = (Get-Content -LiteralPath (Join-Path $projectRoot 'VERSION.txt') -Raw).Trim()
$fullPackage = Join-Path $projectRoot ('release-output-' + $version + '/FreakShow-' + $version + '-windows-x64.zip')
& $assemblyPath $testRoot $fullPackage
if ($LASTEXITCODE -ne 0) { throw "Setup regression checks failed. Evidence: $testRoot" }
Write-Host "Setup installation checks passed. Synthetic files only: $testRoot"
