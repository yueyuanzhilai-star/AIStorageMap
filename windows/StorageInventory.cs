using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using Microsoft.Win32.SafeHandles;

namespace StorageMap.Windows
{
    public enum Area { WorkHistory, OtherState }
    public enum Coverage { Complete, Partial, NotScanned }

    public sealed class LocationUsage
    {
        public string Path { get; private set; }
        public Area Area { get; private set; }
        public Coverage Coverage { get; internal set; }
        public long Bytes { get; internal set; }
        public long AllocatedBytes { get; internal set; }
        public long SparseSavingsBytes { get { return Bytes > AllocatedBytes ? Bytes - AllocatedBytes : 0; } }
        public int DeduplicatedHardLinkCount { get; internal set; }
        public int SkippedEntries { get; internal set; }

        internal LocationUsage(string path, Area area)
        {
            Path = path;
            Area = area;
            Coverage = Coverage.NotScanned;
        }
    }

    public sealed class AppUsage
    {
        public string Name { get; private set; }
        public IList<LocationUsage> Locations { get; private set; }

        public long Bytes
        {
            get
            {
                long total = 0;
                foreach (LocationUsage location in Locations)
                    total = Scanner.AddBytes(total, location.Bytes);
                return total;
            }
        }

        public long AllocatedBytes
        {
            get
            {
                long total = 0;
                foreach (LocationUsage location in Locations)
                    total = Scanner.AddBytes(total, location.AllocatedBytes);
                return total;
            }
        }

        public long SparseSavingsBytes
        {
            get
            {
                long total = 0;
                foreach (LocationUsage location in Locations)
                    total = Scanner.AddBytes(total, location.SparseSavingsBytes);
                return total;
            }
        }

        public int DeduplicatedHardLinkCount
        {
            get
            {
                int total = 0;
                foreach (LocationUsage location in Locations)
                    total = location.DeduplicatedHardLinkCount > int.MaxValue - total ? int.MaxValue : total + location.DeduplicatedHardLinkCount;
                return total;
            }
        }

        public Coverage Coverage
        {
            get
            {
                bool measured = false;
                bool incomplete = false;
                foreach (LocationUsage location in Locations)
                {
                    measured |= location.Coverage != Coverage.NotScanned;
                    incomplete |= location.Coverage != Coverage.Complete;
                }
                return measured ? (incomplete ? Coverage.Partial : Coverage.Complete) : Coverage.NotScanned;
            }
        }

        internal AppUsage(string name, List<LocationUsage> locations)
        {
            Name = name;
            Locations = locations.AsReadOnly();
        }
    }

    public sealed class InventoryReport
    {
        public bool ProfileReadable { get; private set; }
        public IList<AppUsage> Apps { get; private set; }

        internal InventoryReport(bool profileReadable, List<AppUsage> apps)
        {
            ProfileReadable = profileReadable;
            Apps = apps.AsReadOnly();
        }
    }

    public static class Scanner
    {
        private const int MaximumDepth = 256;

        private sealed class Rule
        {
            internal readonly string Name;
            internal readonly string[] Folders;
            internal readonly HashSet<string> HistoryFolders;
            internal readonly HashSet<string> HistoryFiles;

            internal Rule(string name, string[] folders, string[] historyFolders, string[] historyFiles)
            {
                Name = name;
                Folders = folders;
                HistoryFolders = new HashSet<string>(historyFolders, StringComparer.OrdinalIgnoreCase);
                HistoryFiles = new HashSet<string>(historyFiles, StringComparer.OrdinalIgnoreCase);
            }

            internal bool IsHistory(string name)
            {
                return HistoryFolders.Contains(name) || HistoryFiles.Contains(name);
            }
        }

