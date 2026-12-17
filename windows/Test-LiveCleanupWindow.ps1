#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'Run this WinForms fixture in Windows PowerShell 5.1.'
}

$runner = @'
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
    internal static class LiveCleanupWindowFixture
    {
        // Keep this PowerShell 5.1 here-string ASCII for checkouts without a BOM.
        private const string MissingEstimate = "\u2014";
        private const string Entry = "0123456789abcdef_0";
        private static readonly string[] CacheParts = { "Provider fixture", "Code Cache", "js" };

        [STAThread]
        public static int Main(string[] arguments)
        {
            try
            {
                Thread.CurrentThread.CurrentUICulture = CultureInfo.GetCultureInfo("en-US");
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                SynchronizationContext.SetSynchronizationContext(new WindowsFormsSynchronizationContext());

                CheckEntryPoints(Path.Combine(arguments[0], "inventory"));
                CheckUnverifiedProvider();
                CheckConfirmationFlow(Path.Combine(arguments[0], "local"));
                Console.WriteLine("Verified hidden WinForms live and practice routes, safe default, preview, declined actions, restore, and conflict release.");
                return 0;
            }
            catch (Exception error)
            {
                Console.Error.WriteLine(error);
                return 1;
            }
        }

        private static void CheckEntryPoints(string profile)
        {
            string root = Path.Combine(profile, @"AppData\Local\Claude-Data");
            Directory.CreateDirectory(root);
            File.WriteAllText(Path.Combine(root, "fixture.txt"), "Protected");
            int live = 0;
            int practice = 0;
            using (var window = new Window(profile, Scanner.Scan,
                owner => { Check(owner != null, "Missing practice owner."); practice++; },
                owner => { Check(owner != null, "Missing live cleanup owner."); live++; }))
            {
                OpenHidden(window);
                Click(Find<Button>(window, "liveCleanupButton"));
                Check(live == 1 && practice == 0, "Opening live cleanup before scanning dispatched the wrong route.");
                Click(Find<Button>(window, "practiceCleanupButton"));
                Check(live == 1 && practice == 1, "Practice must remain a separate entry point.");

                var scan = Find<Button>(window, "scanButton");
                Click(scan);
                WaitFor(() => scan.Text == "Scan Again", "The inventory fixture did not finish scanning.");
                Check(Find<Label>(window, "detailTitle").Text == "Claude Desktop",
                    "The fixture did not enter the Claude Desktop detail.");
                var locations = Find<DataGridView>(window, "locationList");
                Check(locations.Rows.Count > 0 && Convert.ToString(locations.Rows[0].Cells[0].Value) == "Keep app data",
                    "A whole data folder was suggested for cleanup.");
                Click(Find<Button>(window, "detailLiveCleanupButton"));
                Check(live == 2 && practice == 1, "The Claude detail must open live preview.");
            }
        }

        private static void CheckUnverifiedProvider()
        {
            int requests = 0;
            using (var window = new WindowsLiveCleanupWindow(new WindowsLiveCleanup(null, null),
                (owner, title, message) => { requests++; return true; }))
            {
                OpenAndCheck(window, "Needs Verification");
                Click(Find<Button>(window, "liveCleanupStageButton"));
                Click(Find<Button>(window, "liveCleanupRestoreButton"));
                Click(Find<Button>(window, "liveCleanupReleaseButton"));
                Check(requests == 0, "An unverified provider offered a mutation confirmation.");
                Check(Find<Label>(window, "liveCleanupEstimate").Text == MissingEstimate,
                    "An unverified provider showed a release estimate.");
            }
        }

        private static void CheckConfirmationFlow(string local)
        {
            string source = Path.Combine(local, Path.Combine(CacheParts), Entry);
            string protectedPath = Path.Combine(local, "Provider fixture", "keep.txt");
            const string protectedText = "This sibling is not a cache.";
            byte[] original = Data(7);
            byte[] rebuilt = Data(8);
            Directory.CreateDirectory(Path.GetDirectoryName(source));
            File.WriteAllBytes(source, original);
            File.WriteAllText(protectedPath, protectedText);

            var transfer = new WindowsLiveCleanupTransfer(local, "window-fixture-compiled-js", CacheParts);
            var service = new WindowsLiveCleanup(transfer, () => WindowsLiveCleanup.Phase.Ready);
            bool approve = false;
            int requests = 0;
            string confirmationTitle = null;
            string confirmationText = null;
            using (var window = new WindowsLiveCleanupWindow(service, (owner, title, message) => {
                Check(owner != null, "Missing confirmation owner.");
                requests++;
                confirmationTitle = title;
                confirmationText = message;
                return approve;
            }))
            {
                OpenAndCheck(window, "Ready to Preview");
                var stage = Find<Button>(window, "liveCleanupStageButton");
                var restore = Find<Button>(window, "liveCleanupRestoreButton");
                var release = Find<Button>(window, "liveCleanupReleaseButton");
                var check = Find<Button>(window, "liveCleanupCheckButton");
                var recovery = Find<TextBox>(window, "liveCleanupRecoveryPath");
                var outcome = Find<Label>(window, "liveCleanupOutcome");
                Check(requests == 0 && Find<TextBox>(window, "liveCleanupSourcePath").Text == source &&
                    Find<Label>(window, "liveCleanupEstimate").Text != MissingEstimate && SameFile(source, original) &&
                    !Directory.Exists(Path.Combine(local, "AI Storage Map")), "The automatic preview changed the fixture or omitted its path/size.");

                Click(stage);
                Check(requests == 1 && confirmationTitle == "Move Cache to Recovery?" &&
                    confirmationText.Contains(source) && SameFile(source, original), "Declining the move did not leave the source unchanged.");

                approve = true;
                Click(stage);
                WaitForState(window, "Cache in Recovery");
                string firstSaved = recovery.Text;
                Check(requests == 2 && !File.Exists(source) && SameFile(firstSaved, original) &&
                    outcome.Text.Contains("still takes up disk space") &&
                    Find<Label>(window, "liveCleanupEstimateCaption").Text == "Space Still in Use",
                    "Confirmed move did not accurately show a saved cache still using disk space.");

                approve = false;
                Click(restore);
                Check(requests == 3 && confirmationTitle == "Restore Cache?" &&
                    confirmationText.Contains(source) && !File.Exists(source) && SameFile(firstSaved, original),
                    "Declining restore did not leave the saved copy unchanged.");
                approve = true;
                Click(restore);
                WaitForState(window, "Ready to Preview");
                Check(requests == 4 && SameFile(source, original) && !File.Exists(firstSaved) &&
                    outcome.Text.Contains("restored to its original location"),
                    "Confirmed restoration did not restore the original bytes.");

                Click(stage);
                WaitForState(window, "Cache in Recovery");
                string secondSaved = recovery.Text;
                File.WriteAllBytes(source, rebuilt);
                Click(check);
                WaitForState(window, "Cache Already Rebuilt");
                int beforeRelease = requests;
                Click(restore);
                Check(requests == beforeRelease && SameFile(source, rebuilt) && SameFile(secondSaved, original),
                    "A conflict allowed restoration or touched either copy.");

                approve = false;
                Click(release);
                Check(requests == beforeRelease + 1 && confirmationTitle == "Permanently Free Space?" &&
                    confirmationText.Contains(secondSaved) && SameFile(secondSaved, original) && SameFile(source, rebuilt),
                    "Declining permanent release did not leave both copies in place.");
                approve = true;
                Click(release);
                WaitForState(window, "Ready to Preview");
                Check(requests == beforeRelease + 2 && !File.Exists(secondSaved) && SameFile(source, rebuilt) &&
                    outcome.Text.Contains("Estimated space freed:") &&
                    File.ReadAllText(protectedPath) == protectedText, "Confirmed release touched data outside the saved fixture copy.");
            }
        }

        private static byte[] Data(byte marker)
        {
            var bytes = new byte[16 * 1024];
            byte[] header = { 0x30, 0x5c, 0x72, 0xa7, 0x1b, 0x6d, 0xfb, 0xfc };
            Array.Copy(header, bytes, header.Length);
            bytes[8] = 5;
            bytes[bytes.Length - 1] = marker;
            return bytes;
        }

        private static bool SameFile(string path, byte[] bytes)
        {
            return File.Exists(path) && File.ReadAllBytes(path).SequenceEqual(bytes);
        }

        private static void OpenHidden(Form window)
        {
            Check(window.Handle != IntPtr.Zero && !window.Visible, "The fixture form must stay hidden.");
        }

        private static void OpenAndCheck(Form window, string expectedState)
        {
            OpenHidden(window);
            typeof(Form).GetMethod("OnShown", BindingFlags.Instance | BindingFlags.NonPublic)
                .Invoke(window, new object[] { EventArgs.Empty });
            WaitForState(window, expectedState);
        }

        private static void Click(Button button)
        {
            typeof(Button).GetMethod("OnClick", BindingFlags.Instance | BindingFlags.NonPublic)
                .Invoke(button, new object[] { EventArgs.Empty });
        }

        private static T Find<T>(Form window, string name) where T : Control
        {
            Control[] found = window.Controls.Find(name, true);
            Check(found.Length == 1 && found[0] is T, "Missing control " + name + ".");
            return (T)found[0];
        }

        private static void WaitForState(Form window, string state)
        {
            var check = Find<Button>(window, "liveCleanupCheckButton");
            var title = Find<Label>(window, "liveCleanupState");
            WaitFor(() => check.Enabled && title.Text == state,
                "Expected " + state + " after live cleanup UI action.");
        }

        private static void WaitFor(Func<bool> completed, string error)
        {
            var clock = Stopwatch.StartNew();
            while (!completed() && clock.Elapsed < TimeSpan.FromSeconds(20))
            {
                Application.DoEvents();
                Thread.Sleep(15);
            }
            Check(completed(), error);
        }

        private static void Check(bool condition, string message)
        {
            if (!condition) throw new InvalidOperationException(message);
        }
    }
}
'@

