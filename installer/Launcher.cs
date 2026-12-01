// AIUsageWidget.exe - lives next to widget.ps1 in the install folder.
//   (no arguments)   start the widget with no console window (clicking it again reveals it)
//   --uninstall      remove the widget (asks first; add --silent to skip dialogs)
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

namespace AiwInstall {
    static class Launcher {
        [STAThread]
        static int Main(string[] args) {
            string exe = Assembly.GetExecutingAssembly().Location;
            string dir = Path.GetDirectoryName(exe);
            bool uninstall = Array.Exists(args, a => a.Equals("--uninstall", StringComparison.OrdinalIgnoreCase));
            bool silent    = Array.Exists(args, a => a.Equals("--silent", StringComparison.OrdinalIgnoreCase));
            if (uninstall) return Uninstall(dir, exe, silent);

            string script = Path.Combine(dir, "widget.ps1");
            if (!File.Exists(script)) {
                MessageBox.Show("widget.ps1 is missing from\n" + dir + "\n\nPlease reinstall " + Common.AppName + ".",
                                Common.AppName, MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
            var psi = new ProcessStartInfo(
                Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
                "-STA -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + script + "\"");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WorkingDirectory = dir;
            Process.Start(psi);
            return 0;
        }

        static int Uninstall(string dir, string exe, bool silent) {
            if (!silent && MessageBox.Show("Remove " + Common.AppName + " from this PC?\n\nIts settings are removed too.",
                    Common.AppName, MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return 0;

            Common.StopWidget(dir);
            Common.RemoveShortcutIfOurs(Common.StartMenuLnk, exe);
            Common.RemoveShortcutIfOurs(Common.StartupLnk, exe);
            Common.RemoveRegistrationIfOurs(dir);

            // Delete only what the installer put here, plus the widget's own settings and log,
            // so nothing else in the folder can ever be lost
            var files = new List<string>();
            string manifest = Path.Combine(dir, Common.Manifest);
            if (File.Exists(manifest)) files.AddRange(File.ReadAllLines(manifest));
            files.AddRange(new[] { "config.json", "config.json.tmp", "widget-error.log", Common.Manifest });
            foreach (string f in Directory.GetFiles(dir, "config.json.bad-*")) files.Add(Path.GetFileName(f));

            string root = Path.GetFullPath(dir).TrimEnd('\\') + "\\";
            var dirs = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (string rel in files) {
                if (string.IsNullOrWhiteSpace(rel)) continue;
                string full = Path.GetFullPath(Path.Combine(dir, rel.Trim()));
                if (!full.StartsWith(root, StringComparison.OrdinalIgnoreCase)) continue;   // never outside the folder
                if (Common.SamePath(full, exe)) continue;                                   // still running: removed below
                try { if (File.Exists(full)) File.Delete(full); } catch { }
                dirs.Add(Path.GetDirectoryName(full));
            }
            // The widget also creates empty skins\<app> folders; remove folders left empty, deepest first
            foreach (string d in Directory.GetDirectories(dir, "*", SearchOption.AllDirectories)) dirs.Add(d);
            var ordered = new List<string>(dirs);
            ordered.Sort((a, b) => b.Length.CompareTo(a.Length));
            foreach (string d in ordered) {
                if (Common.SamePath(d, dir)) continue;
                try { if (Directory.Exists(d) && Directory.GetFileSystemEntries(d).Length == 0) Directory.Delete(d); } catch { }
            }

            // This exe is running, so it is deleted (and the folder, only if then empty) just after it exits
            var psi = new ProcessStartInfo("cmd.exe",
                "/c ping 127.0.0.1 -n 3 >nul & del /f /q \"" + exe + "\" & rmdir \"" + dir + "\"");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WorkingDirectory = Path.GetTempPath();
            Process.Start(psi);

            if (!silent) MessageBox.Show(Common.AppName + " was removed.", Common.AppName, MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 0;
        }
    }
}