        private static readonly Rule[] Rules = {
            new Rule("Codex", new[] { ".codex" }, new[] { "sessions", "archived_sessions" }, new[] { "history.jsonl" }),
            new Rule("Claude Code", new[] { ".claude" }, new[] { "projects", "file-history" }, new[] { "history.jsonl" }),
            new Rule("Claude Desktop", new[] { @"AppData\Local\Claude-Data", @"AppData\Roaming\Claude" },
                new string[0], new string[0]),
            new Rule("Cursor", new[] { @"AppData\Roaming\Cursor", ".cursor" }, new[] { "projects" }, new string[0]),
            new Rule("Trae", new[] { @"AppData\Roaming\Trae", ".trae" }, new string[0], new string[0]),
            new Rule("Continue", new[] { ".continue" }, new[] { "sessions" }, new string[0]),
            new Rule("Cline", new[] { @"AppData\Roaming\Code\User\globalStorage\saoudrizwan.claude-dev", ".cline" },
                new[] { "tasks", "checkpoints" }, new string[0]),
            new Rule("Roo Code", new[] { @"AppData\Roaming\Code\User\globalStorage\rooveterinaryinc.roo-cline" },
                new[] { "tasks", "checkpoints" }, new string[0]),
            new Rule("Hugging Face Cache", new[] {
                @".cache\huggingface\hub", @".cache\huggingface\datasets",
                @".cache\huggingface\xet", @".cache\huggingface\assets"
            }, new string[0], new string[0]),
            new Rule("Ollama", new[] { @".ollama\models", @".ollama\logs" }, new string[0], new string[0]),
            new Rule("LM Studio", new[] { @".lmstudio\models", @".lmstudio\conversations", @".lmstudio\config-presets" },
                new string[0], new string[0]),
            new Rule("Goose", new[] { @"AppData\Roaming\Block\goose\data", @"AppData\Roaming\Goose", @".local\share\goose" },
                new[] { "sessions" }, new string[0]),
            new Rule("Playwright / Browser MCP", new[] { @"AppData\Local\ms-playwright" }, new string[0], new string[0]),
            new Rule("uv Cache", new[] { @"AppData\Local\uv\cache" }, new string[0], new string[0]),
            new Rule("Aider", new[] { @"AppData\Local\aider", @".aider\caches" }, new string[0], new string[0]),
            new Rule("OpenHands", new[] { ".openhands", ".openhands-state" }, new[] { "sessions" }, new string[0]),
            // OpenCode uses Unix-style XDG paths cross-platform on Windows (~/.local/share/opencode & ~/.cache/opencode).
            new Rule("OpenCode", new[] { @".local\share\opencode", @".cache\opencode" }, new string[0], new string[0]),
            new Rule("llama.cpp", new[] { @"AppData\Local\llama.cpp", @".cache\llama.cpp" }, new string[0], new string[0]),
            new Rule("ComfyUI", new[] {
                @"Documents\ComfyUI\models", @"Documents\ComfyUI\output",
                @"AppData\Roaming\ComfyUI\logs", @"AppData\Roaming\ComfyUI\Cache",
                @"AppData\Roaming\ComfyUI\GPUCache", @"AppData\Local\ComfyUI"
            }, new string[0], new string[0]),
            // Strictly exclude Jan data\settings and jan\settings where provider API keys may be stored.
            new Rule("Jan", new[] {
                @"AppData\Roaming\Jan\data\models", @"AppData\Roaming\Jan\data\threads",
                @"AppData\Roaming\Jan\data\logs", @"jan\models", @"jan\threads", @"jan\logs"
            }, new[] { "threads" }, new string[0]),
            new Rule("Kilo Code", new[] { @"AppData\Roaming\Code\User\globalStorage\kilocode.kilo-code" },
                new[] { "tasks", "checkpoints" }, new string[0]),
            new Rule("PyTorch / Whisper Cache", new[] { @".cache\torch", @".cache\whisper" }, new string[0], new string[0])
        };

