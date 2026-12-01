// Shared by the launcher (AIUsageWidget.exe) and the installer (AIUsageWidget-Setup.exe).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Management;
using System.Reflection;
using Microsoft.Win32;

namespace AiwInstall {
    static class Common {
        public const string AppName  = "AI Usage Widget";
        public const string ExeName  = "AIUsageWidget.exe";
        public const string RegKey   = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\AIUsageWidget";
        public const string Manifest = "uninstall.lst";   // files the installer put in the folder

        public static string DefaultDir {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", AppName); }
        }
        public static string StartMenuLnk {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), AppName + ".lnk"); }
        }
        public static string StartupLnk {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Startup), AppName + ".lnk"); }
        }

        public static bool SamePath(string a, string b) {
            if (a == null || b == null) return false;
            try { return string.Equals(Path.GetFullPath(a).TrimEnd('\\'), Path.GetFullPath(b).TrimEnd('\\'), StringComparison.OrdinalIgnoreCase); }
            catch { return false; }
        }

        // Stop a widget that is running from this folder (so files can be replaced or removed)
        public static void StopWidget(string dir) {
            string script = Path.Combine(dir, "widget.ps1");
            try {
                using (var s = new ManagementObjectSearcher("SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name='powershell.exe'")) {
                    foreach (ManagementObject o in s.Get()) {
                        string cl = o["CommandLine"] as string;
                        if (cl == null || cl.IndexOf(script, StringComparison.OrdinalIgnoreCase) < 0) continue;
                        try {
                            Process p = Process.GetProcessById(Convert.ToInt32(o["ProcessId"]));
                            p.Kill();
                            p.WaitForExit(3000);
                        } catch { }
                    }
                }
            } catch { }
        }

        public static void CreateShortcut(string lnk, string target, string workDir, string description) {
            Type t = Type.GetTypeFromProgID("WScript.Shell");
            object shell = Activator.CreateInstance(t);
            object sc = t.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { lnk });
            Type st = sc.GetType();
            st.InvokeMember("TargetPath",       BindingFlags.SetProperty, null, sc, new object[] { target });
            st.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, sc, new object[] { workDir });
            st.InvokeMember("Description",      BindingFlags.SetProperty, null, sc, new object[] { description });
            st.InvokeMember("IconLocation",     BindingFlags.SetProperty, null, sc, new object[] { target + ",0" });
            st.InvokeMember("Save", BindingFlags.InvokeMethod, null, sc, null);
        }

        public static string ShortcutTarget(string lnk) {
            if (!File.Exists(lnk)) return null;
            try {
                Type t = Type.GetTypeFromProgID("WScript.Shell");
                object shell = Activator.CreateInstance(t);
                object sc = t.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { lnk });
                return sc.GetType().InvokeMember("TargetPath", BindingFlags.GetProperty, null, sc, null) as string;
            } catch { return null; }
        }

        // Remove a shortcut only if it points at this install's exe
        public static void RemoveShortcutIfOurs(string lnk, string exe) {
            if (SamePath(ShortcutTarget(lnk), exe)) { try { File.Delete(lnk); } catch { } }
        }

        // Remove the Apps & features entry only if it belongs to this folder
        public static void RemoveRegistrationIfOurs(string dir) {
            try {
                string loc = null;
                using (RegistryKey k = Registry.CurrentUser.OpenSubKey(RegKey)) { if (k != null) loc = k.GetValue("InstallLocation") as string; }
                if (SamePath(loc, dir)) Registry.CurrentUser.DeleteSubKeyTree(RegKey, false);
            } catch { }
        }
    }
}
