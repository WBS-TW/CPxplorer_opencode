// CPxplorer standalone launcher (one source, built as CPions.exe and
// CPquant.exe; the app name comes from the exe file name).
//
// Double-clicking an exe: starts the bundled R server hidden, waits until
// http://127.0.0.1:<port>/ answers, opens a standalone browser window
// (Edge/Chrome --app, no tabs or address bar), and stops the server when
// the window closes. --smoke skips the browser (build smoke test).
// No console window, no .bat, no Rscript.exe (its -f crashes on R 4.6.1).

using System;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using System.Windows.Forms;

internal static class AppLauncher
{
    private static readonly object LogLock = new object();
    private static string LogPath;
    private static bool SmokeMode;
    private static string BrowserProfileDir;

    private static void LogLine(string text)
    {
        if (LogPath == null) return;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(LogPath));
            lock (LogLock)
            {
                using (var writer = new StreamWriter(LogPath, true))
                {
                    writer.WriteLine(DateTime.Now.ToString("s") + " " + text);
                    writer.Flush();
                }
            }
        }
        catch { /* logging must never break the launcher */ }
    }

    private static void ShowError(string app, string detail)
    {
        LogLine("ERROR " + app + ": " + detail);
        if (SmokeMode) return; // build smoke test: exit code is the signal
        string message = app + " could not start.\n\n" + detail +
            "\n\nPlease send this file to support:\n" + LogPath;
        MessageBox.Show(message, "CPxplorer", MessageBoxButtons.OK,
            MessageBoxIcon.Error);
    }

    private static int FindFreePort()
    {
        for (int port = 8765; port <= 8784; port++)
        {
            try
            {
                var listener = new TcpListener(IPAddress.Loopback, port);
                listener.Start();
                listener.Stop();
                return port;
            }
            catch (SocketException) { /* occupied, try the next */ }
        }
        return -1;
    }

    private static void KillTree(int pid)
    {
        bool killed = false;
        try
        {
            var kill = new Process();
            kill.StartInfo = new ProcessStartInfo("taskkill.exe",
                "/PID " + pid + " /T /F");
            kill.StartInfo.UseShellExecute = false;
            kill.StartInfo.CreateNoWindow = true;
            kill.StartInfo.RedirectStandardOutput = true;
            kill.StartInfo.RedirectStandardError = true;
            kill.Start();
            killed = kill.WaitForExit(10000) && kill.ExitCode == 0;
        }
        catch { /* fall through to Process.Kill below */ }
        if (!killed)
        {
            // Fallback: Process.Kill() does not kill descendants, but it
            // at least stops the server process itself.
            try { Process.GetProcessById(pid).Kill(); }
            catch { /* already exited */ }
        }
    }

    private static Process StartServer(string root, string app, int port,
        string launchR, string rExe)
    {
        LogPath = Path.Combine(root, "app", "launch.log");
        Directory.CreateDirectory(Path.GetDirectoryName(LogPath));
        LogLine("Starting " + app + " on port " + port);

        var start = new ProcessStartInfo();
        start.FileName = rExe;
        start.Arguments = "--vanilla --slave -f \"" + launchR +
            "\" --args " + app + " " + port;
        start.WorkingDirectory = root;
        start.UseShellExecute = false;
        start.CreateNoWindow = true;
        start.RedirectStandardOutput = true;
        start.RedirectStandardError = true;
        start.EnvironmentVariables["CPXPLORER_HOME"] = root;

        var process = new Process();
        process.StartInfo = start;
        process.OutputDataReceived += delegate (object sender,
            DataReceivedEventArgs e)
        {
            if (e.Data != null) LogLine("[server] " + e.Data);
        };
        process.ErrorDataReceived += delegate (object sender,
            DataReceivedEventArgs e)
        {
            if (e.Data != null) LogLine("[server] " + e.Data);
        };
        process.Start();
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();
        return process;
    }

    private static bool WaitReady(string url, string app, Process server)
    {
        DateTime deadline = DateTime.Now.AddSeconds(120);
        while (DateTime.Now < deadline)
        {
            if (server.HasExited)
            {
                LogLine("Server exited early with code " + server.ExitCode);
                return false;
            }
            try
            {
                var request = (HttpWebRequest)WebRequest.Create(url);
                request.Proxy = null; // localhost must not go through a system proxy
                request.Timeout = 3000;
                request.Method = "GET";
                using (var response = (HttpWebResponse)request.GetResponse())
                using (var stream = response.GetResponseStream())
                using (var reader = new StreamReader(stream, Encoding.UTF8))
                {
                    string body = reader.ReadToEnd();
                    if (response.StatusCode == HttpStatusCode.OK &&
                        body.Contains("<title>" + app + "</title>"))
                    {
                        LogLine("Server ready: " + url);
                        return true;
                    }
                }
            }
            catch (WebException) { /* not up yet */ }
            Thread.Sleep(500);
        }
        LogLine("Timed out waiting for " + url);
        return false;
    }

    private static Process OpenStandalone(string url, string app, string root)
    {
        // Environment variables are the first guess, but some Windows
        // images lack ProgramFilesX86 entirely (observed on a dev VM:
        // Edge installed under "Program Files (x86)" was missed). Fall
        // back to the standard directory names and the App Paths
        // registry, which always records the installed browser.
        string[] bases = new[]
        {
            Environment.GetEnvironmentVariable("ProgramFiles"),
            Environment.GetEnvironmentVariable("ProgramW6432"),
            Environment.GetEnvironmentVariable("ProgramFilesX86"),
            Environment.GetEnvironmentVariable("LOCALAPPDATA"),
            @"C:\Program Files",
            @"C:\Program Files (x86)"
        };
        var found = new System.Collections.Generic.List<string>();
        foreach (string baseDir in bases)
        {
            if (string.IsNullOrEmpty(baseDir)) continue;
            foreach (string sub in new[]
            {
                @"Microsoft\Edge\Application\msedge.exe",
                @"Google\Chrome\Application\chrome.exe"
            })
            {
                string candidate = Path.Combine(baseDir, sub);
                if (File.Exists(candidate) && !found.Contains(candidate))
                    found.Add(candidate);
            }
        }
        // Per-user installs (e.g. Chrome) register under CurrentUser;
        // system installs under LocalMachine. Probe both.
        foreach (string exeName in new[] { "msedge.exe", "chrome.exe" })
        {
            foreach (Microsoft.Win32.RegistryKey hive in new[]
                { Microsoft.Win32.Registry.LocalMachine,
                  Microsoft.Win32.Registry.CurrentUser })
            {
                foreach (string view in new[] { "", @"\WOW6432Node" })
                {
                    try
                    {
                        using (var key = hive.OpenSubKey(
                            @"SOFTWARE" + view + @"\Microsoft\Windows\CurrentVersion\App Paths\"
                            + exeName))
                        {
                            if (key != null)
                            {
                                string path = key.GetValue("") as string;
                                if (!string.IsNullOrEmpty(path) && File.Exists(path) &&
                                    !found.Contains(path))
                                    found.Add(path);
                            }
                        }
                    }
                    catch { /* registry probe is best-effort */ }
                }
            }
        }
        string[] candidates = found.ToArray();
        if (candidates.Length == 0)
        {
            // No Edge/Chrome: fall back to the default browser. The server
            // stops itself when the Shiny session ends.
            LogLine("No Edge/Chrome found; opening default browser");
            Process.Start(url);
            return null;
        }
        // Per-launch profile: a shared profile makes Chromium forward a
        // second launch to the already-running browser process, whose new
        // Process exits immediately and the launcher then kills its own
        // server. A unique profile keeps each window a separate process
        // whose exit we can wait on.
        string profileDir = Path.Combine(root, "app", "browser-profile-" + app +
            "-" + Process.GetCurrentProcess().Id);
        BrowserProfileDir = profileDir;
        Directory.CreateDirectory(profileDir);
        var start = new ProcessStartInfo();
        start.FileName = candidates[0];
        start.Arguments = "--app=\"" + url + "\" --user-data-dir=\"" +
            profileDir + "\" --window-size=1366,900 --new-window";
        start.UseShellExecute = false;
        start.CreateNoWindow = false;
        LogLine("Opening standalone window: " + start.FileName + " " +
            start.Arguments);
        Process browser = Process.Start(start);
        return browser;
    }

    private static int Main(string[] args)
    {
        bool smoke = false;
        foreach (string arg in args)
        {
            if (string.Equals(arg, "--smoke", StringComparison.OrdinalIgnoreCase))
                smoke = true;
        }
        SmokeMode = smoke;

        string module = Path.GetFileNameWithoutExtension(
            Process.GetCurrentProcess().MainModule.ModuleName);
        string app;
        if (module == "CPions") app = "CPions";
        else if (module == "CPquant") app = "CPquant";
        else
        {
            MessageBox.Show("This launcher is named " + module +
                ".exe; expected CPions.exe or CPquant.exe.",
                "CPxplorer", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }

        string root = AppDomain.CurrentDomain.BaseDirectory
            .TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        string launchR = Path.Combine(root, "app", "launch.R");
        string rExe = Path.Combine(root, "R", "bin", "R.exe");
        LogPath = Path.Combine(root, "app", "launch.log");

        Process server = null;
        int result = 1;
        try
        {
            if (!File.Exists(rExe) || !File.Exists(launchR))
            {
                ShowError(app, "The installed files are missing (R or " +
                    "app\\launch.R). Please reinstall CPxplorer.");
                return 1;
            }
            // Retry on the next port if the server exits early (e.g. a
            // second launcher grabbed the probed port first). FindFreePort
            // only probes; two launchers started together can both see
            // 8765 as free.
            int firstPort = FindFreePort();
            if (firstPort < 0)
            {
                ShowError(app, "All local ports 8765-8784 are busy. " +
                    "Close another copy of CPxplorer and try again.");
                return 1;
            }
            bool ready = false;
            bool timedOut = false;
            string url = null;
            for (int port = firstPort; port <= 8784; port++)
            {
                url = "http://127.0.0.1:" + port + "/";
                server = StartServer(root, app, port, launchR, rExe);
                if (WaitReady(url, app, server))
                {
                    ready = true;
                    break;
                }
                if (!server.HasExited)
                {
                    // Timeout: the server is still running but never
                    // answered, so retrying another port won't help.
                    timedOut = true;
                    break;
                }
                KillTree(server.Id);
                server = null;
            }
            if (!ready)
            {
                ShowError(app, timedOut
                    ? "The app did not start in time. " +
                      "Check the log below for details."
                    : "The app could not start on any local port 8765-8784. " +
                      "Check the log below for details.");
                return 1;
            }
            if (smoke)
            {
                // Smoke test: keep serving until the harness kills us.
                server.WaitForExit();
                result = server.ExitCode == 0 ? 0 : 1;
            }
            else
            {
                Process browser = OpenStandalone(url, app, root);
                if (browser != null)
                {
                    browser.WaitForExit();
                    if (BrowserProfileDir != null)
                    {
                        try { Directory.Delete(BrowserProfileDir, true); }
                        catch { /* browser may still hold files; UninstallDelete covers leftovers */ }
                    }
                }
                else
                {
                    server.WaitForExit();
                }
                result = 0;
            }
        }
        catch (Exception ex)
        {
            LogLine("Launcher error: " + ex.Message);
            ShowError(app, "Something went wrong: " + ex.Message);
            result = 1;
        }
        finally
        {
            if (server != null && !server.HasExited)
            {
                KillTree(server.Id);
            }
        }
        return result;
    }
}
