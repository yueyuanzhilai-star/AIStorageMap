namespace StorageMap.Windows
{
    using System;
    using System.Drawing;
    using System.Globalization;
    using System.Threading;
    using System.Threading.Tasks;
    using System.Windows.Forms;

    internal sealed class Window : Form
    {
        private static readonly Color Canvas = Color.FromArgb(241, 246, 243);
        private static readonly Color Ink = Color.FromArgb(21, 51, 42);
        private static readonly Color SoftInk = Color.FromArgb(66, 90, 79);
        private static readonly Color Accent = Color.FromArgb(15, 88, 66);

        private readonly string profile;
        private readonly Func<string, CancellationToken, InventoryReport> scanInventory;
        private readonly Button scan;
        private readonly Button practice;
        private readonly Button liveCleanup;
        private readonly Label status;
        private readonly DataGridView apps;
        private readonly DataGridView locations;
        private readonly Label detailTitle;
        private readonly Button detailCleanup;
        private CancellationTokenSource pending;

        internal Window(string profile) : this(profile, Scanner.Scan) { }

        internal Window(string profile, Func<string, CancellationToken, InventoryReport> scanInventory)
            : this(profile, scanInventory, OpenPractice) { }

        internal Window(string profile, Func<string, CancellationToken, InventoryReport> scanInventory,
                        Action<IWin32Window> showPractice)
            : this(profile, scanInventory, showPractice, OpenLiveCleanup) { }

        internal Window(string profile, Func<string, CancellationToken, InventoryReport> scanInventory,
                        Action<IWin32Window> showPractice, Action<IWin32Window> showLiveCleanup)
        {
            this.profile = profile;
            this.scanInventory = scanInventory;
            Text = "AI Storage Map";
            StartPosition = FormStartPosition.CenterScreen;
            Size = new Size(1080, 660);
            MinimumSize = new Size(820, 530);
            AutoScaleMode = AutoScaleMode.Dpi;
            BackColor = Canvas;
            ForeColor = Ink;
            Font = new Font("Segoe UI", 10F);

            var page = new TableLayoutPanel { Dock = DockStyle.Fill, Padding = new Padding(22), ColumnCount = 1, RowCount = 3 };
            page.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            page.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            page.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            Controls.Add(page);

            var header = new TableLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, ColumnCount = 4, RowCount = 2, Margin = Padding.Empty };
            header.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            header.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            header.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            header.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            header.Controls.Add(Heading(T("Storage Overview", "空间总览", "空間總覽"), 25), 0, 0);
            var note = Copy(T("Scanning is read-only. Cleanup requires confirmation.",
                "扫描只读，清理需要单独确认。", "掃描是唯讀的，清理需要個別確認。"));
            note.Margin = new Padding(0, 5, 0, 18);
            header.Controls.Add(note, 0, 1);
            string practiceTitle = T("Practice Cleanup…", "清理演练…", "清理演練…");
            practice = new Button {
                Name = "practiceCleanupButton", Text = practiceTitle, AccessibleName = practiceTitle,
                AutoSize = true, MinimumSize = new Size(128, 38), Anchor = AnchorStyles.Right,
                Margin = new Padding(12, 5, 0, 5), UseVisualStyleBackColor = true
            };
            practice.Click += delegate { if (pending == null) showPractice(this); };
            header.Controls.Add(practice, 1, 0);
            header.SetRowSpan(practice, 2);
            scan = new Button {
                Name = "scanButton",
                Text = T("Start Scan", "开始扫描", "開始掃描"), AutoSize = true, MinimumSize = new Size(128, 38),
                Anchor = AnchorStyles.Right, UseVisualStyleBackColor = true,
                Margin = new Padding(12, 5, 0, 5), AccessibleName = T("Start Scan", "开始扫描", "開始掃描")
            };
            scan.Click += ScanClicked;
            header.Controls.Add(scan, 2, 0);
            header.SetRowSpan(scan, 2);

            string cleanupTitle = T("Check Cleanable Caches", "检查可清理缓存", "檢查可清理快取");
            liveCleanup = new Button {
                Name = "liveCleanupButton", Text = cleanupTitle, AccessibleName = cleanupTitle,
                AutoSize = true, MinimumSize = new Size(132, 38), Anchor = AnchorStyles.Right,
                BackColor = Accent, ForeColor = Color.White, FlatStyle = FlatStyle.Flat,
                Margin = new Padding(12, 5, 0, 5)
            };
            liveCleanup.FlatAppearance.BorderSize = 0;
            liveCleanup.Click += delegate { if (pending == null) showLiveCleanup(this); };
            header.Controls.Add(liveCleanup, 3, 0);
            header.SetRowSpan(liveCleanup, 2);
            page.Controls.Add(header, 0, 0);

            var body = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1, Margin = Padding.Empty };
            body.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 35));
            body.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 65));
            apps = Grid(T("Applications", "应用", "應用程式"));
            apps.Name = "applicationList";
            AddColumn(apps, T("Application", "应用", "應用程式"), 65, 82);
            AddColumn(apps, T("Size", "大小", "大小"), 35, 75);
            apps.SelectionChanged += delegate { ShowCurrentApp(); };
            var master = Panel(Heading(T("Applications", "应用", "應用程式"), 13), apps);
            master.Margin = new Padding(0, 0, 12, 0);
            body.Controls.Add(master, 0, 0);

            detailTitle = Heading(T("Select an application", "选择一个应用", "選擇一個應用程式"), 13);
            detailTitle.Name = "detailTitle";
            detailTitle.Anchor = AnchorStyles.Left;
            string detailCleanupTitle = T("Preview Cleanup", "预览清理", "預覽清理");
            detailCleanup = new Button {
                Name = "detailLiveCleanupButton", Text = detailCleanupTitle, AccessibleName = detailCleanupTitle,
                AutoSize = true, Anchor = AnchorStyles.Right, MinimumSize = new Size(100, 28),
                Margin = new Padding(4, 0, 0, 0), Visible = false, UseVisualStyleBackColor = true
            };
            detailCleanup.Click += delegate { if (pending == null) showLiveCleanup(this); };
            var detailHeader = new TableLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, ColumnCount = 2, RowCount = 1 };
            detailHeader.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            detailHeader.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            detailHeader.Controls.Add(detailTitle, 0, 0);
            detailHeader.Controls.Add(detailCleanup, 1, 0);
            locations = Grid(T("Location Details", "目录详情", "目錄詳情"));
            locations.Name = "locationList";
            AddColumn(locations, T("Recommendation", "处理建议", "處理建議"), 27, 90);
            AddColumn(locations, T("Location", "位置", "位置"), 41, 120);
            AddColumn(locations, T("Size", "大小", "大小"), 15, 68);
            AddColumn(locations, T("Coverage", "扫描状态", "掃描狀態"), 17, 75);
            var detail = Panel(detailHeader, locations);
            detail.Margin = Padding.Empty;
            body.Controls.Add(detail, 1, 0);
            page.Controls.Add(body, 0, 1);

            status = Copy(T("Ready to scan.", "准备扫描。", "準備掃描。"));
            status.Name = "scanStatus";
            status.Margin = new Padding(0, 12, 0, 0);
            status.AccessibleName = T("Scan Status", "扫描状态", "掃描狀態");
            page.Controls.Add(status, 0, 2);
            FormClosing += delegate { if (pending != null) pending.Cancel(); };
        }

        private async void ScanClicked(object sender, EventArgs args)
        {
            if (pending != null)
            {
                pending.Cancel();
                scan.Enabled = false;
                return;
            }

            pending = new CancellationTokenSource();
            CancellationTokenSource operation = pending;
            practice.Enabled = false;
            liveCleanup.Enabled = false;
            detailCleanup.Enabled = false;
            scan.Text = T("Cancel", "取消", "取消");
            scan.AccessibleName = scan.Text;
            status.Text = T("Scanning known locations…", "正在扫描已知目录…", "正在掃描已知目錄…");
            try
            {
                InventoryReport report = await Task.Run(() => scanInventory(profile, operation.Token), operation.Token);
                operation.Token.ThrowIfCancellationRequested();
                if (!IsDisposed) ShowReport(report);
            }
            catch (OperationCanceledException)
            {
                if (!IsDisposed) status.Text = T("Scan cancelled.", "扫描已取消。", "掃描已取消。");
            }
            catch (Exception)
            {
                if (!IsDisposed) status.Text = T("The scan could not finish. Try again.", "扫描未完成，请重试。", "掃描未完成，請再試一次。");
            }
            finally
            {
                pending = null;
                operation.Dispose();
                if (!IsDisposed)
                {
                    scan.Enabled = true;
                    practice.Enabled = true;
                    liveCleanup.Enabled = true;
                    detailCleanup.Enabled = true;
                    scan.Text = T("Scan Again", "重新扫描", "重新掃描");
                    scan.AccessibleName = scan.Text;
                }
            }
        }

        private static void OpenPractice(IWin32Window owner)
        {
            using (var dialog = new WindowsCleanupPracticeWindow(new WindowsCleanupPractice()))
                dialog.ShowDialog(owner);
        }

        private static void OpenLiveCleanup(IWin32Window owner)
        {
            using (var dialog = new WindowsLiveCleanupWindow(new WindowsLiveCleanup()))
                dialog.ShowDialog(owner);
        }

        private void ShowReport(InventoryReport report)
        {
            apps.Rows.Clear();
            foreach (AppUsage app in report.Apps)
            {
                string size = app.Coverage == Coverage.NotScanned ? Dash : FormatSize(app.Bytes);
                int index = apps.Rows.Add(app.Name, size);
                apps.Rows[index].Tag = app;
            }
            if (apps.Rows.Count > 0) apps.Rows[0].Selected = true;
            ShowCurrentApp();

            if (!report.ProfileReadable)
            {
                status.Text = T("This Windows profile could not be scanned safely.",
                    "无法安全扫描此 Windows 用户目录。", "無法安全掃描此 Windows 使用者目錄。");
                return;
            }
            if (report.Apps.Count == 0)
            {
                status.Text = T("No default Codex, Claude Desktop, or Claude Code data folders were found.",
                    "未找到 Codex、Claude 桌面版或 Claude Code 的默认数据目录。", "找不到 Codex、Claude 桌面版或 Claude Code 的預設資料目錄。");
                return;
            }
            status.Text = T("Scan complete. Protected files are kept. Unread locations show their status.",
                "扫描完成。受保护的文件应保留。未读取的位置会标明状态。", "掃描完成。受保護的檔案應保留。未讀取的位置會標明狀態。");
        }

        private void ShowCurrentApp()
        {
            if (locations == null) return;
            locations.Rows.Clear();
            AppUsage app = apps.SelectedRows.Count == 0 ? null : apps.SelectedRows[0].Tag as AppUsage;
            detailCleanup.Visible = app != null && String.Equals(app.Name, "Claude Desktop", StringComparison.Ordinal);
            if (app == null)
            {
                detailTitle.Text = T("Select an application", "选择一个应用", "選擇一個應用程式");
                return;
            }
            detailTitle.Text = app.Name;
            foreach (LocationUsage location in app.Locations)
            {
                string recommendation = location.Area == Area.WorkHistory
                    ? T("Keep work history", "保留工作记录", "保留工作紀錄")
                    : T("Keep app data", "保留应用数据", "保留應用程式資料");
                string coverage;
                switch (location.Coverage)
                {
                    case Coverage.Complete: coverage = T("Scanned", "已扫描", "已掃描"); break;
                    case Coverage.Partial: coverage = T("Partial", "部分扫描", "部分掃描"); break;
                    default: coverage = T("Not scanned", "未扫描", "未掃描"); break;
                }
                string size = location.Coverage == Coverage.NotScanned ? Dash : FormatSize(location.Bytes);
                locations.Rows.Add(recommendation, DisplayPath(location.Path), size, coverage);
            }
        }

        private string DisplayPath(string path)
        {
            if (path.StartsWith(profile, StringComparison.OrdinalIgnoreCase) && path.Length > profile.Length && path[profile.Length] == '\\')
                return "%USERPROFILE%" + path.Substring(profile.Length);
            return path;
        }

        internal static string FormatSize(long bytes)
        {
            string[] units = { "B", "KB", "MB", "GB", "TB", "PB", "EB" };
            double amount = bytes;
            int unit = 0;
            while (amount >= 1000 && unit < units.Length - 1) { amount /= 1000; unit++; }
            return amount.ToString(unit == 0 ? "N0" : "0.#", CultureInfo.CurrentCulture) + " " + units[unit];
        }

        private static Label Heading(string text, float size)
        {
            return new Label { Text = text, AutoSize = true, ForeColor = Ink,
                Font = new Font("Segoe UI", size, FontStyle.Bold), Margin = Padding.Empty };
        }

        private static Label Copy(string text)
        {
            return new Label { Text = text, AutoSize = true, ForeColor = SoftInk, Margin = Padding.Empty };
        }

        private static Control Panel(Control header, Control content)
        {
            var panel = new TableLayoutPanel { BackColor = Color.White, Dock = DockStyle.Fill,
                Padding = new Padding(10), ColumnCount = 1, RowCount = 2 };
            panel.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            panel.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            header.Margin = new Padding(0, 0, 0, 8);
            panel.Controls.Add(header, 0, 0);
            panel.Controls.Add(content, 0, 1);
            return panel;
        }

        private static DataGridView Grid(string name)
        {
            var grid = new DataGridView {
                Dock = DockStyle.Fill, Margin = Padding.Empty, ReadOnly = true, MultiSelect = false,
                AllowUserToAddRows = false, AllowUserToDeleteRows = false, AllowUserToOrderColumns = false,
                AllowUserToResizeRows = false, RowHeadersVisible = false, BackgroundColor = Color.White,
                BorderStyle = BorderStyle.None, CellBorderStyle = DataGridViewCellBorderStyle.SingleHorizontal,
                GridColor = Canvas, ColumnHeadersBorderStyle = DataGridViewHeaderBorderStyle.None, EnableHeadersVisualStyles = false,
                AutoSizeRowsMode = DataGridViewAutoSizeRowsMode.AllCells, SelectionMode = DataGridViewSelectionMode.FullRowSelect,
                AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.Fill, AccessibleName = name
            };
            grid.DefaultCellStyle.WrapMode = DataGridViewTriState.True;
            grid.DefaultCellStyle.Padding = new Padding(5, 6, 5, 6);
            grid.DefaultCellStyle.ForeColor = Ink;
            grid.DefaultCellStyle.SelectionBackColor = Color.FromArgb(215, 237, 225);
            grid.DefaultCellStyle.SelectionForeColor = Ink;
            grid.ColumnHeadersDefaultCellStyle.BackColor = Canvas;
            grid.ColumnHeadersDefaultCellStyle.ForeColor = SoftInk;
            return grid;
        }

        private static void AddColumn(DataGridView grid, string label, int weight, int minimum)
        {
            grid.Columns.Add(new DataGridViewTextBoxColumn { HeaderText = label, FillWeight = weight,
                MinimumWidth = minimum, SortMode = DataGridViewColumnSortMode.NotSortable });
        }

        private const string Dash = "—";

        internal static string T(string english, string simplified, string traditional)
        {
            string culture = CultureInfo.CurrentUICulture.Name;
            if (!culture.StartsWith("zh", StringComparison.OrdinalIgnoreCase)) return english;
            return culture.IndexOf("Hant", StringComparison.OrdinalIgnoreCase) >= 0 ||
                culture.EndsWith("-HK", StringComparison.OrdinalIgnoreCase) ||
                culture.EndsWith("-TW", StringComparison.OrdinalIgnoreCase) ||
                culture.EndsWith("-MO", StringComparison.OrdinalIgnoreCase) ? traditional : simplified;
        }
    }

    public static class WindowsApp
    {
        [STAThread]
        public static void Main()
        {
            Run();
        }

        public static void Run()
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            string profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            Application.Run(new Window(profile));
        }
    }
}
