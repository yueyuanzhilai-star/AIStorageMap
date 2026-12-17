#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'Run the WinForms smoke test in Windows PowerShell 5.1.'
}

$compiler = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
if (-not [IO.File]::Exists($compiler)) {
    throw 'The Windows .NET Framework C# compiler was not found.'
}

$source = @'
using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Threading;
using System.Windows.Forms;

namespace StorageMap.Windows
{
    internal static class InventorySmoke
    {
        [STAThread]
        public static int Main(string[] arguments)
        {
            try
            {
                Check(Thread.CurrentThread.GetApartmentState() == ApartmentState.STA, "The smoke process must run in STA.");
                Thread.CurrentThread.CurrentCulture = CultureInfo.GetCultureInfo("en-US");
                Thread.CurrentThread.CurrentUICulture = CultureInfo.GetCultureInfo("en-US");
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                SynchronizationContext.SetSynchronizationContext(new WindowsFormsSynchronizationContext());

                string profile = Path.Combine(arguments[0], "profile");
                CheckMainFlowAndCancellation(profile);
                CheckEmptyState(Path.Combine(arguments[0], "empty-profile"));
                CheckPracticeFlow(profile, Path.Combine(arguments[0], "practice-local"));
                CheckLocalizedLabels(profile, "zh-CN", "\u5f00\u59cb\u626b\u63cf", "\u5e94\u7528", "\u76ee\u5f55\u8be6\u60c5");
                CheckLocalizedLabels(profile, "zh-TW", "\u958b\u59cb\u6383\u63cf", "\u61c9\u7528\u7a0b\u5f0f", "\u76ee\u9304\u8a73\u60c5");
                Console.WriteLine("WinForms smoke checks passed: scan, selection, empty results, localization, cancellation, and sample preview, move and restore.");
                return 0;
            }
            catch (Exception error)
            {
                Console.Error.WriteLine(error);
                return 1;
            }
        }

        private static void CheckMainFlowAndCancellation(string profile)
        {
            string protectedFile = Write(profile, @".codex\sessions\entry.jsonl", 80);
            Write(profile, @".codex\config.toml", 11);
            Write(profile, @".claude\projects\project\entry.jsonl", 120);
            Write(profile, @".claude\settings.json", 13);
            Write(profile, @"unrelated\canary", 10000);
            byte[] before = File.ReadAllBytes(protectedFile);
            DateTime beforeWrite = File.GetLastWriteTimeUtc(protectedFile);
            int attempts = 0;

            using (var started = new ManualResetEventSlim(false))
            using (var window = new Window(profile, delegate(string requestedProfile, CancellationToken token) {
                if (Interlocked.Increment(ref attempts) == 1) return Scanner.Scan(requestedProfile, token);
                started.Set();
                if (!token.WaitHandle.WaitOne(TimeSpan.FromSeconds(15)))
                    throw new TimeoutException("The fixture did not receive a cancellation signal.");
                token.ThrowIfCancellationRequested();
                throw new InvalidOperationException("The cancellation token did not stop the fixture scan.");
            }))
            {
                OpenHiddenHandle(window);
                var button = Find<Button>(window, "scanButton");
                var apps = Find<DataGridView>(window, "applicationList");
                var locations = Find<DataGridView>(window, "locationList");
                var status = Find<Label>(window, "scanStatus");
                var title = Find<Label>(window, "detailTitle");
                Check(button.Text == "Start Scan" && button.AccessibleName == "Start Scan", "The initial scan command is missing.");
                Check(status.Text == "Ready to scan." && apps.Rows.Count == 0 && locations.Rows.Count == 0,
                    "The initial view should show no result rows.");
                Check(apps.ReadOnly && locations.ReadOnly && apps.RowHeadersVisible == false, "The result grids should be read-only.");
                Check(locations.Columns.Count == 4 && locations.Columns[0].HeaderText == "Recommendation" &&
                    locations.Columns[3].HeaderText == "Coverage", "The result detail headings changed.");

                InvokeHiddenClick(button);
                PumpUntil(delegate { return button.Text == "Scan Again"; }, "The initial scan did not finish.");

                Check(apps.Rows.Count == 2 && Cell(apps, 0, 0) == "Codex" && Cell(apps, 0, 1) == "91 B" &&
                    Cell(apps, 1, 0) == "Claude Code" && Cell(apps, 1, 1) == "133 B", "The application rows have unexpected content.");
                Check(title.Text == "Codex" && locations.Rows.Count == 2, "The initial selection did not populate the Codex details.");
                Check(Cell(locations, 0, 0) == "Keep work history" && Cell(locations, 0, 1) == @"%USERPROFILE%\.codex\sessions" &&
                    Cell(locations, 0, 2) == "80 B" && Cell(locations, 0, 3) == "Scanned" && Cell(locations, 1, 0) == "Keep app data",
                    "The Codex detail should label history, coverage and the abbreviated location.");
                Check(status.Text.StartsWith("Scan complete.", StringComparison.Ordinal) && button.Text == "Scan Again",
                    "The successful scan did not update the status and button label.");

                apps.CurrentCell = apps.Rows[1].Cells[0];
                apps.ClearSelection();
                apps.Rows[1].Selected = true;
                Check(title.Text == "Claude Code" && locations.Rows.Count == 2 &&
                    Cell(locations, 0, 1) == @"%USERPROFILE%\.claude\projects" && Cell(locations, 0, 2) == "120 B",
                    "Selecting the second app should refresh the details.");

                InvokeHiddenClick(button);
                PumpUntil(delegate { return started.IsSet; }, "The cancelled scan did not start.");
                Check(button.Text == "Cancel" && button.AccessibleName == "Cancel" &&
                    status.Text.StartsWith("Scanning known locations", StringComparison.Ordinal), "The running scan did not show its cancel command.");
                InvokeHiddenClick(button);
                PumpUntil(delegate { return button.Text == "Scan Again"; }, "The cancelled scan did not finish.");
                Check(status.Text == "Scan cancelled." && button.Text == "Scan Again" && button.Enabled,
                    "Cancellation did not restore the scan controls.");
                Check(apps.Rows.Count == 2 && title.Text == "Claude Code", "Cancellation should retain the prior results and selection.");
            }

            Check(before.SequenceEqual(File.ReadAllBytes(protectedFile)) && beforeWrite == File.GetLastWriteTimeUtc(protectedFile),
                "The protected fixture changed during the UI test.");
        }