        public static InventoryReport Scan(string profilePath, CancellationToken cancellation)
        {
            var apps = new List<AppUsage>();
            string profile = Path.GetFullPath(profilePath);
            string drive = Path.GetPathRoot(profile);
            // The default scan is for local Windows profiles. Do not discover shares, devices or arbitrary mounts.
            if (drive == null || drive.Length != 3 || drive[1] != ':' || drive[2] != '\\' ||
                Native.GetDriveType(drive) != Native.FixedDrive)
                return new InventoryReport(false, apps);

            var ancestors = new List<SafeFileHandle>();
            string path = @"\\?\" + drive;
            try
            {
                if (!HoldLocalDirectory(path, ancestors)) return new InventoryReport(false, apps);
                foreach (string segment in profile.Substring(drive.Length).Split(new[] { '\\' }, StringSplitOptions.RemoveEmptyEntries))
                {
                    cancellation.ThrowIfCancellationRequested();
                    path = ChildPath(path, segment);
                    if (!HoldLocalDirectory(path, ancestors)) return new InventoryReport(false, apps);
                }

                var seen = new HashSet<FileId>();
                foreach (Rule rule in Rules)
                {
                    cancellation.ThrowIfCancellationRequested();
                    AppUsage app = ScanApp(rule, path, seen, cancellation);
                    if (app != null) apps.Add(app);
                }
                return new InventoryReport(true, apps);
            }
            finally
            {
                for (int index = ancestors.Count - 1; index >= 0; index--) ancestors[index].Dispose();
            }
        }

        private static bool HoldLocalDirectory(string path, List<SafeFileHandle> ancestors)
        {
            Native.FileInfo info;
            int error;
            SafeFileHandle handle = Open(path, true, out info, out error);
            if (handle == null) return false;
            ancestors.Add(handle);
            return true;
        }

        private static AppUsage ScanApp(Rule rule, string profile, HashSet<FileId> seen, CancellationToken cancellation)
        {
            var locations = new List<LocationUsage>();
            foreach (string folder in rule.Folders)
                ScanKnownRoot(rule, profile, folder, locations, seen, cancellation);
            return locations.Count == 0 ? null : new AppUsage(rule.Name, locations);
        }

        private static void ScanKnownRoot(Rule rule, string profile, string folder, List<LocationUsage> locations,
            HashSet<FileId> seen, CancellationToken cancellation)
        {
            var held = new List<SafeFileHandle>();
            string path = profile;
            string[] segments = folder.Split('\\');
            try
            {
                for (int index = 0; index < segments.Length; index++)
                {
                    cancellation.ThrowIfCancellationRequested();
                    path = ChildPath(path, segments[index]);
                    Native.FileInfo info;
                    int error;
                    SafeFileHandle directory = Open(path, true, out info, out error);
                    if (directory == null)
                    {
                        if (index == segments.Length - 1 && error != Native.FileNotFound && error != Native.PathNotFound)
                        {
                            var blocked = NewLocation(path, Area.OtherState);
                            MarkSkipped(blocked);
                            locations.Add(blocked);
                        }
                        return;
                    }
                    held.Add(directory);
                }

                foreach (string name in rule.HistoryFolders)
                    CaptureHistory(path, name, true, locations, seen, cancellation);
                foreach (string name in rule.HistoryFiles)
                    CaptureHistory(path, name, false, locations, seen, cancellation);

                var state = NewLocation(path, Area.OtherState);
                MeasureDirectory(path, state, seen, cancellation, 0, rule);
                locations.Add(state);
            }
            finally
            {
                for (int index = held.Count - 1; index >= 0; index--) held[index].Dispose();
            }
        }

        private static void CaptureHistory(string parent, string name, bool directory, List<LocationUsage> locations,
            HashSet<FileId> seen, CancellationToken cancellation)
        {
            cancellation.ThrowIfCancellationRequested();
            string path = ChildPath(parent, name);
            var result = NewLocation(path, Area.WorkHistory);
            Native.FileInfo info;
            int error;
            using (SafeFileHandle handle = Open(path, directory, out info, out error))
            {
                if (handle == null)
                {
                    if (error == Native.FileNotFound || error == Native.PathNotFound) return;
                    MarkSkipped(result);
                }
                else if (directory)
                {
                    MeasureDirectory(path, result, seen, cancellation, 0, null);
                }
                else
                {
                    result.Coverage = Coverage.Complete;
                    MeasureFile(path, info, result, seen);
                }
            }
            locations.Add(result);
        }

