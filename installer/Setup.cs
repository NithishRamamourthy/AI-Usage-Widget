// AIUsageWidget-Setup.exe - installs the widget for the current user (no admin rights needed).
//   (no arguments)     ask, install to %LOCALAPPDATA%\Programs\AI Usage Widget, add Start menu +
//                      start-with-Windows shortcuts and an Apps & features entry, then start it
//   /silent            no dialogs
//   /dir=<folder>      install somewhere else (must be empty, new, or an existing install)
//   /test              files only: no shortcuts, no Apps & features entry, don't start (for testing)
// Upgrading keeps the user's config.json, which is never part of the package.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Windows.Forms;
using Microsoft.Win32;

namespace AiwInstall {
    static class Setup {
        [STAThread]
        static int Main(string[] args) {
            bool silent = false, test = false;
            string dir = Common.DefaultDir;
            foreach (string a in args) {
                if (a.Equals("/silent", StringComparison.OrdinalIgnoreCase)) silent = true;
                else if (a.Equals("/test", StringComparison.OrdinalIgnoreCase)) { test = true; silent = true; }
                else if (a.StartsWith("/dir=", StringComparison.OrdinalIgnoreCase)) dir = Path.GetFullPath(a.Substring(5).Trim('"'));
            }

            try {
                bool upgrade = File.Exists(Path.Combine(dir, "widget.ps1"));
                if (!upgrade && Directory.Exists(dir) && Directory.GetFileSystemEntries(dir).Length > 0) {
                    return Fail(silent, "The folder\n" + dir + "\nalready has other files in it. Choose an empty folder.");
                }
                if (!silent) {
                    string msg = (upgrade ? "Update " : "Install ") + Common.AppName + " " + BuildInfo.Version + "?\n\n" +
                        "It shows your Claude, Codex, Antigravity and OpenChamber usage on the taskbar. " +
                        "It reads those apps' local usage logs and their own usage commands; nothing is sent anywhere.\n\n" +
                        "Installs for you only, in:\n" + dir + "\n\nIt will also start with Windows.";
                    if (MessageBox.Show(msg, Common.AppName + " Setup", MessageBoxButtons.OKCancel, MessageBoxIcon.Information) != DialogResult.OK) return 0;
                }

                Common.StopWidget(dir);
                Directory.CreateDirectory(dir);
                string root = Path.GetFullPath(dir).TrimEnd('\\') + "\\";
                var installed = new List<string>();
                using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"))
                using (var zip = new ZipArchive(s, ZipArchiveMode.Read)) {
                    foreach (ZipArchiveEntry e in zip.Entries) {
                        if (e.FullName.EndsWith("/")) continue;
                        string dest = Path.GetFullPath(Path.Combine(dir, e.FullName));
                        if (!dest.StartsWith(root, StringComparison.OrdinalIgnoreCase)) continue;   // ignore unsafe paths
                        Directory.CreateDirectory(Path.GetDirectoryName(dest));
                        e.ExtractToFile(dest, true);
                        installed.Add(e.FullName.Replace('/', '\\'));
                    }
                }
                File.WriteAllLines(Path.Combine(dir, Common.Manifest), installed);

                string exe = Path.Combine(dir, Common.ExeName);
                if (!test) {
                    Common.CreateShortcut(Common.StartMenuLnk, exe, dir, "Shows your AI app usage on the taskbar");
                    Common.CreateShortcut(Common.StartupLnk,   exe, dir, "Starts " + Common.AppName + " with Windows");
                    Register(dir, exe);
                    Process.Start(new ProcessStartInfo(exe) { WorkingDirectory = dir, UseShellExecute = true });
                }
                if (!silent) {
                    MessageBox.Show(Common.AppName + " is installed and running.\n\n" +
                        "Look for it next to the clock on the taskbar. Uninstall it any time from Settings > Apps.",
                        Common.AppName + " Setup", MessageBoxButtons.OK, MessageBoxIcon.Information);
                }
                return 0;
            } catch (Exception ex) {
                return Fail(silent, "Setup failed:\n" + ex.Message);
            }
        }

        static void Register(string dir, string exe) {
            using (RegistryKey k = Registry.CurrentUser.CreateSubKey(Common.RegKey)) {
                k.SetValue("DisplayName", Common.AppName);
                k.SetValue("DisplayVersion", BuildInfo.Version);
                k.SetValue("Publisher", Common.AppName);
                k.SetValue("InstallLocation", dir);
                k.SetValue("DisplayIcon", exe + ",0");
                k.SetValue("UninstallString", "\"" + exe + "\" --uninstall");
                k.SetValue("QuietUninstallString", "\"" + exe + "\" --uninstall --silent");
                k.SetValue("NoModify", 1, RegistryValueKind.DWord);
                k.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                long kb = 0;
                foreach (string f in Directory.GetFiles(dir, "*", SearchOption.AllDirectories)) kb += new FileInfo(f).Length / 1024;
                k.SetValue("EstimatedSize", (int)kb, RegistryValueKind.DWord);
            }
        }

        static int Fail(bool silent, string msg) {
            if (!silent) MessageBox.Show(msg, Common.AppName + " Setup", MessageBoxButtons.OK, MessageBoxIcon.Error);
            else Console.Error.WriteLine(msg);
            return 1;
        }
    }
}