        private static void CheckEmptyState(string profile)
        {
            Directory.CreateDirectory(profile);
            using (var window = new Window(profile))
            {
                OpenHiddenHandle(window);
                var button = Find<Button>(window, "scanButton");
                InvokeHiddenClick(button);
                PumpUntil(delegate { return button.Text == "Scan Again"; }, "The empty profile scan did not finish.");
                Check(Find<DataGridView>(window, "applicationList").Rows.Count == 0 &&
                    Find<DataGridView>(window, "locationList").Rows.Count == 0 &&
                    Find<Label>(window, "detailTitle").Text == "Select an application" &&
                    Find<Label>(window, "scanStatus").Text == "No default Codex, Claude Desktop, or Claude Code data folders were found.",
                    "An empty profile should display a usable empty state.");
            }
        }

        private static void CheckPracticeFlow(string profile, string localAppData)
        {
            Directory.CreateDirectory(localAppData);
            string workspace = Path.Combine(localAppData, @"AI Storage Map\Cleanup Practice v1");
            string entry = WindowsCleanupPractice.SampleName;
            string sample = Path.Combine(workspace, @"profile\Code Cache\js", entry);
            string recovery = Path.Combine(workspace, "recovery");
            string protectedFile = Path.Combine(profile, @".codex\sessions\entry.jsonl");
            byte[] protectedBefore = File.ReadAllBytes(protectedFile);
            bool opened = false;
            using (var main = new Window(profile, Scanner.Scan, delegate(IWin32Window owner) { opened = owner != null; }))
            {
                OpenHiddenHandle(main);
                var launch = Find<Button>(main, "practiceCleanupButton");
                Check(launch.Text == "Practice Cleanup\u2026", "The separate practice command should appear on the scan page.");
                InvokeHiddenClick(launch);
                Check(opened && Find<DataGridView>(main, "applicationList").Rows.Count == 0,
                    "Practice should open independently of the real scan results.");
            }

            bool approve = false;
            string prompt = null;
            Func<IWin32Window, string, string, bool> confirm = delegate(IWin32Window owner, string title, string message) {
                Check(owner != null && !String.IsNullOrEmpty(message), "Practice confirmation must identify the action.");
                prompt = title;
                return approve;
            };
            byte[] original;
            DateTime originalWrite;
            string saved;
            using (var dialog = new WindowsCleanupPracticeWindow(new WindowsCleanupPractice(localAppData), confirm))
            {
                OpenHiddenHandle(dialog);
                InvokeHiddenShown(dialog);
                var action = Find<Button>(dialog, "practiceActionButton");
                var status = Find<Label>(dialog, "practiceStatus");
                PumpUntil(delegate { return action.Enabled && action.Text == "Create Sample"; }, "Practice did not load its empty state.");
                Check(Find<Label>(dialog, "practiceScope").Text.IndexOf("sample", StringComparison.OrdinalIgnoreCase) >= 0 &&
                    !Directory.Exists(workspace), "Opening practice must indicate sample scope without creating files.");

                InvokeHiddenClick(action);
                PumpUntil(delegate { return action.Enabled && action.Text == "Preview Cleanup"; }, "Could not create the sample.");
                original = File.ReadAllBytes(sample);
                originalWrite = File.GetLastWriteTimeUtc(sample);
                InvokeHiddenClick(action);
                PumpUntil(delegate { return action.Enabled && action.Text == "Move Sample to Recovery\u2026"; }, "Could not preview the sample.");
                Check(Find<Label>(dialog, "practiceFileName").Text == entry &&
                    Find<Label>(dialog, "practiceFileSize").Text == Window.FormatSize(original.LongLength) &&
                    original.SequenceEqual(File.ReadAllBytes(sample)) && File.GetLastWriteTimeUtc(sample) == originalWrite &&
                    RecoveryPayloads(recovery, entry).Length == 0,
                    "Preview must show exact sample and logical size without moving or changing it.");

                InvokeHiddenClick(action);
                Check(prompt == "Move Sample to Recovery?" && original.SequenceEqual(File.ReadAllBytes(sample)) &&
                    RecoveryPayloads(recovery, entry).Length == 0, "Declining must keep the original sample in place.");

                approve = true;
                InvokeHiddenClick(action);
                PumpUntil(delegate { return action.Enabled && action.Text == "Restore Sample\u2026"; }, "Confirmed move did not finish.");
                saved = RecoveryPayloads(recovery, entry).Single();
                Check(!File.Exists(sample) && original.SequenceEqual(File.ReadAllBytes(saved)) &&
                    status.Text.IndexOf("still uses disk space", StringComparison.Ordinal) >= 0,
                    "A held sample must remain recoverable and show that it still occupies space.");
            }

            using (var reopened = new WindowsCleanupPracticeWindow(new WindowsCleanupPractice(localAppData), confirm))
            {
                OpenHiddenHandle(reopened);
                InvokeHiddenShown(reopened);
                var action = Find<Button>(reopened, "practiceActionButton");
                PumpUntil(delegate { return action.Enabled && action.Text == "Restore Sample\u2026"; }, "Reopened practice lost the held sample.");
                byte[] conflict = { 1, 2, 3 };
                File.WriteAllBytes(sample, conflict);
                InvokeHiddenClick(action);
                PumpUntil(delegate { return action.Enabled && action.Text == "Check Again"; }, "Restore conflict was not shown.");
                Check(Find<Label>(reopened, "practiceStatus").Text.IndexOf("original name is occupied", StringComparison.Ordinal) >= 0 &&
                    conflict.SequenceEqual(File.ReadAllBytes(sample)) && original.SequenceEqual(File.ReadAllBytes(saved)),
                    "A restore conflict must preserve both the saved file and the new file.");

                File.Delete(sample);
                InvokeHiddenClick(action);
                PumpUntil(delegate { return action.Enabled && action.Text == "Restore Sample\u2026"; }, "Practice did not recheck the conflict.");
                approve = false;
                InvokeHiddenClick(action);
                Check(prompt == "Restore Sample?" && !File.Exists(sample) && File.Exists(saved), "Declining restore moved the saved sample.");
                approve = true;
                InvokeHiddenClick(action);
                PumpUntil(delegate { return action.Enabled && action.Text == "Preview Cleanup"; }, "Confirmed restore did not finish.");
                Check(original.SequenceEqual(File.ReadAllBytes(sample)) && File.GetLastWriteTimeUtc(sample) == originalWrite &&
                    !File.Exists(saved), "Restore did not put the same sample back at its original path.");
            }
            Check(protectedBefore.SequenceEqual(File.ReadAllBytes(protectedFile)), "Practice affected scanned profile data.");
        }

