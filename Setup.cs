using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Xml;

internal static class FreakShowSetupProgram
{
    [STAThread]
    private static void Main()
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new FreakShowSetupForm());
    }
}

internal sealed class FreakShowSetupForm : Form
{
    private readonly TextBox target = new TextBox();
    private readonly CheckBox autostart = new CheckBox();
    private readonly Button install = new Button();
    private readonly Button browse = new Button();
    private readonly Label status = new Label();
    private bool installing;

    internal FreakShowSetupForm()
    {
        Text = "FreakShow installieren";
        ClientSize = new Size(620, 280);
        MinimumSize = new Size(636, 319);
        StartPosition = FormStartPosition.CenterScreen;
        Font = new Font("Segoe UI", 10);
        AutoScaleMode = AutoScaleMode.Dpi;
        Label heading = new Label { Text = "FreakShow auf diesem PC einrichten", AutoSize = true, Location = new Point(24, 22), Font = new Font("Segoe UI", 14, FontStyle.Bold) };
        Label hint = new Label { Text = "Programmdateien werden installiert. Eigene Inhalte und Einstellungen bleiben erhalten.", Location = new Point(24, 58), Size = new Size(570, 40) };
        Label folder = new Label { Text = "Installationsordner", AutoSize = true, Location = new Point(24, 105) };
        target.SetBounds(24, 129, 455, 28);
        target.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
        target.Text = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "FreakShow");
        browse.Text = "Auswählen…";
        browse.SetBounds(489, 128, 106, 30);
        browse.Anchor = AnchorStyles.Top | AnchorStyles.Right;
        browse.Click += delegate {
            using (FolderBrowserDialog dialog = new FolderBrowserDialog())
            {
                dialog.Description = "Installationsordner für FreakShow auswählen";
                dialog.SelectedPath = target.Text;
                if (dialog.ShowDialog(this) == DialogResult.OK) target.Text = dialog.SelectedPath;
            }
        };
        autostart.Text = "Autostart für diesen Windows-Benutzer einrichten";
        autostart.Checked = true;
        autostart.AutoSize = true;
        autostart.Location = new Point(24, 174);
        status.SetBounds(24, 212, 445, 50);
        status.Anchor = AnchorStyles.Left | AnchorStyles.Right | AnchorStyles.Bottom;
        status.Text = "Bereit. Die Installation beginnt erst mit „Installieren“.";
        install.Text = "Installieren";
        install.SetBounds(489, 221, 106, 34);
        install.Anchor = AnchorStyles.Right | AnchorStyles.Bottom;
        install.Click += InstallClicked;
        Controls.AddRange(new Control[] { heading, hint, folder, target, browse, autostart, status, install });
        FormClosing += delegate(object sender, FormClosingEventArgs e) { if (installing) e.Cancel = true; };
    }

    private async void InstallClicked(object sender, EventArgs e)
    {
        string destination = target.Text.Trim();
        bool configureAutostart = autostart.Checked;
        installing = true;
        target.Enabled = browse.Enabled = autostart.Enabled = install.Enabled = false;
        status.Text = "Installationspaket wird geprüft und installiert…";
        try
        {
            string taskFailure = await Task.Run(delegate {
                using (Stream payload = Assembly.GetExecutingAssembly().GetManifestResourceStream("FreakShow.Setup.Payload"))
                {
                    if (payload == null) throw new InvalidDataException("Das eingebettete Installationspaket fehlt. Bitte das vollständige Setup verwenden.");
                    FreakShowSetupInstaller.InstallFiles(payload, destination);
                }
                if (configureAutostart)
                {
                    try { FreakShowSetupInstaller.RegisterAutostart(destination); }
                    catch (Exception error) { return error.Message; }
                }
                return null;
            });
            status.Text = taskFailure == null ? "Installation abgeschlossen. FreakShow kann jetzt gestartet werden." : "Programm installiert; Autostart konnte nicht eingerichtet werden.";
            string message = "FreakShow wurde installiert:\n" + Path.GetFullPath(destination) + "\n\n";
            message += taskFailure == null ? "Das Programm kann über FreakShow.exe gestartet werden." : "Der Autostart konnte nicht eingerichtet werden:\n" + taskFailure + "\n\nFreakShow.exe kann manuell gestartet werden. Der Autostart lässt sich in den Einstellungen erneut aktivieren.";
            MessageBox.Show(this, message, "FreakShow Setup", MessageBoxButtons.OK, taskFailure == null ? MessageBoxIcon.Information : MessageBoxIcon.Warning);
        }
        catch (Exception error)
        {
            status.Text = "Installation nicht abgeschlossen.";
            MessageBox.Show(this, error.Message, "Installation fehlgeschlagen", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
        finally
        {
            installing = false;
            target.Enabled = browse.Enabled = autostart.Enabled = install.Enabled = true;
        }
    }
}

internal static class FreakShowSetupInstaller
{
    private static readonly HashSet<string> RootFiles = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
        "FreakShow.exe", "FreakShow.exe.config", "FreakShowUpdater.exe", "FreakShowUpdater.exe.config",
        "Microsoft.Web.WebView2.Core.dll", "Microsoft.Web.WebView2.WinForms.dll", "WebView2Loader.dll",
        "OverlayIcon.ico", "LICENSE", "CHANGELOG.md", "FreakShow-Chat-Sender.sb", "FreakShow-Process-Event.sb",
        "FreakShow.sb", "STREAMERBOT-IMPORT.md",
        "README-FIRST.txt", "README.txt", "VERSION.txt"
    };
    private static readonly HashSet<string> NeutralContent = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
        "Content/OverlayIcon.png", "Content/README-MEDIA.txt", "Content/html-overlays/README-FIRST.txt",
        "Content/html-overlays/overlay-link-template.txt", "docs/STREAMERBOT-INFORMATIONEN.md"
    };

    private sealed class PackageFile
    {
        internal ZipArchiveEntry Entry;
        internal string RelativePath;
        internal string Staged;
        internal string Destination;
        internal string Backup;
        internal bool Preserve;
    }

    internal static void InstallFiles(Stream payload, string target)
    {
        InstallFiles(payload, target, delegate(string source, string destination) { File.Copy(source, destination, false); });
    }

    // The copy operation is a narrow filesystem dependency. Validation, staging,
    // backup, atomic replacement and rollback always execute here.
    internal static void InstallFiles(Stream payload, string target, Action<string, string> copyFile)
    {
        InstallFiles(payload, target, copyFile, EnsureApplicationStopped);
    }

    // Keep real process inspection on all normal installation paths. A controlled
    // process inventory can be supplied by same-assembly integration fixtures.
    internal static void InstallFiles(Stream payload, string target, Action<string, string> copyFile, Action<string> ensureApplicationStopped)
    {
        if (payload == null) throw new ArgumentNullException("payload");
        if (copyFile == null) throw new ArgumentNullException("copyFile");
        if (ensureApplicationStopped == null) throw new ArgumentNullException("ensureApplicationStopped");
        target = InstallationPath(target);
        string executable = Path.Combine(target, "FreakShow.exe");
        using (Mutex gate = new Mutex(false, "Local\\FreakShowSetup-" + TaskName(executable)))
        {
            bool acquired;
            try { acquired = gate.WaitOne(0); } catch (AbandonedMutexException) { acquired = true; }
            if (!acquired) throw new IOException("Für diesen Ordner läuft bereits eine Installation.");
            try { InstallTransaction(payload, target, executable, copyFile, ensureApplicationStopped); }
            finally { gate.ReleaseMutex(); }
        }
    }

    private static void InstallTransaction(Stream payload, string target, string executable, Action<string, string> copyFile, Action<string> ensureApplicationStopped)
    {
        string workspace = Path.Combine(Path.GetTempPath(), "FreakShow-Setup-" + Guid.NewGuid().ToString("N"));
        List<PackageFile> files = new List<PackageFile>();
        List<PackageFile> installed = new List<PackageFile>();
        List<string> createdDirectories = new List<string>();
        bool retainBackup = false;
        try
        {
            using (ZipArchive archive = new ZipArchive(payload, ZipArchiveMode.Read, true))
            {
                HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                long totalLength = 0;
                foreach (ZipArchiveEntry entry in archive.Entries)
                {
                    string relative = ValidateEntry(entry);
                    if (relative == null) continue;
                    if (!seen.Add(relative)) throw new InvalidDataException("Doppelter Paketpfad: " + relative);
                    totalLength = checked(totalLength + entry.Length);
                    if (entry.Length > 256L * 1024 * 1024 || totalLength > 512L * 1024 * 1024 || files.Count >= 4096)
                        throw new InvalidDataException("Das Installationspaket überschreitet die zulässige Größe.");
                    files.Add(new PackageFile { Entry = entry, RelativePath = relative });
                }
                if (!seen.Contains("FreakShow.exe")) throw new InvalidDataException("Im Paket fehlt FreakShow.exe.");
                Directory.CreateDirectory(workspace);
                foreach (PackageFile file in files)
                {
                    file.Staged = Path.Combine(workspace, "payload", file.RelativePath.Replace('/', Path.DirectorySeparatorChar));
                    Directory.CreateDirectory(Path.GetDirectoryName(file.Staged));
                    using (Stream input = file.Entry.Open())
                    using (FileStream output = new FileStream(file.Staged, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                    {
                        input.CopyTo(output);
                        if (output.Length != file.Entry.Length) throw new InvalidDataException("Unvollständiger Paketeintrag: " + file.RelativePath);
                    }
                }
            }

            EnsureNoReparsePoints(target);
            ensureApplicationStopped(executable);
            // Validate every destination and lock before changing the first file.
            foreach (PackageFile file in files)
            {
                file.Destination = Path.Combine(target, file.RelativePath.Replace('/', Path.DirectorySeparatorChar));
                EnsureNoReparsePoints(file.Destination);
                if (Directory.Exists(file.Destination)) throw new IOException("Am Ziel liegt ein Ordner statt einer Datei: " + file.Destination);
                file.Preserve = NeutralContent.Contains(file.RelativePath) && File.Exists(file.Destination);
                if (file.Preserve) continue;
                EnsureParentDirectoriesPossible(Path.GetDirectoryName(file.Destination));
                if (File.Exists(file.Destination))
                {
                    if ((File.GetAttributes(file.Destination) & FileAttributes.ReadOnly) != 0)
                        throw new IOException("Eine Programmdatei ist schreibgeschützt: " + file.Destination);
                    using (new FileStream(file.Destination, FileMode.Open, FileAccess.ReadWrite, FileShare.None)) { }
                    file.Backup = Path.Combine(workspace, "backup", file.RelativePath.Replace('/', Path.DirectorySeparatorChar));
                    Directory.CreateDirectory(Path.GetDirectoryName(file.Backup));
                    File.Copy(file.Destination, file.Backup, false);
                }
            }

            foreach (PackageFile file in files)
            {
                if (file.Preserve) continue;
                EnsureNoReparsePoints(file.Destination);
                CreateDirectories(Path.GetDirectoryName(file.Destination), createdDirectories);
                AtomicCopy(file.Staged, file.Destination, copyFile);
                installed.Add(file);
            }
        }
        catch (Exception failure)
        {
            List<string> rollbackErrors = new List<string>();
            for (int i = installed.Count - 1; i >= 0; i--)
            {
                PackageFile file = installed[i];
                try
                {
                    if (file.Backup == null) File.Delete(file.Destination);
                    else AtomicCopy(file.Backup, file.Destination, delegate(string source, string destination) { File.Copy(source, destination, false); });
                }
                catch { rollbackErrors.Add(file.Destination); }
            }
            for (int i = createdDirectories.Count - 1; i >= 0; i--)
            {
                try { Directory.Delete(createdDirectories[i], false); } catch { }
            }
            if (rollbackErrors.Count > 0)
            {
                retainBackup = true;
                throw new IOException("Installation fehlgeschlagen. Einige Dateien konnten nicht zurückgesetzt werden: " + String.Join(", ", rollbackErrors.ToArray()) + "\nSicherung: " + workspace, failure);
            }
            throw;
        }
        finally
        {
            if (!retainBackup && Directory.Exists(workspace))
            {
                try { Directory.Delete(workspace, true); } catch { }
            }
        }
    }

    private static string InstallationPath(string path)
    {
        if (String.IsNullOrWhiteSpace(path) || !Path.IsPathRooted(path))
            throw new IOException("Bitte einen vollständigen Installationspfad auswählen.");
        string full = Path.GetFullPath(path).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        if (String.Equals(full, Path.GetPathRoot(full).TrimEnd('\\', '/'), StringComparison.OrdinalIgnoreCase))
            throw new IOException("Bitte einen eigenen Programmordner auswählen, kein Laufwerksverzeichnis.");
        return full;
    }

    private static string ValidateEntry(ZipArchiveEntry entry)
    {
        string name = entry.FullName.Replace('\\', '/');
        if (!name.StartsWith("FreakShow/", StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException("Unzulässiger Paketpfad: " + name);
        string relative = name.Substring("FreakShow/".Length);
        bool directory = name.EndsWith("/", StringComparison.Ordinal);
        string trimmed = directory ? relative.TrimEnd('/') : relative;
        foreach (string segment in trimmed.Split('/'))
        {
            if (segment.Length == 0 && directory && trimmed.Length == 0) continue;
            if (segment.Length == 0 || segment == "." || segment == ".." || segment.EndsWith(".", StringComparison.Ordinal) || segment.EndsWith(" ", StringComparison.Ordinal) || segment.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0)
                throw new InvalidDataException("Unzulässiger Paketpfad: " + name);
            string stem = segment.Split('.')[0].ToUpperInvariant();
            if (stem == "CON" || stem == "PRN" || stem == "AUX" || stem == "NUL" || (stem.Length == 4 && (stem.StartsWith("COM") || stem.StartsWith("LPT")) && stem[3] >= '0' && stem[3] <= '9'))
                throw new InvalidDataException("Reservierter Paketpfad: " + name);
        }
        int unixType = (entry.ExternalAttributes >> 16) & 0xF000;
        if (unixType == 0xA000 || (entry.ExternalAttributes & (int)FileAttributes.ReparsePoint) != 0)
            throw new InvalidDataException("Verknüpfungen sind im Installationspaket nicht erlaubt.");
        if (directory)
        {
            if (trimmed.Length == 0 || trimmed.Equals("app", StringComparison.OrdinalIgnoreCase) || trimmed.Equals("automation", StringComparison.OrdinalIgnoreCase) || trimmed.Equals("docs", StringComparison.OrdinalIgnoreCase) || trimmed.Equals("Content", StringComparison.OrdinalIgnoreCase) || trimmed.Equals("Content/html-overlays", StringComparison.OrdinalIgnoreCase)) return null;
            throw new InvalidDataException("Unerwarteter Paketordner: " + name);
        }
        string[] pieces = relative.Split('/');
        bool allowed = RootFiles.Contains(relative) || NeutralContent.Contains(relative) ||
            (pieces.Length == 2 && pieces[0].Equals("app", StringComparison.OrdinalIgnoreCase)) ||
            (pieces.Length == 2 && pieces[0].Equals("automation", StringComparison.OrdinalIgnoreCase) && (Path.GetExtension(relative).Equals(".ahk", StringComparison.OrdinalIgnoreCase) || Path.GetExtension(relative).Equals(".ps1", StringComparison.OrdinalIgnoreCase)));
        if (!allowed) throw new InvalidDataException("Unerwartete Paketdatei: " + name);
        return relative;
    }

    private static void EnsureApplicationStopped(string executable)
    {
        EnsureApplicationStopped(executable, ReadRunningApplicationPaths);
    }

    internal static void EnsureApplicationStopped(string executable, Func<IEnumerable<string>> processPaths)
    {
        if (processPaths == null) throw new ArgumentNullException("processPaths");
        try
        {
            foreach (string runningPath in processPaths())
                if (String.Equals(Path.GetFullPath(runningPath), executable, StringComparison.OrdinalIgnoreCase))
                    throw new IOException("FreakShow läuft bereits aus diesem Ordner. Bitte zuerst FreakShow schließen und erneut installieren.");
        }
        catch (System.ComponentModel.Win32Exception)
        {
            throw new IOException("Ein laufender FreakShow-Prozess konnte nicht geprüft werden. Bitte FreakShow vor der Installation schließen.");
        }
    }

    private static IEnumerable<string> ReadRunningApplicationPaths()
    {
        foreach (Process process in Process.GetProcessesByName("FreakShow"))
        {
            using (process)
            {
                string runningPath;
                try { runningPath = process.MainModule.FileName; }
                catch (InvalidOperationException) { continue; }
                yield return runningPath;
            }
        }
    }

    private static void EnsureNoReparsePoints(string path)
    {
        string cursor = Path.GetFullPath(path);
        while (!String.IsNullOrEmpty(cursor))
        {
            if ((Directory.Exists(cursor) || File.Exists(cursor)) && (File.GetAttributes(cursor) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("Installationspfade mit Verzeichnisverknüpfungen werden nicht unterstützt: " + cursor);
            cursor = Path.GetDirectoryName(cursor);
        }
    }

    private static void EnsureParentDirectoriesPossible(string path)
    {
        for (string cursor = path; !String.IsNullOrEmpty(cursor); cursor = Path.GetDirectoryName(cursor))
            if (File.Exists(cursor)) throw new IOException("Ein benötigter Ordner ist durch eine Datei belegt: " + cursor);
    }

    private static void CreateDirectories(string path, List<string> created)
    {
        if (Directory.Exists(path)) return;
        string parent = Path.GetDirectoryName(path);
        if (!String.IsNullOrEmpty(parent)) CreateDirectories(parent, created);
        Directory.CreateDirectory(path);
        created.Add(path);
    }

    private static void AtomicCopy(string source, string destination, Action<string, string> copyFile)
    {
        string pending = destination + ".freakshow-new-" + Guid.NewGuid().ToString("N");
        try
        {
            copyFile(source, pending);
            if (File.Exists(destination)) File.Replace(pending, destination, null);
            else File.Move(pending, destination);
        }
        finally { if (File.Exists(pending)) File.Delete(pending); }
    }

    internal static string TaskName(string executable)
    {
        using (SHA256 hash = SHA256.Create())
        {
            byte[] digest = hash.ComputeHash(Encoding.UTF8.GetBytes(executable.ToUpperInvariant()));
            return "FreakShowOverlay-" + BitConverter.ToString(digest, 0, 8).Replace("-", "");
        }
    }

    internal static string QuoteArgument(string value)
    {
        if (value == null) throw new ArgumentNullException("value");
        StringBuilder quoted = new StringBuilder("\"");
        int slashes = 0;
        foreach (char character in value)
        {
            if (character == '\\') { slashes++; continue; }
            if (character == '"') quoted.Append('\\', slashes * 2 + 1);
            else quoted.Append('\\', slashes);
            quoted.Append(character);
            slashes = 0;
        }
        quoted.Append('\\', slashes * 2);
        return quoted.Append('"').ToString();
    }

    internal static string BuildTaskXml(string target, string user)
    {
        target = InstallationPath(target);
        StringBuilder result = new StringBuilder();
        using (XmlWriter writer = XmlWriter.Create(result, new XmlWriterSettings { Indent = true }))
        {
            writer.WriteStartDocument();
            writer.WriteStartElement("Task", "http://schemas.microsoft.com/windows/2004/02/mit/task");
            writer.WriteAttributeString("version", "1.2");
            writer.WriteStartElement("RegistrationInfo");
            writer.WriteElementString("Description", "FreakShow beim Anmelden dieses Benutzers mit erhöhten Rechten starten.");
            writer.WriteEndElement();
            writer.WriteStartElement("Triggers"); writer.WriteStartElement("LogonTrigger");
            writer.WriteElementString("Enabled", "true"); writer.WriteElementString("UserId", user);
            writer.WriteEndElement(); writer.WriteEndElement();
            writer.WriteStartElement("Principals"); writer.WriteStartElement("Principal"); writer.WriteAttributeString("id", "Author");
            writer.WriteElementString("UserId", user); writer.WriteElementString("LogonType", "InteractiveToken"); writer.WriteElementString("RunLevel", "HighestAvailable");
            writer.WriteEndElement(); writer.WriteEndElement();
            writer.WriteStartElement("Settings");
            writer.WriteElementString("MultipleInstancesPolicy", "IgnoreNew");
            writer.WriteElementString("DisallowStartIfOnBatteries", "false");
            writer.WriteElementString("StopIfGoingOnBatteries", "false");
            writer.WriteElementString("StartWhenAvailable", "true");
            writer.WriteElementString("AllowStartOnDemand", "true");
            writer.WriteElementString("Enabled", "true");
            writer.WriteElementString("ExecutionTimeLimit", "PT0S");
            writer.WriteEndElement();
            writer.WriteStartElement("Actions"); writer.WriteAttributeString("Context", "Author"); writer.WriteStartElement("Exec");
            writer.WriteElementString("Command", Path.Combine(target, "FreakShow.exe"));
            writer.WriteElementString("Arguments", "--autostart --content-root " + QuoteArgument(Path.Combine(target, "Content")));
            writer.WriteElementString("WorkingDirectory", target);
            writer.WriteEndElement(); writer.WriteEndElement(); writer.WriteEndElement(); writer.WriteEndDocument();
        }
        return result.ToString();
    }

    internal static void RegisterAutostart(string target)
    {
        target = InstallationPath(target);
        string user, userSid;
        using (WindowsIdentity identity = WindowsIdentity.GetCurrent())
        {
            user = identity.Name;
            userSid = identity.User.Value;
        }
        string name = TaskName(Path.Combine(target, "FreakShow.exe"));
        object serviceObject = null, folderObject = null, taskObject = null;
        object existingTaskObject = null, definitionObject = null, principalObject = null;
        try
        {
            Type schedulerType = Type.GetTypeFromProgID("Schedule.Service", true);
            serviceObject = Activator.CreateInstance(schedulerType);
            dynamic scheduler = serviceObject;
            scheduler.Connect();
            folderObject = scheduler.GetFolder("\\");
            dynamic folder = folderObject;
            existingTaskObject = FindExistingTask(delegate { return (object)folder.GetTask(name); });
            if (existingTaskObject != null)
            {
                dynamic existingTask = existingTaskObject;
                definitionObject = existingTask.Definition;
                dynamic definition = definitionObject;
                principalObject = definition.Principal;
                dynamic principal = principalObject;
                if (!TaskPrincipalMatches((string)principal.UserId, userSid))
                    throw new InvalidOperationException("Für diesen Installationsordner besteht bereits ein Autostart eines anderen Windows-Benutzers. Dieser wird nicht überschrieben.");
            }
            taskObject = folder.RegisterTask(name, BuildTaskXml(target, user), 6, user, null, 3, null);
        }
        finally
        {
            if (taskObject != null && Marshal.IsComObject(taskObject)) Marshal.FinalReleaseComObject(taskObject);
            if (principalObject != null && Marshal.IsComObject(principalObject)) Marshal.FinalReleaseComObject(principalObject);
            if (definitionObject != null && Marshal.IsComObject(definitionObject)) Marshal.FinalReleaseComObject(definitionObject);
            if (existingTaskObject != null && Marshal.IsComObject(existingTaskObject)) Marshal.FinalReleaseComObject(existingTaskObject);
            if (folderObject != null && Marshal.IsComObject(folderObject)) Marshal.FinalReleaseComObject(folderObject);
            if (serviceObject != null && Marshal.IsComObject(serviceObject)) Marshal.FinalReleaseComObject(serviceObject);
        }
    }

    internal static object FindExistingTask(Func<object> readTask)
    {
        try { return readTask(); }
        catch (Exception error)
        {
            // COM interop maps HRESULT_FILE_NOT_FOUND to FileNotFoundException
            // on .NET Framework. Only that HRESULT means a task may be created;
            // denied access and every other lookup failure must propagate.
            if (error.HResult != unchecked((int)0x80070002)) throw;
            return null;
        }
    }

    internal static bool TaskPrincipalMatches(string configuredUser, string currentSid)
    {
        if (String.IsNullOrWhiteSpace(configuredUser) || String.IsNullOrWhiteSpace(currentSid)) return false;
        SecurityIdentifier existingSid;
        try { existingSid = new SecurityIdentifier(configuredUser); }
        catch (ArgumentException) { existingSid = (SecurityIdentifier)new NTAccount(configuredUser).Translate(typeof(SecurityIdentifier)); }
        return existingSid.Equals(new SecurityIdentifier(currentSid));
    }
}