        private static void MeasureDirectory(string path, LocationUsage location, HashSet<FileId> seen,
            CancellationToken cancellation, int depth, Rule excludeHistory)
        {
            cancellation.ThrowIfCancellationRequested();
            Native.FindData entry;
            using (Native.FindHandle search = Native.FindFirstFile(ChildPath(path, "*"), out entry))
            {
                if (search.IsInvalid)
                {
                    if (Marshal.GetLastWin32Error() == Native.FileNotFound)
                    {
                        if (location.Coverage == Coverage.NotScanned) location.Coverage = Coverage.Complete;
                    }
                    else
                    {
                        MarkSkipped(location);
                    }
                    return;
                }

                if (location.Coverage == Coverage.NotScanned) location.Coverage = Coverage.Complete;
                do
                {
                    cancellation.ThrowIfCancellationRequested();
                    if (entry.Name == "." || entry.Name == ".." ||
                        (excludeHistory != null && excludeHistory.IsHistory(entry.Name))) continue;
                    if (IsBlocked(entry.Attributes))
                    {
                        MarkSkipped(location);
                        continue;
                    }

                    bool directory = (entry.Attributes & Native.Directory) != 0;
                    if (directory && depth >= MaximumDepth)
                    {
                        MarkSkipped(location);
                        continue;
                    }

                    string childPath = ChildPath(path, entry.Name);
                    Native.FileInfo info;
                    int error;
                    using (SafeFileHandle child = Open(childPath, directory, out info, out error))
                    {
                        if (child == null) MarkSkipped(location);
                        else if (directory) MeasureDirectory(childPath, location, seen, cancellation, depth + 1, null);
                        else MeasureFile(childPath, info, location, seen);
                    }
                }
                while (Native.FindNextFile(search, out entry));

                if (Marshal.GetLastWin32Error() != Native.NoMoreFiles) MarkSkipped(location);
            }
        }

        private static SafeFileHandle Open(string path, bool directory, out Native.FileInfo info, out int error)
        {
            uint sharing = directory ? Native.ShareRead : Native.ShareRead | Native.ShareWrite | Native.ShareDelete;
            uint access = Native.ReadAttributes | (directory ? Native.ListDirectory : 0);
            SafeFileHandle handle = Native.CreateFile(path, access, sharing, IntPtr.Zero, Native.OpenExisting,
                Native.BackupSemantics | Native.OpenReparsePoint | Native.OpenNoRecall, IntPtr.Zero);
            if (handle.IsInvalid)
            {
                error = Marshal.GetLastWin32Error();
                info = new Native.FileInfo();
                handle.Dispose();
                return null;
            }

            error = Native.AccessDenied;
            if (Native.GetFileInformationByHandle(handle, out info) && !IsBlocked(info.Attributes) &&
                ((info.Attributes & Native.Directory) != 0) == directory)
                return handle;

            handle.Dispose();
            return null;
        }

        private static bool IsBlocked(uint attributes)
        {
            return (attributes & (Native.ReparsePoint | Native.Offline | Native.RecallOnOpen | Native.RecallOnDataAccess)) != 0;
        }

        private static string ChildPath(string parent, string child)
        {
            return parent.EndsWith("\\", StringComparison.Ordinal) ? parent + child : parent + "\\" + child;
        }

        private static LocationUsage NewLocation(string extendedPath, Area area)
        {
            return new LocationUsage(extendedPath.Substring(4), area);
        }

        private static void MarkSkipped(LocationUsage location)
        {
            if (location.SkippedEntries < int.MaxValue) location.SkippedEntries++;
            if (location.Coverage == Coverage.Complete) location.Coverage = Coverage.Partial;
        }

        private static void MeasureFile(string extendedPath, Native.FileInfo info, LocationUsage location, HashSet<FileId> seen)
        {
            if ((info.IndexHigh != 0 || info.IndexLow != 0) && !seen.Add(new FileId(info)))
            {
                if (info.LinkCount > 1 && location.DeduplicatedHardLinkCount < int.MaxValue)
                    location.DeduplicatedHardLinkCount++;
                return;
            }
            ulong size = ((ulong)info.SizeHigh << 32) | info.SizeLow;
            long logicalBytes = size > long.MaxValue ? long.MaxValue : (long)size;
            long allocatedBytes = logicalBytes;
            if ((info.Attributes & (Native.SparseFile | Native.Compressed)) != 0)
            {
                uint high;
                uint low = Native.GetCompressedFileSize(extendedPath, out high);
                if (low != Native.InvalidFileSize || Marshal.GetLastWin32Error() == 0)
                {
                    ulong compressed = ((ulong)high << 32) | low;
                    allocatedBytes = compressed > long.MaxValue ? long.MaxValue : (long)compressed;
                }
            }
            location.Bytes = AddBytes(location.Bytes, logicalBytes);
            location.AllocatedBytes = AddBytes(location.AllocatedBytes, allocatedBytes);
        }