        private static string[] RecoveryPayloads(string recovery, string entry)
        {
            if (!Directory.Exists(recovery)) return new string[0];
            return Directory.GetFiles(recovery, entry + ".*").Where(path =>
                Path.GetFileName(path).Length == entry.Length + 1 + 64).ToArray();
        }

        private static void CheckLocalizedLabels(string profile, string locale, string scan, string apps, string locations)
        {
            Thread.CurrentThread.CurrentUICulture = CultureInfo.GetCultureInfo(locale);
            using (var window = new Window(profile))
            {
                OpenHiddenHandle(window);
                Check(Find<Button>(window, "scanButton").Text == scan &&
                    Find<DataGridView>(window, "applicationList").AccessibleName == apps &&
                    Find<DataGridView>(window, "locationList").AccessibleName == locations &&
                    Find<Button>(window, "practiceCleanupButton").AccessibleName ==
                        (locale == "zh-TW" ? "\u6e05\u7406\u6f14\u7df4\u2026" : "\u6e05\u7406\u6f14\u7ec3\u2026"),
                    "The localized WinForms controls changed for " + locale + ".");
            }
        }

        private static void OpenHiddenHandle(Form window)
        {
            Check(window.Handle != IntPtr.Zero && !window.Visible, "The smoke window must remain hidden.");
        }