$compiler = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
$temporary = Join-Path ([IO.Path]::GetTempPath()) ('StorageMapLiveWindow-' + [Guid]::NewGuid().ToString('N'))
[void] [IO.Directory]::CreateDirectory($temporary)
try {
    $fixture = Join-Path $temporary 'LiveCleanupWindowFixture.cs'
    $binary = Join-Path $temporary 'LiveCleanupWindowFixture.exe'
    [IO.File]::WriteAllText($fixture, $runner, [Text.Encoding]::UTF8)
    $sources = @('StorageInventory.cs', 'WindowsCleanupTransfer.cs', 'WindowsCleanupPractice.cs',
        'WindowsLiveCleanupTransfer.cs', 'WindowsLiveCleanup.cs', 'InventoryWindow.cs',
        'WindowsCleanupPracticeWindow.cs', 'WindowsLiveCleanupWindow.cs') |
        ForEach-Object { Join-Path $PSScriptRoot $_ }
    $arguments = @('/nologo', '/target:exe', '/platform:anycpu', '/langversion:5', '/codepage:65001',
        '/main:StorageMap.Windows.LiveCleanupWindowFixture', "/out:$binary", '/reference:System.dll',
        '/reference:System.Core.dll', '/reference:System.Drawing.dll', '/reference:System.Windows.Forms.dll') + $sources + $fixture
    & $compiler @arguments
    if ($LASTEXITCODE -ne 0) { throw 'The live cleanup window fixture failed to compile.' }
    & $binary $temporary
    if ($LASTEXITCODE -ne 0) { throw 'The live cleanup window fixture failed.' }
}
finally {
    [IO.Directory]::Delete($temporary, $true)
}
