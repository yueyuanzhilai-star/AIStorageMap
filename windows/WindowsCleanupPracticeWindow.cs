namespace StorageMap.Windows
{
    using System;
    using System.Drawing;
    using System.Threading;
    using System.Threading.Tasks;
    using System.Windows.Forms;

    internal sealed class WindowsCleanupPracticeWindow : Form
    {
        private readonly WindowsCleanupPractice practice;
        private readonly Func<IWin32Window, string, string, bool> confirm;
        private readonly Label fileName;
        private readonly Label fileSize;
        private readonly Label status;
        private readonly Label feedback;
        private readonly Button action;
        private readonly Button cancel;
        private readonly Button close;
        private CancellationTokenSource pending;
        private WindowsCleanupPractice.Snapshot snapshot;
        private WindowsCleanupTransfer.Preview preview;

        internal WindowsCleanupPracticeWindow(WindowsCleanupPractice practice) : this(practice, Confirm) { }

        internal WindowsCleanupPracticeWindow(WindowsCleanupPractice practice,
                                              Func<IWin32Window, string, string, bool> confirm)
        {
            this.practice = practice;
            this.confirm = confirm;
            Text = T("Practice Cleanup", "清理演练", "清理演練");
            StartPosition = FormStartPosition.CenterParent;
            ClientSize = new Size(570, 330);
            MinimumSize = new Size(525, 350);
            AutoScaleMode = AutoScaleMode.Dpi;
            BackColor = Color.FromArgb(241, 246, 243);
            Font = new Font("Segoe UI", 10F);

            var content = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 6, Padding = new Padding(22) };
            content.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            content.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            content.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            content.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            content.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            content.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            Controls.Add(content);

            var heading = Copy("practiceTitle", Text);
            heading.Font = new Font("Segoe UI", 20F, FontStyle.Bold);
            content.Controls.Add(heading, 0, 0);
            content.Controls.Add(Copy("practiceScope", T("Practice with a generated sample cache.",
                "使用自动生成的缓存样本练习。", "使用自動產生的快取樣本練習。")), 0, 1);

            var details = new TableLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, ColumnCount = 2, RowCount = 2,
                BackColor = Color.White, Padding = new Padding(10), Margin = new Padding(0, 0, 0, 8) };
            details.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            details.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            fileName = Copy("practiceFileName", "—");
            fileName.AccessibleName = T("Sample File", "样本文件", "樣本檔案");
            fileSize = Copy("practiceFileSize", "—");
            fileSize.AccessibleName = T("Estimated Sample Size", "预计样本大小", "預估樣本大小");
            details.Controls.Add(Copy("practiceFileLabel", fileName.AccessibleName), 0, 0);
            details.Controls.Add(fileName, 1, 0);
            details.Controls.Add(Copy("practiceSizeLabel", fileSize.AccessibleName), 0, 1);
            details.Controls.Add(fileSize, 1, 1);
            content.Controls.Add(details, 0, 2);

            status = Copy("practiceStatus", "");
            feedback = Copy("practiceFeedback", "");
            status.MaximumSize = new Size(460, 0);
            feedback.MaximumSize = status.MaximumSize;
            content.Controls.Add(status, 0, 3);
            content.Controls.Add(feedback, 0, 4);

            var buttons = new FlowLayoutPanel { Dock = DockStyle.Fill, AutoSize = true,
                FlowDirection = FlowDirection.RightToLeft, WrapContents = false, Margin = Padding.Empty };
            close = Command("practiceCloseButton", T("Close", "关闭", "關閉"));
            close.Click += delegate { Close(); };
            cancel = Command("practiceCancelButton", T("Cancel", "取消", "取消"));
            cancel.Click += delegate { CancelOperation(); };
            action = Command("practiceActionButton", "");
            action.Click += ActionClicked;
            buttons.Controls.Add(close);
            buttons.Controls.Add(cancel);
            buttons.Controls.Add(action);
            content.Controls.Add(buttons, 0, 5);

            SetSnapshot(null);
            Shown += async delegate { await RunAsync(practice.Read, SetSnapshot); };
            FormClosing += delegate(object sender, FormClosingEventArgs args) {
                if (pending == null) return;
                args.Cancel = true;
                CancelOperation();
            };
            Disposed += delegate { if (pending != null) pending.Cancel(); };
        }

        private async void ActionClicked(object sender, EventArgs args)
        {
            if (pending != null) return;
            if (snapshot == null || snapshot.State == WindowsCleanupPractice.Phase.NeedsAttention)
            {
                await RunAsync(practice.Read, SetSnapshot);
                return;
            }
            switch (snapshot.State)
            {
                case WindowsCleanupPractice.Phase.Empty:
                    await RunAsync(practice.Prepare, SetSnapshot);
                    break;
                case WindowsCleanupPractice.Phase.Ready:
                    if (preview == null)
                    {
                        await RunAsync(practice.Inspect, SetPreview);
                        break;
                    }
                    WindowsCleanupTransfer.Preview selected = preview;
                    if (!confirm(this, T("Move Sample to Recovery?", "将样本移入恢复区？", "將樣本移入復原區？"),
                         T("Move the reviewed sample file to Recovery. It will still use disk space.",
                           "将预览中的样本文件移入恢复区。暂存期间仍会占用空间。", "將預覽中的樣本檔案移入復原區。暫存期間仍會占用空間。")))
                    {
                        feedback.Text = T("Move cancelled.", "已取消移入。", "已取消移入。");
                        break;
                    }
                    await RunAsync(token => practice.Stage(selected, () => !token.IsCancellationRequested, token), SetSnapshot);
                    break;
                case WindowsCleanupPractice.Phase.Held:
                    WindowsCleanupPractice.Snapshot held = snapshot;
                    if (!confirm(this, T("Restore Sample?", "恢复样本？", "復原樣本？"),
                         T("Return the saved sample file to its original practice location.",
                           "将暂存的样本文件恢复到练习目录的原位置。", "將暫存的樣本檔案復原到練習目錄的原位置。")))
                    {
                        feedback.Text = T("Restore cancelled.", "已取消恢复。", "已取消復原。");
                        break;
                    }
                    await RunAsync(token => practice.Restore(held, () => !token.IsCancellationRequested, token), result => {
                        SetSnapshot(result);
                        if (result.State == WindowsCleanupPractice.Phase.Ready)
                            feedback.Text = T("Sample restored.", "样本已恢复。", "樣本已復原。");
                    });
                    break;
            }
        }

        private async Task RunAsync<TValue>(Func<CancellationToken, TValue> work, Action<TValue> apply)
        {
            if (pending != null) return;
            var operation = new CancellationTokenSource();
            pending = operation;
            feedback.Text = T("Working with the sample…", "正在处理样本…", "正在處理樣本…");
            RenderControls();
            try
            {
                string failure = null;
                TValue result = default(TValue);
                try { result = await Task.Run(() => work(operation.Token), operation.Token); }
                catch (OperationCanceledException)
                {
                    failure = T("Sample action cancelled.", "样本操作已取消。", "樣本操作已取消。");
                }
                catch (Exception)
                {
                    failure = T("Could not complete the sample action. Check its status and try again.",
                        "样本操作未完成。请检查状态后重试。", "樣本操作未完成。請檢查狀態後再試。");
                }
                if (IsDisposed) return;
                if (failure != null)
                {
                    await RecheckAsync(failure);
                    return;
                }
                feedback.Text = "";
                apply(result);
            }
            finally
            {
                pending = null;
                operation.Dispose();
                if (!IsDisposed) RenderControls();
            }
        }

        private async Task RecheckAsync(string message)
        {
            WindowsCleanupPractice.Snapshot current = null;
            try { current = await Task.Run(() => practice.Read(CancellationToken.None)); }
            catch (Exception) { }
            if (IsDisposed) return;
            SetSnapshot(current);
            feedback.Text = message;
        }

        private void CancelOperation()
        {
            if (pending == null) return;
            pending.Cancel();
            cancel.Enabled = false;
            feedback.Text = T("Stopping the sample action…", "正在停止样本操作…", "正在停止樣本操作…");
        }

        private void SetSnapshot(WindowsCleanupPractice.Snapshot value)
        {
            snapshot = value;
            preview = null;
            status.Text = DescribeState();
            RenderControls();
        }

        private void SetPreview(WindowsCleanupTransfer.Preview value)
        {
            preview = value;
            status.Text = T("Review the sample and its size before moving it to Recovery.",
                "核对样本及其大小，然后决定是否移入恢复区。", "核對樣本及其大小，然後決定是否移入復原區。");
            RenderControls();
        }

        private string DescribeState()
        {
            if (snapshot == null) return T("Check the sample status.", "检查样本状态。", "檢查樣本狀態。");
            switch (snapshot.State)
            {
                case WindowsCleanupPractice.Phase.Empty:
                    return T("Create a sample to practice.", "创建样本后开始练习。", "建立樣本後開始練習。");
                case WindowsCleanupPractice.Phase.Ready:
                    return T("Ready to preview the sample.", "可以预览样本。", "可以預覽樣本。");
                case WindowsCleanupPractice.Phase.Held:
                    return T("Sample in Recovery. It still uses disk space.",
                        "样本已移入恢复区，仍占用磁盘空间。", "樣本已移入復原區，仍占用磁碟空間。");
                default:
                    return snapshot.RestoreConflict
                        ? T("The original name is occupied. The saved sample is still in Recovery.",
                            "原位置已有同名文件。暂存样本仍在恢复区。", "原位置已有同名檔案。暫存樣本仍在復原區。")
                        : T("The sample needs attention. Check its status again.",
                            "样本有待检查。请重新查看状态。", "樣本有待檢查。請重新查看狀態。");
            }
        }

        private void RenderControls()
        {
            action.Enabled = pending == null;
            cancel.Visible = pending != null;
            cancel.Enabled = pending != null && !pending.IsCancellationRequested;
            close.Enabled = pending == null;
            bool hasSample = snapshot != null && snapshot.State != WindowsCleanupPractice.Phase.Empty;
            fileName.Text = hasSample ? snapshot.SampleName : "—";
            long bytes = preview != null ? preview.LogicalBytes :
                hasSample && (snapshot.State == WindowsCleanupPractice.Phase.Held || snapshot.RestoreConflict) ? snapshot.LogicalBytes : 0;
            fileSize.Text = bytes > 0 ? Window.FormatSize(bytes) : "—";
            action.Text = NextCommand();
            action.AccessibleName = action.Text;
        }

        private string NextCommand()
        {
            if (snapshot == null || snapshot.State == WindowsCleanupPractice.Phase.NeedsAttention)
                return T("Check Again", "重新检查", "重新檢查");
            switch (snapshot.State)
            {
                case WindowsCleanupPractice.Phase.Empty: return T("Create Sample", "创建样本", "建立樣本");
                case WindowsCleanupPractice.Phase.Held: return T("Restore Sample…", "恢复样本…", "復原樣本…");
                default:
                    return preview == null ? T("Preview Cleanup", "预览清理", "預覽清理") :
                        T("Move Sample to Recovery…", "将样本移入恢复区…", "將樣本移入復原區…");
            }
        }

        private static bool Confirm(IWin32Window owner, string title, string message)
        {
            return MessageBox.Show(owner, message, title, MessageBoxButtons.OKCancel, MessageBoxIcon.Question,
                MessageBoxDefaultButton.Button2) == DialogResult.OK;
        }

        private static Label Copy(string name, string text)
        {
            return new Label { Name = name, Text = text, AutoSize = true, Margin = new Padding(0, 0, 12, 8) };
        }

        private static Button Command(string name, string title)
        {
            return new Button { Name = name, Text = title, AccessibleName = title,
                AutoSize = true, MinimumSize = new Size(78, 34), UseVisualStyleBackColor = true };
        }

        private static string T(string english, string simplified, string traditional)
        {
            return Window.T(english, simplified, traditional);
        }
    }
}
