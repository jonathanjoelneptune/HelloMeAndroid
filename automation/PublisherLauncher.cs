// Compile as a Windows application so Task Scheduler never opens a console.
// The only argument is the installed Node executable. No signing secrets here.
using System;
using System.Diagnostics;
using System.IO;

internal static class PublisherLauncher
{
    private static int Main(string[] args)
    {
        try
        {
            if (args.Length != 1 || !Path.IsPathRooted(args[0]) || !File.Exists(args[0])) return 2;
            string root = AppDomain.CurrentDomain.BaseDirectory;
            if (!File.Exists(Path.Combine(root, "release.mjs"))) return 3;
            var start = new ProcessStartInfo(args[0], "release.mjs") {
                WorkingDirectory = root,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true
            };
            using (var child = Process.Start(start))
            {
                child.StandardInput.Close();
                // release.mjs writes status.txt. Drain both pipes to avoid blocking.
                child.BeginOutputReadLine();
                child.BeginErrorReadLine();
                child.WaitForExit();
                return child.ExitCode;
            }
        }
        catch (Exception) { return 4; }
    }
}
