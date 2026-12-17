namespace StorageMap.Windows
{
    using System;
    using System.Drawing;
    using System.Threading;
    using System.Threading.Tasks;
    using System.Windows.Forms;

    internal sealed class WindowsLiveCleanupWindow : Form
    {
        private enum Operation { Check, Stage, Restore, Release }

        private static readonly Color Canvas = Color.FromArgb(241, 246, 243);
        private static readonly Color Ink = Color.FromArgb(21, 51, 42);
        private static readonly Color SoftInk = Color.FromArgb(66, 90, 79);
        private static readonly Color Accent = Color.FromArgb(15, 88, 66);
        private static readonly Color Attention = Color.FromArgb(121, 72, 32);

        private readonly WindowsLiveCleanup service;
        private readonly Func<IWin32Window, string, string, bool> confirm;
        private readonly Label stateTitle;
        private readonly Label reason;
        private readonly TextBox source;
        private readonly TextBox recovery;
        private readonly Label estimateHeading;
        private readonly Label estimate;
        private readonly Label recoveryHeading;
        private readonly Label outcome;
        private readonly Button stage;
        private readonly Button restore;
        private readonly Button release;
        private readonly Button check;
        private readonly Button close;
        private CancellationTokenSource pending;
        private Operation activeOperation;
        private WindowsLiveCleanup.Snapshot snapshot;

        internal WindowsLiveCleanupWindow(WindowsLiveCleanup service) : this(service, Confirm) { }

        internal WindowsLiveCleanupWindow(WindowsLiveCleanup service,
                                          Func<IWin32Window, string, string, bool> confirm)
        {
            if (service == null) throw new ArgumentNullException("service");
            if (confirm == null) throw new ArgumentNullException("confirm");
            this.service = service;
            this.confirm = confirm;

            Text = T("Cache Cleanup", "缓存清理", "快取清理");
            StartPosition = FormStartPosition.CenterParent;
            ClientSize = new Size(695, 455);
            MinimumSize = new Size(610, 450);
            AutoScaleMode = AutoScaleMode.Dpi;
            BackColor = Canvas;
            ForeColor = Ink;
            Font = new Font("Segoe UI", 10F);
            MaximizeBox = false;
            MinimizeBox = false;

            var page = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 2, Padding = new Padding(22) };
            page.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            page.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            page.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            Controls.Add(page);

            var content = new TableLayoutPanel {
                Dock = DockStyle.Fill, AutoScroll = true, ColumnCount = 1, RowCount = 5,
                Margin = Padding.Empty
            };
            content.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            for (int row = 0; row < content.RowCount; row++)
                content.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            page.Controls.Add(content, 0, 0);

            var title = Copy("liveCleanupTitle", Text);
            title.Font = new Font("Segoe UI", 21F, FontStyle.Bold);
            title.ForeColor = Ink;
            content.Controls.Add(title, 0, 0);
            content.Controls.Add(Copy("liveCleanupScope", T(
                "Preview checks supported app caches. Each change requires your confirmation.",
                "检查支持的应用缓存。暂存、恢复和释放空间均需单独确认。",
                "檢查支援的應用程式快取。暫存、復原及釋放空間均需個別確認。")), 0, 1);

            var card = new TableLayoutPanel {
                Dock = DockStyle.Top, AutoSize = true, BackColor = Color.White, ColumnCount = 2,
                RowCount = 5, Padding = new Padding(13), Margin = new Padding(0, 4, 0, 10)
            };
            card.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            card.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            for (int row = 0; row < card.RowCount; row++)
                card.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            content.Controls.Add(card, 0, 2);

            stateTitle = Copy("liveCleanupState", T("Checking Caches", "正在检查缓存", "正在檢查快取"));
            stateTitle.Font = new Font("Segoe UI", 15F, FontStyle.Bold);
            stateTitle.ForeColor = Ink;
            card.Controls.Add(stateTitle, 0, 0);
            card.SetColumnSpan(stateTitle, 2);

            reason = Copy("liveCleanupReason", String.Empty);
            card.Controls.Add(reason, 0, 1);
            card.SetColumnSpan(reason, 2);

            string sourceTitle = T("Original Location", "原位置", "原位置");
            source = DisplayPath("liveCleanupSourcePath", sourceTitle);
            card.Controls.Add(Copy("liveCleanupSourceCaption", sourceTitle), 0, 2);
            card.Controls.Add(source, 1, 2);

            string recoveryTitle = T("Recovery Location", "恢复区位置", "復原區位置");
            recovery = DisplayPath("liveCleanupRecoveryPath", recoveryTitle);
            recoveryHeading = Copy("liveCleanupRecoveryCaption", recoveryTitle);
            card.Controls.Add(recoveryHeading, 0, 3);
            card.Controls.Add(recovery, 1, 3);

            estimateHeading = Copy("liveCleanupEstimateCaption", T("Estimated Space to Free", "预计释放空间", "預估可釋放空間"));
            estimate = Copy("liveCleanupEstimate", "—");
            estimate.Font = new Font("Segoe UI", 12F, FontStyle.Bold);
            estimate.ForeColor = Accent;
            card.Controls.Add(estimateHeading, 0, 4);
            card.Controls.Add(estimate, 1, 4);

            var keep = Copy("liveCleanupKeep", T(
                "Recommended to keep: conversations, project files, settings, and other app data.",
                "建议保留：会话、项目文件、设置和其他应用数据。",
                "建議保留：對話、專案檔案、設定和其他應用程式資料。"));
            keep.ForeColor = SoftInk;
            content.Controls.Add(keep, 0, 3);

            outcome = Copy("liveCleanupOutcome", String.Empty);
            content.Controls.Add(outcome, 0, 4);

            var actions = new FlowLayoutPanel {
                FlowDirection = FlowDirection.RightToLeft, WrapContents = true, AutoSize = true,
                Dock = DockStyle.Fill, Margin = new Padding(0, 8, 0, 0)
            };
            page.Controls.Add(actions, 0, 1);
            stage = Command("liveCleanupStageButton", T("Move to Recovery…", "移入恢复区…", "移入復原區…"));
            stage.BackColor = Accent;
            stage.ForeColor = Color.White;
            stage.FlatStyle = FlatStyle.Flat;
            stage.FlatAppearance.BorderSize = 0;
            stage.UseVisualStyleBackColor = false;
            stage.Click += delegate { Run(Operation.Stage); };
            release = Command("liveCleanupReleaseButton", T("Free Space…", "释放空间…", "釋放空間…"));
            release.ForeColor = Color.FromArgb(123, 44, 45);
            release.Click += delegate { Run(Operation.Release); };
            restore = Command("liveCleanupRestoreButton", T("Restore…", "恢复原位置…", "復原至原位置…"));
            restore.Click += delegate { Run(Operation.Restore); };
            check = Command("liveCleanupCheckButton", T("Check Again", "重新检查", "重新檢查"));
            check.Click += delegate { Run(Operation.Check); };
            close = Command("liveCleanupCloseButton", T("Close", "关闭", "關閉"));
            close.Click += delegate { Close(); };

            actions.Controls.Add(stage);
            actions.Controls.Add(release);
            actions.Controls.Add(restore);
            actions.Controls.Add(check);
            actions.Controls.Add(close);
            CancelButton = close;

            content.Resize += delegate {
                int width = Math.Max(1, content.ClientSize.Width - 32);
                reason.MaximumSize = new Size(width, 0);
                outcome.MaximumSize = new Size(width, 0);
            };
            Shown += delegate { Run(Operation.Check); };
            FormClosing += ClosingWithOperation;
            ShowSnapshot(null);
        }

        private async void Run(Operation action)
        {
            if (pending != null) return;
            WindowsLiveCleanup.Snapshot expected = snapshot;
            if (action != Operation.Check &&
                (!CanPerform(action, expected) || !confirm(this, ConfirmationTitle(action), ConfirmationMessage(action, expected))))
                return;
            if (IsDisposed) return;

            var operation = new CancellationTokenSource();
            pending = operation;
            activeOperation = action;
            snapshot = null;
            outcome.Text = String.Empty;
            reason.Text = String.Empty;
            stateTitle.Text = WorkingTitle(action);
            UpdateControls();
            try
            {
                WindowsLiveCleanup.Snapshot result = await Task.Run(() => Perform(action, expected, operation.Token), operation.Token);
                if (!IsDisposed)
                {
                    ShowSnapshot(result);
                    outcome.Text = CompletedAction(action, expected);
                }
            }
            catch (OperationCanceledException)
            {
                if (!IsDisposed) {
                    ShowSnapshot(null);
                    outcome.Text = T("Check cancelled. Check again to see the current state.",
                        "已取消检查。请重新检查当前状态。", "已取消檢查。請重新檢查目前狀態。");
                }
            }
            catch (Exception)
            {
                if (!IsDisposed) {
                    ShowSnapshot(null);
                    outcome.Text = T("The operation stopped. Check the current state before trying again.",
                        "操作已暂停。请重新检查当前状态后再试。", "操作已暫停。請重新檢查目前狀態後再試。");
                }
            }
            finally
            {
                pending = null;
                operation.Dispose();
                if (!IsDisposed) UpdateControls();
            }
        }

        private WindowsLiveCleanup.Snapshot Perform(Operation action, WindowsLiveCleanup.Snapshot expected,
                                                    CancellationToken cancellation)
        {
            Func<bool> authorization = delegate { return !cancellation.IsCancellationRequested; };
            switch (action)
            {
                case Operation.Stage: return service.Stage(expected, authorization, cancellation);
                case Operation.Restore: return service.Restore(expected, authorization, cancellation);
                case Operation.Release: return service.Release(expected, authorization, cancellation);
                default: return service.Read(cancellation);
            }
        }

        private void ClosingWithOperation(object sender, FormClosingEventArgs args)
        {
            if (pending == null) return;
            if (args.CloseReason == CloseReason.UserClosing && activeOperation != Operation.Check)
            {
                args.Cancel = true;
                return;
            }
            pending.Cancel();
        }

        private void ShowSnapshot(WindowsLiveCleanup.Snapshot value)
        {
            snapshot = value;
            bool held = HasRecovery(value);
            bool preview = value != null && value.State == WindowsLiveCleanup.Phase.Ready;
            source.Text = value == null || String.IsNullOrEmpty(value.SourcePath) ? "—" : value.SourcePath;
            recovery.Text = held ? value.RecoveryPath : String.Empty;
            recovery.Visible = recoveryHeading.Visible = held;
            estimateHeading.Text = held ? T("Space Still in Use", "暂存仍占用", "暫存仍占用") :
                T("Estimated Space to Free", "预计释放空间", "預估可釋放空間");
            estimate.Text = (preview || held) && value.EstimatedBytes > 0 ? Window.FormatSize(value.EstimatedBytes) : "—";
            if (value == null)
            {
                stateTitle.Text = T("Check Caches", "检查缓存", "檢查快取");
                reason.Text = String.Empty;
            }
            else
            {
                stateTitle.Text = PhaseTitle(value.State);
                reason.Text = PhaseReason(value.State);
            }
            reason.ForeColor = preview || held ? SoftInk : Attention;
            UpdateControls();
        }

        private void UpdateControls()
        {
            bool idle = pending == null;
            stage.Visible = CanPerform(Operation.Stage, snapshot);
            restore.Visible = CanPerform(Operation.Restore, snapshot);
            release.Visible = CanPerform(Operation.Release, snapshot);
            stage.Enabled = restore.Enabled = release.Enabled = check.Enabled = idle;
            close.Enabled = idle || activeOperation == Operation.Check;
        }

        private static bool HasRecovery(WindowsLiveCleanup.Snapshot value)
        {
            return value != null && !String.IsNullOrEmpty(value.RecoveryPath) &&
                (value.State == WindowsLiveCleanup.Phase.Held || value.State == WindowsLiveCleanup.Phase.RestoreConflict);
        }

        private static bool CanPerform(Operation action, WindowsLiveCleanup.Snapshot value)
        {
            if (value == null) return false;
            if (action == Operation.Stage)
                return value.State == WindowsLiveCleanup.Phase.Ready && value.EstimatedBytes > 0 &&
                    !String.IsNullOrEmpty(value.SourcePath);
            if (action == Operation.Restore)
                return HasRecovery(value) && value.State == WindowsLiveCleanup.Phase.Held &&
                    !String.IsNullOrEmpty(value.SourcePath);
            return action == Operation.Release && HasRecovery(value);
        }

        private static string PhaseTitle(WindowsLiveCleanup.Phase phase)
        {
            switch (phase)
            {
                case WindowsLiveCleanup.Phase.Ready: return T("Ready to Preview", "可预览清理", "可預覽清理");
                case WindowsLiveCleanup.Phase.AppRunning: return T("App Is Running", "应用仍在运行", "應用程式仍在執行");
                case WindowsLiveCleanup.Phase.UnsupportedVersion: return T("Version Not Supported", "当前版本未适配", "目前版本未支援");
                case WindowsLiveCleanup.Phase.NotYetVerified: return T("Needs Verification", "待核实", "待核實");
                case WindowsLiveCleanup.Phase.Held: return T("Cache in Recovery", "缓存已暂存", "快取已暫存");
                case WindowsLiveCleanup.Phase.RestoreConflict: return T("Cache Already Rebuilt", "原位置已有缓存", "原位置已有快取");
                case WindowsLiveCleanup.Phase.NeedsAttention: return T("Cleanup Paused", "清理已暂停", "清理已暫停");
                default: return T("No Verified Caches Found", "暂无可清理缓存", "暫無可清理快取");
            }
        }

        private static string PhaseReason(WindowsLiveCleanup.Phase phase)
        {
            switch (phase)
            {
                case WindowsLiveCleanup.Phase.Ready:
                    return T("This rebuildable cache is ready to move to Recovery. Freeing space is a separate step.",
                        "此缓存已验证可重建。可先暂存，需要另行确认才会释放空间。",
                        "此快取已驗證可重建。可先暫存，需要另外確認才會釋放空間。");
                case WindowsLiveCleanup.Phase.AppRunning:
                    return T("Quit the app completely, then check again.", "完全退出应用后重新检查。", "完全結束應用程式後重新檢查。");
                case WindowsLiveCleanup.Phase.UnsupportedVersion:
                    return T("The installed version does not match a verified cleanup rule.",
                        "当前安装版本没有匹配的已验证清理规则。", "目前安裝版本沒有相符的已驗證清理規則。");
                case WindowsLiveCleanup.Phase.NotYetVerified:
                    return T("Rebuild behavior for this app has not been verified. Try the generated samples in Practice Cleanup.",
                        "此应用的缓存重建尚未核实。可以在「清理演练」中用生成的样本体验流程。",
                        "此應用程式的快取重建尚未核實。可以在「清理演練」中用產生的樣本體驗流程。");
                case WindowsLiveCleanup.Phase.Held:
                    return T("The saved copy still takes up space. Restore it, or confirm permanent removal to free space.",
                        "暂存副本仍占空间。你可以恢复，也可以确认永久移除暂存副本。",
                        "暫存副本仍占空間。你可以復原，也可以確認永久移除暫存副本。");
                case WindowsLiveCleanup.Phase.RestoreConflict:
                    return T("Keep the cache at the original location. You can separately confirm removal of the saved copy.",
                        "建议保留原位置的新缓存。仍可单独确认移除暂存副本。",
                        "建議保留原位置的新快取。仍可個別確認移除暫存副本。");
                case WindowsLiveCleanup.Phase.NeedsAttention:
                    return T("The cache or recovery state could not be verified. Check again before making changes.",
                        "无法核实缓存或恢复区的状态。请重新检查后再处理。",
                        "無法核實快取或復原區的狀態。請重新檢查後再處理。");
                default:
                    return T("No non-empty cache matches a verified cleanup rule on this PC.",
                        "这台电脑暂无匹配已验证清理规则的非空缓存。", "這台電腦暫無符合已驗證清理規則的非空快取。");
            }
        }

        private static string ConfirmationTitle(Operation action)
        {
            switch (action)
            {
                case Operation.Stage: return T("Move Cache to Recovery?", "确认暂存此缓存？", "確認暫存此快取？");
                case Operation.Restore: return T("Restore Cache?", "确认恢复此缓存？", "確認復原此快取？");
                default: return T("Permanently Free Space?", "确认释放空间？", "確認釋放空間？");
            }
        }

        private static string ConfirmationMessage(Operation action, WindowsLiveCleanup.Snapshot value)
        {
            switch (action)
            {
                case Operation.Stage:
                    return String.Format(T(
                        "Move only this verified cache to Recovery. It can be restored and still takes up space.\n\n{0}",
                        "只暂存这项已核验的缓存。暂存后可以恢复，仍占用磁盘空间。\n\n{0}",
                        "只暫存這項已核實的快取。暫存後可以復原，仍占用磁碟空間。\n\n{0}"), value.SourcePath);
                case Operation.Restore:
                    return String.Format(T(
                        "Return this saved cache to its original location if that location is empty.\n\n{0}",
                        "仅在原位置为空时，将此暂存缓存恢复到原位置。\n\n{0}",
                        "只在原位置為空時，將此暫存快取復原至原位置。\n\n{0}"), value.SourcePath);
                default:
                    return String.Format(T(
                        "Permanently remove only this saved copy. Estimated space to free: {0}. This copy cannot be restored.\n\n{1}",
                        "仅永久移除此暂存副本，预计释放 {0}。这份副本无法恢复。\n\n{1}",
                        "僅永久移除此暫存副本，預估釋放 {0}。這份副本無法復原。\n\n{1}"),
                        Window.FormatSize(value.EstimatedBytes), value.RecoveryPath);
            }
        }

        private static string WorkingTitle(Operation action)
        {
            switch (action)
            {
                case Operation.Stage: return T("Moving Cache…", "正在暂存缓存…", "正在暫存快取…");
                case Operation.Restore: return T("Restoring Cache…", "正在恢复缓存…", "正在復原快取…");
                case Operation.Release: return T("Freeing Space…", "正在释放空间…", "正在釋放空間…");
                default: return T("Checking Caches…", "正在检查缓存…", "正在檢查快取…");
            }
        }

        private static string CompletedAction(Operation action, WindowsLiveCleanup.Snapshot expected)
        {
            switch (action)
            {
                case Operation.Stage:
                    return T("Moved to Recovery. The saved cache still takes up disk space.",
                        "已移入恢复区。暂存副本仍占用磁盘空间。", "已移入復原區。暫存副本仍占用磁碟空間。");
                case Operation.Restore:
                    return T("The saved cache was restored to its original location.",
                        "已将暂存缓存恢复到原位置。", "已將暫存快取復原至原位置。");
                case Operation.Release:
                    if (expected.EstimatedBytes > 0)
                        return String.Format(T("Saved copy removed. Estimated space freed: {0}.",
                            "已移除暂存副本，预计释放 {0}。", "已移除暫存副本，預估釋放 {0}。"),
                            Window.FormatSize(expected.EstimatedBytes));
                    return T("The saved copy was removed.", "已移除暂存副本。", "已移除暫存副本。");
                default:
                    return String.Empty;
            }
        }

        private static bool Confirm(IWin32Window owner, string title, string message)
        {
            return MessageBox.Show(owner, message, title, MessageBoxButtons.OKCancel, MessageBoxIcon.Warning,
                MessageBoxDefaultButton.Button2) == DialogResult.OK;
        }

        private static TextBox DisplayPath(string name, string title)
        {
            return new TextBox { Name = name, AccessibleName = title, ReadOnly = true,
                Dock = DockStyle.Fill, BorderStyle = BorderStyle.None, BackColor = Color.White,
                ForeColor = Ink, Margin = new Padding(8, 2, 0, 4) };
        }

        private static Label Copy(string name, string text)
        {
            return new Label { Name = name, AutoSize = true, Text = text, ForeColor = SoftInk,
                Margin = new Padding(0, 0, 8, 7) };
        }

        private static Button Command(string name, string title)
        {
            return new Button { Name = name, Text = title, AccessibleName = title, AutoSize = true,
                MinimumSize = new Size(78, 34), UseVisualStyleBackColor = true };
        }

        private static string T(string english, string simplified, string traditional)
        {
            return Window.T(english, simplified, traditional);
        }
    }
}