        internal static long AddBytes(long current, long added)
        {
            return added > long.MaxValue - current ? long.MaxValue : current + added;
        }

        private struct FileId : IEquatable<FileId>
        {
            private readonly uint volume;
            private readonly uint high;
            private readonly uint low;

            internal FileId(Native.FileInfo info) { volume = info.Volume; high = info.IndexHigh; low = info.IndexLow; }
            public bool Equals(FileId other) { return volume == other.volume && high == other.high && low == other.low; }
            public override bool Equals(object other) { return other is FileId && Equals((FileId)other); }
            public override int GetHashCode() { unchecked { return (((int)volume * 397) ^ (int)high) * 397 ^ (int)low; } }
        }

        private static class Native
        {
            internal const uint FixedDrive = 3, ReadAttributes = 0x80, ListDirectory = 1;
            internal const uint ShareRead = 1, ShareWrite = 2, ShareDelete = 4, OpenExisting = 3;
            internal const uint BackupSemantics = 0x02000000, OpenReparsePoint = 0x00200000, OpenNoRecall = 0x00100000;
            internal const uint Directory = 0x10, SparseFile = 0x200, ReparsePoint = 0x400, Compressed = 0x800, Offline = 0x1000;
            internal const uint RecallOnOpen = 0x00040000, RecallOnDataAccess = 0x00400000;
            internal const uint InvalidFileSize = 0xFFFFFFFF;
            internal const int FileNotFound = 2, PathNotFound = 3, AccessDenied = 5, NoMoreFiles = 18;

            [StructLayout(LayoutKind.Sequential)]
            internal struct FileInfo
            {
                internal uint Attributes;
                internal System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Modified;
                internal uint Volume, SizeHigh, SizeLow, LinkCount, IndexHigh, IndexLow;
            }

            [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
            internal struct FindData
            {
                internal uint Attributes;
                internal System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Modified;
                internal uint SizeHigh, SizeLow, Reserved0, Reserved1;
                [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] internal string Name;
                [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] internal string AlternateName;
            }

            internal sealed class FindHandle : SafeHandleZeroOrMinusOneIsInvalid
            {
                public FindHandle() : base(true) { }
                protected override bool ReleaseHandle() { return FindClose(handle); }
            }

            [DllImport("kernel32.dll", EntryPoint = "CreateFileW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
            internal static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

            [DllImport("kernel32.dll", SetLastError = true)]
            [return: MarshalAs(UnmanagedType.Bool)]
            internal static extern bool GetFileInformationByHandle(SafeFileHandle handle, out FileInfo info);

            [DllImport("kernel32.dll", EntryPoint = "FindFirstFileW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
            internal static extern FindHandle FindFirstFile(string search, out FindData data);

            [DllImport("kernel32.dll", EntryPoint = "FindNextFileW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
            [return: MarshalAs(UnmanagedType.Bool)]
            internal static extern bool FindNextFile(FindHandle handle, out FindData data);

            [DllImport("kernel32.dll")]
            [return: MarshalAs(UnmanagedType.Bool)]
            private static extern bool FindClose(IntPtr handle);

            [DllImport("kernel32.dll", EntryPoint = "GetDriveTypeW", CharSet = CharSet.Unicode, ExactSpelling = true)]
            internal static extern uint GetDriveType(string root);

            [DllImport("kernel32.dll", EntryPoint = "GetCompressedFileSizeW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
            internal static extern uint GetCompressedFileSize(string fileName, out uint highOrderSize);
        }
    }
}