        private static T Find<T>(Form window, string name) where T : Control
        {
            Control[] matches = window.Controls.Find(name, true);
            if (matches.Length != 1 || !(matches[0] is T)) throw new InvalidOperationException("Missing control " + name + ".");
            return (T)matches[0];
        }

        private static string Cell(DataGridView grid, int row, int column)
        {
            return Convert.ToString(grid.Rows[row].Cells[column].Value, CultureInfo.CurrentCulture);
        }

        private static string Write(string profile, string relativePath, int bytes)
        {
            string path = Path.Combine(profile, relativePath);
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            File.WriteAllBytes(path, new byte[bytes]);
            return path;
        }

        private static void InvokeHiddenClick(Button button)
        {
            // Call the actual managed click event without showing the form or sending OS input.
            var onClick = typeof(Button).GetMethod("OnClick", BindingFlags.Instance | BindingFlags.NonPublic);
            if (onClick == null) throw new MissingMethodException("Button.OnClick");
            onClick.Invoke(button, new object[] { EventArgs.Empty });
        }

        private static void InvokeHiddenShown(Form window)
        {
            var onShown = typeof(Form).GetMethod("OnShown", BindingFlags.Instance | BindingFlags.NonPublic);
            if (onShown == null) throw new MissingMethodException("Form.OnShown");
            onShown.Invoke(window, new object[] { EventArgs.Empty });
        }

        private static void PumpUntil(Func<bool> condition, string message)
        {
            var timeout = Stopwatch.StartNew();
            while (!condition())
            {
                if (timeout.Elapsed > TimeSpan.FromSeconds(20)) throw new TimeoutException(message);
                Application.DoEvents();
                Thread.Sleep(1);
            }
        }

        private static void Check(bool correct, string message)
        {
            if (!correct) throw new InvalidOperationException(message);
        }
    }
}
'@

$fixture = Join-Path ([IO.Path]::GetTempPath()) ('StorageMapWinForms-' + [Guid]::NewGuid().ToString('N'))
[void] [IO.Directory]::CreateDirectory($fixture)
try {
    $inputFile = Join-Path $fixture 'InventorySmoke.cs'
    $executable = Join-Path $fixture 'InventorySmoke.exe'
    [IO.File]::WriteAllText($inputFile, $source, [Text.Encoding]::UTF8)
    $compilerArguments = @(
        '/nologo', '/target:exe', '/platform:anycpu', '/optimize+', '/langversion:5', '/codepage:65001',
        '/main:StorageMap.Windows.InventorySmoke', "/out:$executable",
        '/reference:System.dll', '/reference:System.Core.dll',
        '/reference:System.Drawing.dll', '/reference:System.Windows.Forms.dll',
        (Join-Path $PSScriptRoot 'StorageInventory.cs'), (Join-Path $PSScriptRoot 'InventoryWindow.cs'),
        (Join-Path $PSScriptRoot 'WindowsCleanupTransfer.cs'), (Join-Path $PSScriptRoot 'WindowsCleanupPractice.cs'),
        (Join-Path $PSScriptRoot 'WindowsCleanupPracticeWindow.cs'),
        (Join-Path $PSScriptRoot 'WindowsLiveCleanupTransfer.cs'), (Join-Path $PSScriptRoot 'WindowsLiveCleanup.cs'),
        (Join-Path $PSScriptRoot 'WindowsLiveCleanupWindow.cs'), $inputFile
    )
    & $compiler @compilerArguments
    if ($LASTEXITCODE -ne 0 -or -not [IO.File]::Exists($executable)) {
        throw "WinForms smoke compilation failed with exit code $LASTEXITCODE."
    }

    & $executable $fixture
    if ($LASTEXITCODE -ne 0) {
        throw "WinForms smoke test failed with exit code $LASTEXITCODE."
    }
}
finally {
    [IO.Directory]::Delete($fixture, $true)
}
