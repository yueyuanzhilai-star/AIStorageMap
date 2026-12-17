#requires -Version 5.1
[CmdletBinding()]
param(
    [switch] $ProbeRuntime,
    [ValidateSet('JavaScript', 'GpuShader')] [string] $CacheTarget = 'JavaScript',
    [switch] $ExerciseShippedRenderer,
    [switch] $TraceShippedStartup
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# This test can install and start an exact package in a fresh GitHub-hosted VM.
# Running it on a developer workstation or a self-hosted runner is outside scope.
if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or
    $env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
    [String]::IsNullOrWhiteSpace($env:RUNNER_TEMP) -or -not [Environment]::Is64BitOperatingSystem) {
    throw 'This probe requires a disposable GitHub-hosted x64 Windows runner and Windows PowerShell 5.1.'
}
if (($ExerciseShippedRenderer -or $TraceShippedStartup) -and
    (-not $ProbeRuntime -or $CacheTarget -cne 'JavaScript' -or $env:RUNNER_ARCH -ne 'X64')) {
    throw 'The shipped renderer diagnostics require the opt-in JavaScript runtime test on an x64 runner.'
}
if ($ExerciseShippedRenderer -and $TraceShippedStartup) {
    throw 'Select either the plain shipped startup trace or the shipped renderer exercise.'
}

$version = [Version] '4.23118.0.0'
$packageUrl = 'https://downloads.claude.ai/releases/win32/x64/4.23118.0/Claude-8175c354eda704cea00fdeddfa69cea329dd321a.msix'
$packageHash = '0432BD1247D4EE241432553D581A89931EA77FFB2ABF05165CCE23684B610165'
$testRoot = Join-Path $env:RUNNER_TEMP ('ClaudeRuleEvidence-' + [Guid]::NewGuid().ToString('N'))
[void] [IO.Directory]::CreateDirectory($testRoot)
$packageFile = Join-Path $testRoot 'Claude-x64.msix'

function Find-SignTool {
    $known = Get-Command signtool.exe -ErrorAction SilentlyContinue
    if ($known) { return $known.Source }
    $sdk = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Windows Kits\10\bin'
    foreach ($folder in (Get-ChildItem -LiteralPath $sdk -Directory | Sort-Object Name -Descending)) {
        $candidate = Join-Path $folder.FullName 'x64\signtool.exe'
        if ([IO.File]::Exists($candidate)) { return $candidate }
    }
    throw 'A Windows SDK SignTool executable is required to verify this package.'
}

function Read-PackageIdentity([string] $File) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($File)
    try {
        $entry = $archive.GetEntry('AppxManifest.xml')
        if ($null -eq $entry -or $entry.Length -gt 1048576) { throw 'Unsupported Appx manifest.' }
        $stream = $entry.Open()
        try {
            $settings = New-Object System.Xml.XmlReaderSettings
            $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
            $settings.XmlResolver = $null
            $reader = [System.Xml.XmlReader]::Create($stream, $settings)
            try {
                $doc = New-Object System.Xml.XmlDocument
                $doc.XmlResolver = $null
                $doc.Load($reader)
            }
            finally { $reader.Dispose() }
        }
        finally { $stream.Dispose() }
    }
    finally { $archive.Dispose() }

    $identity = $doc.SelectSingleNode('/*[local-name()="Package"]/*[local-name()="Identity"]')
    $application = $doc.SelectSingleNode('/*[local-name()="Package"]/*[local-name()="Applications"]/*[local-name()="Application"][@Id="Claude"]')
    if ($null -eq $identity -or $null -eq $application -or $identity.GetAttribute('Name') -cne 'Claude' -or
        $identity.GetAttribute('ProcessorArchitecture') -cne 'x64' -or [Version] $identity.GetAttribute('Version') -ne $version -or
        -not $identity.GetAttribute('Publisher').StartsWith('CN="Anthropic, PBC", O="Anthropic, PBC"', [StringComparison]::Ordinal) -or
        ($application.GetAttribute('Executable') -replace '\\+', '\') -ine 'app\Claude.exe') {
        throw 'The package does not match the exact Claude Desktop build.'
    }
    return $identity.GetAttribute('Publisher')
}

function Assert-RealDirectory([string] $Path) {
    $absolute = [IO.Path]::GetFullPath($Path)
    $drive = [IO.Path]::GetPathRoot($absolute)
    if ($drive.Length -ne 3 -or ([IO.DriveInfo]::new($drive)).DriveType -ne [IO.DriveType]::Fixed) {
        throw 'The probe requires a local fixed drive.'
    }
    $current = $drive
    foreach ($part in $absolute.Substring($drive.Length).Split('\')) {
        if (-not $part) { continue }
        $current = Join-Path $current $part
        $attributes = [IO.File]::GetAttributes($current)
        if (($attributes -band [IO.FileAttributes]::Directory) -eq 0 -or
            ($attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline)) -ne 0) {
            throw 'The candidate path contains an unsupported directory.'
        }
    }
}

function Measure-JsEntries([string] $Directory) {
    if (-not [IO.Directory]::Exists($Directory)) { return 0 }
    Assert-RealDirectory $Directory
    $count = 0
    foreach ($entry in (Get-ChildItem -LiteralPath $Directory -File)) {
        if ($entry.Name -cnotmatch '^[0-9a-f]{16}_[01]$') { continue }
        if (($entry.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline)) -ne 0) {
            throw 'An unsupported file was present in the JS cache.'
        }
        $header = New-Object byte[] 8
        $stream = [IO.File]::Open($entry.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            if ($stream.Read($header, 0, $header.Length) -eq $header.Length -and
                [BitConverter]::ToUInt64($header, 0) -eq [UInt64]::Parse('FCFB6D1BA7725C30', [Globalization.NumberStyles]::HexNumber)) {
                $count++
            }
        }
        finally { $stream.Dispose() }
    }
    return $count
}

function Test-ProfilePathPresent([string] $Path) {
    try { [void] [IO.File]::GetAttributes($Path) }
    catch [IO.FileNotFoundException] { return $false }
    catch [IO.DirectoryNotFoundException] { return $false }
    return $true
}

$signatureTool = Find-SignTool
if ($ProbeRuntime) {
    Assert-RealDirectory $env:LOCALAPPDATA
    Assert-RealDirectory $env:APPDATA
    $localClaudeProfile = Join-Path $env:LOCALAPPDATA 'Claude-Data'
    $roamingClaudeProfile = Join-Path $env:APPDATA 'Claude'
    $packagesRoot = Join-Path $env:LOCALAPPDATA 'Packages'
    if (@(Get-AppxPackage -Name Claude).Count -ne 0 -or @(Get-Process -Name Claude -ErrorAction SilentlyContinue).Count -ne 0 -or
        (Test-ProfilePathPresent $localClaudeProfile) -or (Test-ProfilePathPresent $roamingClaudeProfile)) {
        throw 'A pre-existing Claude installation or profile is outside the probe scope.'
    }
    if (Test-ProfilePathPresent $packagesRoot) {
        Assert-RealDirectory $packagesRoot
        $existing = [IO.Directory]::EnumerateFileSystemEntries($packagesRoot, 'Claude_*').GetEnumerator()
        try {
            if ($existing.MoveNext()) { throw 'A pre-existing Claude package profile is outside the probe scope.' }
        }
        finally { $existing.Dispose() }
    }
}

Write-Output 'Downloading the pinned Claude Desktop package.'
Invoke-WebRequest -UseBasicParsing -MaximumRedirection 0 -TimeoutSec 180 -Uri $packageUrl -OutFile $packageFile
if ((Get-FileHash -LiteralPath $packageFile -Algorithm SHA256).Hash -cne $packageHash) {
    throw 'The downloaded Claude package did not match the pinned publisher artifact.'
}
Write-Output 'The download matches the pinned SHA-256. Checking the Windows signature.'
& $signatureTool verify /pa $packageFile
if ($LASTEXITCODE -ne 0) { throw 'Windows signature verification did not succeed.' }
$publisher = Read-PackageIdentity $packageFile
Write-Output "Claude signed package confirmed: x64, $version."

if (-not $ProbeRuntime) { return }

Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Win32.SafeHandles;

namespace StorageMap.RuleEvidence
{
    [ComImport, Guid("2e941141-7f97-4756-ba1d-9decde894a3d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IActivation
    {
        [PreserveSig]
        int ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string id, [MarshalAs(UnmanagedType.LPWStr)] string arguments,
            int options, out uint processId);
    }

    public static class HostedActivation
    {
        public static uint Launch(string id)
        {
            return Launch(id, null);
        }

        public static uint Launch(string id, string arguments)
        {
            Type type = Type.GetTypeFromCLSID(new Guid("45ba127d-10a8-46ea-8ab7-56ea9078943c"), true);
            var activation = (IActivation)Activator.CreateInstance(type);
            try
            {
                uint processId;
                Marshal.ThrowExceptionForHR(activation.ActivateApplication(id, arguments, 0, out processId));
                return processId;
            }
            finally { Marshal.FinalReleaseComObject(activation); }
        }

        public static string CheckProcess(uint processId, string expectedPath, string expectedPackage)
        {
            const uint queryLimitedInformation = 0x1000;
            const int invalidParameter = 87;
            const int noPackage = 15700;
            IntPtr handle = OpenProcess(queryLimitedInformation, false, processId);
            if (handle == IntPtr.Zero)
            {
                int error = Marshal.GetLastWin32Error();
                return error == invalidParameter ? "Exited" : "UnreadableProcess (Win32 " + error + ")";
            }

            try
            {
                var imageName = new StringBuilder(32768);
                uint imageLength = (uint)imageName.Capacity;
                bool hasImage = QueryFullProcessImageNameW(handle, 0, imageName, ref imageLength);
                int imageError = hasImage ? 0 : Marshal.GetLastWin32Error();
                var packageName = new StringBuilder(512);
                uint packageLength = (uint)packageName.Capacity;
                int packageError = GetPackageFullName(handle, ref packageLength, packageName);

                uint exitCode;
                if (!GetExitCodeProcess(handle, out exitCode))
                    return "UnreadableProcessState (Win32 " + Marshal.GetLastWin32Error() + ")";
                if (exitCode != 259) return "Exited"; // STILL_ACTIVE
                if (!hasImage) return "UnreadableImage (Win32 " + imageError + ")";
                if (packageError == noPackage) return "NoPackageIdentity";
                if (packageError != 0) return "UnreadablePackage (Win32 " + packageError + ")";
                if (!String.Equals(packageName.ToString(), expectedPackage, StringComparison.OrdinalIgnoreCase))
                    return "PackageMismatch";

                string imagePath = imageName.ToString();
                if (imagePath.StartsWith(@"\\?\", StringComparison.Ordinal)) imagePath = imagePath.Substring(4);
                return String.Equals(imagePath, expectedPath, StringComparison.OrdinalIgnoreCase) ? "Match" : "ImageMismatch";
            }
            finally { CloseHandle(handle); }
        }

        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        private static extern IntPtr OpenProcess(uint access, [MarshalAs(UnmanagedType.Bool)] bool inherit, uint processId);

        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true, CharSet = CharSet.Unicode)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool QueryFullProcessImageNameW(IntPtr handle, uint flags, StringBuilder name, ref uint size);

        [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode)]
        private static extern int GetPackageFullName(IntPtr handle, ref uint size, StringBuilder name);

        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetExitCodeProcess(IntPtr handle, out uint exitCode);

        [DllImport("kernel32.dll", ExactSpelling = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool CloseHandle(IntPtr handle);
    }

    public sealed class FreshProfileDiscovery
    {
        private const int MaxDepth = 5, MaxEntries = 2048, MaxMilliseconds = 4000;
        private const FileAttributes Unavailable = FileAttributes.ReparsePoint | FileAttributes.Offline |
            (FileAttributes)0x00040000 | (FileAttributes)0x00400000;
        private static readonly Regex CacheEntry = new Regex(@"\A[0-9a-f]{16}_[01]\z", RegexOptions.CultureInvariant);
        private static readonly HashSet<string> SkipDirectories = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "Cache", "Cookies", "Crashpad", "File System", "GPUCache", "IndexedDB", "Local Storage",
            "Service Worker", "Session Storage", "Sessions", "blob_storage", "local-agent-mode-sessions", "logs"
        };

        private readonly Stopwatch timer = Stopwatch.StartNew();
        private bool searchGpu;
        public int RootsPresent { get; private set; }
        public int Markers { get; private set; }
        public int PopulatedMarkers { get; private set; }
        public int CandidateEntries { get; private set; }
        public int AccessSkipped { get; private set; }
        public int LinksOrPlaceholdersSkipped { get; private set; }
        public int DepthBoundaries { get; private set; }
        public int EntriesVisited { get; private set; }
        public bool BudgetReached { get; private set; }
        public string MatchedKind { get; private set; }
        public string MatchedPath { get; private set; }
        public string FirstMarkerPath { get; private set; }

        public string Status
        {
            get
            {
                if ((searchGpu ? Markers : PopulatedMarkers) > 1) return "ambiguous";
                if (AccessSkipped > 0) return "accessSkipped";
                if (BudgetReached) return "limitReached";
                if (Markers == 0) return "noMarker";
                if (searchGpu) return "one";
                return PopulatedMarkers == 0 ? "emptyMarker" : "one";
            }
        }

        public static FreshProfileDiscovery Search(string[] kinds, string[] paths, bool searchGpu)
        {
            var result = new FreshProfileDiscovery { searchGpu = searchGpu };
            for (int i = 0; i < paths.Length && result.WithinBudget(); i++)
            {
                if (!result.CheckDirectoryChain(paths[i])) continue;
                result.RootsPresent++;
                result.Visit(kinds[i], paths[i], 0);
            }
            result.WithinTime();
            return result;
        }

        private bool WithinBudget()
        {
            if (EntriesVisited >= MaxEntries) BudgetReached = true;
            return !BudgetReached && WithinTime();
        }

        private bool WithinTime()
        {
            if (timer.ElapsedMilliseconds >= MaxMilliseconds) BudgetReached = true;
            return !BudgetReached;
        }

        private FileAttributes? ReadAttributes(string path)
        {
            if (!WithinTime()) return null;
            try
            {
                FileAttributes attributes = File.GetAttributes(path);
                if ((attributes & Unavailable) == 0) return attributes;
                LinksOrPlaceholdersSkipped++;
            }
            catch (DirectoryNotFoundException) { }
            catch (FileNotFoundException) { }
            catch (UnauthorizedAccessException) { AccessSkipped++; }
            catch (SecurityException) { AccessSkipped++; }
            catch (IOException) { AccessSkipped++; }
            return null;
        }

        private bool CheckDirectoryChain(string path)
        {
            string current = Path.GetPathRoot(path);
            if (current == null || current.Length != 3 || current[1] != ':' || current[2] != '\\')
            {
                AccessSkipped++;
                return false;
            }
            foreach (string part in path.Substring(current.Length).Split('\\'))
            {
                current = Path.Combine(current, part);
                FileAttributes? attributes = ReadAttributes(current);
                if (!attributes.HasValue || (attributes.Value & FileAttributes.Directory) == 0) return false;
            }
            return true;
        }

        private void Visit(string kind, string directory, int depth)
        {
            string name = Path.GetFileName(directory);
            if (searchGpu && String.Equals(name, "GPUCache", StringComparison.Ordinal))
            {
                Markers++;
                if (Markers == 1)
                {
                    MatchedKind = depth == 1 ? kind : kind + "Nested";
                    MatchedPath = directory;
                }
                return;
            }

            if (String.Equals(name, "Code Cache", StringComparison.OrdinalIgnoreCase))
            {
                if (searchGpu) return;
                string js = Path.Combine(directory, "js");
                FileAttributes? attributes = ReadAttributes(js);
                if (!attributes.HasValue || (attributes.Value & FileAttributes.Directory) == 0) return;
                Markers++;
                if (Markers == 1) FirstMarkerPath = js;
                int initialEntries = CandidateEntries;
                ForEachEntry(js, delegate(string child)
                {
                    if (!CacheEntry.IsMatch(Path.GetFileName(child))) return;
                    FileAttributes? observed = ReadAttributes(child);
                    if (observed.HasValue && (observed.Value & FileAttributes.Directory) == 0) CandidateEntries++;
                });
                if (CandidateEntries == initialEntries) return;

                PopulatedMarkers++;
                if (PopulatedMarkers == 1)
                {
                    MatchedKind = depth == 1 ? kind : kind + "Nested";
                    MatchedPath = js;
                }
                return;
            }

            if (depth == MaxDepth)
            {
                DepthBoundaries++;
                return;
            }
            ForEachEntry(directory, delegate(string child)
            {
                string childName = Path.GetFileName(child);
                if (SkipDirectories.Contains(childName) && !(searchGpu && childName == "GPUCache")) return;
                FileAttributes? attributes = ReadAttributes(child);
                if (attributes.HasValue && (attributes.Value & FileAttributes.Directory) != 0) Visit(kind, child, depth + 1);
            });
        }

        private void ForEachEntry(string directory, Action<string> visit)
        {
            try
            {
                using (var entries = Directory.EnumerateFileSystemEntries(directory).GetEnumerator())
                {
                    while (WithinBudget() && entries.MoveNext())
                    {
                        EntriesVisited++;
                        visit(entries.Current);
                    }
                }
            }
            catch (UnauthorizedAccessException) { AccessSkipped++; }
            catch (SecurityException) { AccessSkipped++; }
            catch (IOException) { AccessSkipped++; }
        }
    }

    public sealed class ShaderCacheEvidence
    {
        private static readonly string[] Names = { "index", "data_0", "data_1", "data_2", "data_3" };
        private const int MinimumFileSize = 8192;
        private const long MaximumTotalSize = 64L * 1024 * 1024;
        private const FileAttributes Disallowed = FileAttributes.Directory | FileAttributes.Device |
            FileAttributes.ReparsePoint | FileAttributes.Offline | (FileAttributes)0x00040000 | (FileAttributes)0x00400000;
        private readonly string[] fileSignatures = new string[Names.Length];

        public string Status { get; private set; }
        public int Files { get; private set; }
        public int IndexEntries { get; private set; }
        public long Bytes { get; private set; }

        public static ShaderCacheEvidence Capture(string directory)
        {
            var result = new ShaderCacheEvidence();
            try { result.Status = result.Read(directory); }
            catch (DirectoryNotFoundException) { result.Status = "noMarker"; }
            catch (FileNotFoundException) { result.Status = "noMarker"; }
            catch (IOException) { result.Status = "accessSkipped"; }
            catch (UnauthorizedAccessException) { result.Status = "accessSkipped"; }
            catch (SecurityException) { result.Status = "accessSkipped"; }
            return result;
        }

        public bool HasSameFiles(ShaderCacheEvidence other)
        {
            if (Status != "verified" || other.Status != "verified") return false;
            for (int i = 0; i < fileSignatures.Length; i++)
                if (fileSignatures[i] != other.fileSignatures[i]) return false;
            return true;
        }

        public sealed class JavaScriptLeaf
        {
            private readonly string digest;
            private readonly uint volume, idHigh, idLow;
            public long Length { get; private set; }

            internal JavaScriptLeaf(string digest, uint volume, uint idHigh, uint idLow, long length)
            {
                this.digest = digest;
                this.volume = volume;
                this.idHigh = idHigh;
                this.idLow = idLow;
                Length = length;
            }

            public bool SameIdentity(JavaScriptLeaf other)
            {
                return volume == other.volume && idHigh == other.idHigh && idLow == other.idLow;
            }

            public bool SameFile(JavaScriptLeaf other)
            {
                return SameIdentity(other) && Length == other.Length && digest == other.digest;
            }
        }

        public static JavaScriptLeaf CaptureJavaScriptLeaf(string path)
        {
            using (SafeFileHandle handle = OpenBlock(path))
            {
                NativeFileInfo info;
                if (handle.IsInvalid || !GetFileInformationByHandle(handle, out info) || info.Links != 1 ||
                    (info.Attributes & Disallowed) != 0 || (info.IdHigh == 0 && info.IdLow == 0))
                    throw new IOException("The generated cache file was unavailable or unsupported.");
                using (var stream = new FileStream(handle, FileAccess.Read))
                {
                    long length = stream.Length;
                    if (length < 4096 || length > 16 * 1024 * 1024)
                        throw new IOException("The generated cache file was outside test size limits.");
                    using (var reader = new BinaryReader(stream, Encoding.UTF8, true))
                    {
                        // The individual Simple Cache entry format is version 5 for Chromium 152.
                        if (reader.ReadUInt64() != 0xFCFB6D1BA7725C30UL || reader.ReadUInt32() != 5)
                            throw new IOException("The primary cache file did not have the pinned Chromium header.");
                    }
                    stream.Position = 0;
                    using (SHA256 sha = SHA256.Create())
                    {
                        string digest = Convert.ToBase64String(sha.ComputeHash(stream));
                        return new JavaScriptLeaf(digest, info.Volume, info.IdHigh, info.IdLow, length);
                    }
                }
            }
        }

        private string Read(string directory)
        {
            FileAttributes directoryAttributes = File.GetAttributes(directory);
            if ((directoryAttributes & FileAttributes.Directory) == 0 ||
                (directoryAttributes & (Disallowed & ~FileAttributes.Directory)) != 0)
                return "linkedOrUnsupported";

            var observedNames = new HashSet<string>(StringComparer.Ordinal);
            bool emptyFile = false, shortFile = false;
            foreach (string path in Directory.EnumerateFileSystemEntries(directory))
            {
                Files++;
                string name = Path.GetFileName(path);
                if (Array.IndexOf(Names, name) < 0 || !observedNames.Add(name)) return "unexpectedLayout";
                if ((File.GetAttributes(path) & Disallowed) != 0) return "linkedOrUnsupported";
                long size = new FileInfo(path).Length;
                if (size > MaximumTotalSize - Bytes) return "limitReached";
                Bytes += size;
                emptyFile |= size == 0;
                shortFile |= size < MinimumFileSize;
            }
            if (Files == 0) return "emptyDirectory";
            if (Files == 1 && observedNames.Contains("index")) return "indexOnly";
            if (Files != Names.Length) return "incompleteSet";
            if (emptyFile) return "emptyFile";
            if (shortFile) return "shortFile";

            long verifiedBytes = 0;
            for (int i = 0; i < Names.Length; i++)
            {
                using (SafeFileHandle handle = OpenBlock(Path.Combine(directory, Names[i])))
                {
                    if (handle.IsInvalid) return "unreadableHandle";
                    NativeFileInfo info;
                    if (!GetFileInformationByHandle(handle, out info)) return "unreadableHandle";
                    if (info.Links != 1 || (info.Attributes & Disallowed) != 0 || (info.IdHigh == 0 && info.IdLow == 0))
                        return "linkedOrUnsupported";
                    using (var stream = new FileStream(handle, FileAccess.Read))
                    {
                        long length = stream.Length;
                        if (length < MinimumFileSize || length > MaximumTotalSize - verifiedBytes) return "sizeChanged";
                        verifiedBytes += length;
                        int entries;
                        if (!ReadHeader(stream, i - 1, out entries)) return "invalidHeaders";
                        if (i == 0)
                        {
                            IndexEntries = entries;
                            if (entries == 0) return "emptyIndex";
                        }
                        stream.Position = 0;
                        using (SHA256 sha = SHA256.Create())
                        {
                            fileSignatures[i] = info.Volume + ":" + info.IdHigh + ":" + info.IdLow + ":" +
                                length + ":" + Convert.ToBase64String(sha.ComputeHash(stream));
                        }
                    }
                }
            }
            return verifiedBytes == Bytes ? "verified" : "sizeChanged";
        }

        private static bool ReadHeader(Stream stream, int blockNumber, out int entries)
        {
            entries = 0;
            var header = new byte[12];
            int length = 0;
            while (length < header.Length)
            {
                int read = stream.Read(header, length, header.Length - length);
                if (read == 0) return false;
                length += read;
            }
            uint magic = BitConverter.ToUInt32(header, 0);
            uint version = BitConverter.ToUInt32(header, 4);
            if (blockNumber < 0)
            {
                entries = BitConverter.ToInt32(header, 8);
                return magic == 0xC103CAC3 && version == 0x00030000 && entries >= 0;
            }
            return magic == 0xC104CAC3 && version == 0x00020000 && BitConverter.ToInt32(header, 8) == blockNumber;
        }

        private static SafeFileHandle OpenBlock(string path)
        {
            const uint genericRead = 0x80000000, shareRead = 1, openExisting = 3;
            const uint openNoRecall = 0x00100000, openReparsePoint = 0x00200000;
            return CreateFileW(path, genericRead, shareRead, IntPtr.Zero, openExisting, openNoRecall | openReparsePoint, IntPtr.Zero);
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct NativeFileInfo
        {
            internal FileAttributes Attributes;
            internal uint CreatedLow, CreatedHigh, AccessedLow, AccessedHigh, WrittenLow, WrittenHigh;
            internal uint Volume, SizeHigh, SizeLow, Links, IdHigh, IdLow;
        }

        [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern SafeFileHandle CreateFileW(string path, uint access, uint share, IntPtr security,
            uint disposition, uint flags, IntPtr template);

        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out NativeFileInfo info);
    }
}
'@

Write-Output 'Registering the exact signed package in the disposable account.'
Add-AppxPackage -Path $packageFile
$packages = @(Get-AppxPackage -Name Claude)
if ($packages.Count -ne 1 -or $packages[0].Version -ne $version -or $packages[0].Publisher -cne $publisher -or
    $packages[0].Architecture -ne 'X64' -or $packages[0].SignatureKind -ne 'Developer') {
    throw 'The registered package does not match the verified download.'
}
$package = $packages[0]
$appExecutable = Join-Path $package.InstallLocation 'app\Claude.exe'
$virtualRoot = Join-Path $packagesRoot ($package.PackageFamilyName + '\LocalCache\Roaming\Claude')
$roots = [ordered] @{
    LocalClaudeData = $localClaudeProfile
    VirtualizedRoaming = $virtualRoot
    Roaming = $roamingClaudeProfile
}

function Get-ExactFixtureProcesses {
    foreach ($process in @(Get-Process -Name Claude -ErrorAction SilentlyContinue)) {
        $check = [StorageMap.RuleEvidence.HostedActivation]::CheckProcess($process.Id, $appExecutable, $package.PackageFullName)
        if ($check -eq 'Exited') { continue }
        if ($check -ne 'Match') {
            throw "The disposable Claude process did not match the isolated package and firewall path ($check)."
        }
        $process
    }
}

function Stop-ExactFixtureProcesses {
    foreach ($process in @(Get-ExactFixtureProcesses)) {
        if ($process.HasExited) { continue }
        if ($process.CloseMainWindow()) { [void] $process.WaitForExit(3500) }
        $process.Refresh()
        if (-not $process.HasExited) {
            Stop-Process -InputObject $process -Force
            [void] $process.WaitForExit(8000)
        }
    }
    if (@(Get-ExactFixtureProcesses).Count -ne 0) { throw 'The test app is still using its profile.' }
}

function Invoke-CacheGeneration {
    $processId = [StorageMap.RuleEvidence.HostedActivation]::Launch($package.PackageFamilyName + '!Claude')
    if ($processId -eq 0) { throw 'The packaged app did not activate.' }
    try {
        $deadline = [DateTime]::UtcNow.AddSeconds(50)
        do {
            Start-Sleep -Milliseconds 1200
            if (@(Get-ExactFixtureProcesses).Count -eq 0) { throw 'The signed test process did not stay open.' }
        } while ([DateTime]::UtcNow -lt $deadline)
        # Give startup resources a bounded interval to write bytecode. No account is used.
        Start-Sleep -Seconds 12
    }
    finally { Stop-ExactFixtureProcesses }
}

function Assert-ActiveFirewallProfiles {
    $networkProfiles = @(Get-NetConnectionProfile)
    if ($networkProfiles.Count -eq 0) { throw 'Windows firewall enforcement could not be confirmed.' }
    foreach ($network in $networkProfiles) {
        $category = [String] $network.NetworkCategory
        if ($category -eq 'DomainAuthenticated') { $category = 'Domain' }
        $active = Get-NetFirewallProfile -PolicyStore ActiveStore -Name $category
        if ([String] $active.Enabled -ne 'True') { throw 'An active network profile has its firewall disabled.' }
    }
}

function Assert-FixtureFirewallRule([string] $Name, [string] $Executable) {
    Assert-ActiveFirewallProfiles
    $rules = @(Get-NetFirewallRule -Name $Name -PolicyStore ActiveStore)
    $filters = @($rules | Get-NetFirewallApplicationFilter)
    if ($rules.Count -ne 1 -or $rules[0].Action -ne 'Block' -or $rules[0].Direction -ne 'Outbound' -or
        [String] $rules[0].Enabled -ne 'True' -or $filters.Count -ne 1 -or
        [Environment]::ExpandEnvironmentVariables($filters[0].Program) -ine $Executable) {
        throw 'The exact application is not protected by its outbound firewall rule.'
    }
}

function Write-ShaderEvidence([string] $Stage, [StorageMap.RuleEvidence.ShaderCacheEvidence] $Snapshot) {
    $summary = [ordered] @{
        stage = $Stage
        status = $Snapshot.Status
        files = $Snapshot.Files
        indexEntries = $Snapshot.IndexEntries
        logicalBytes = $Snapshot.Bytes
    } | ConvertTo-Json -Compress
    Write-Output "Claude GPU shader cache $summary"
}

# Block the exact packaged renderer and browser executable (they use the same program),
# without changing the runner firewall profile or its connection to GitHub.
Assert-ActiveFirewallProfiles
if (@(Get-ExactFixtureProcesses).Count -ne 0) { throw 'The test executable started before its isolated activation.' }
if ($ExerciseShippedRenderer -or $TraceShippedStartup) {
    . (Join-Path $PSScriptRoot 'ClaudeShippedRendererFixture.ps1')
    if ($TraceShippedStartup) { Invoke-ClaudeFixtureStartupTrace }
    else { Invoke-ClaudeShippedRendererProbe }
    return
}
$ruleName = 'AIStorageMap-ClaudeRuleEvidence-' + [Guid]::NewGuid().ToString('N')
try {
    New-NetFirewallRule -Name $ruleName -DisplayName $ruleName -Program $appExecutable -Direction Outbound -Action Block -Profile Any -Enabled True | Out-Null
    Assert-FixtureFirewallRule $ruleName $appExecutable

    Write-Output 'Starting the signed app with the outbound rule active.'
    Invoke-CacheGeneration
    $searchGpu = $CacheTarget -eq 'GpuShader'
    $discovery = [StorageMap.RuleEvidence.FreshProfileDiscovery]::Search([string[]] $roots.Keys, [string[]] $roots.Values, $searchGpu)
    $summary = [ordered] @{
        target = $CacheTarget
        status = $discovery.Status
        rootsPresent = $discovery.RootsPresent
        markers = $discovery.Markers
        populatedMarkers = $discovery.PopulatedMarkers
        candidateEntries = $discovery.CandidateEntries
        accessSkipped = $discovery.AccessSkipped
        linksOrPlaceholdersSkipped = $discovery.LinksOrPlaceholdersSkipped
        depthBoundaries = $discovery.DepthBoundaries
        entriesVisited = $discovery.EntriesVisited
        budgetReached = $discovery.BudgetReached
        kind = $discovery.MatchedKind
    } | ConvertTo-Json -Compress
    Write-Output "Fresh Claude profile discovery $summary"
    if ($discovery.Status -ne 'one') { throw 'No unique, accessible cache candidate was established in the bounded search.' }
    $profileKind = $discovery.MatchedKind
    $cache = $discovery.MatchedPath
    Assert-RealDirectory $cache
    if ($searchGpu) {
        $originalShaders = [StorageMap.RuleEvidence.ShaderCacheEvidence]::Capture($cache)
        Write-ShaderEvidence 'original' $originalShaders
        if ($originalShaders.Status -ne 'verified') { throw 'The fresh GPU cache did not contain a complete, populated shader block set.' }
    }
    else {
        $original = Measure-JsEntries $cache
        if ($original -eq 0) { throw 'The uniquely discovered directory did not contain a supported JavaScript cache header.' }
    }
    if (@(Get-ExactFixtureProcesses).Count -ne 0) { throw 'The test app is using its cache again.' }

    # The CI download drive can be different from the app-profile drive.
    Assert-RealDirectory $env:LOCALAPPDATA
    $heldRoot = Join-Path $env:LOCALAPPDATA ('StorageMapClaudeFixture-' + [Guid]::NewGuid().ToString('N'))
    if ([IO.Path]::GetPathRoot($cache) -ine [IO.Path]::GetPathRoot($heldRoot)) {
        throw 'Cross-volume cache movement is outside this test.'
    }
    [void] [IO.Directory]::CreateDirectory($heldRoot)
    Assert-RealDirectory $heldRoot
    $held = Join-Path $heldRoot 'original-cache'
    Assert-RealDirectory $cache
    if ($searchGpu -and -not $originalShaders.HasSameFiles([StorageMap.RuleEvidence.ShaderCacheEvidence]::Capture($cache))) {
        throw 'The shader cache changed after validation.'
    }
    if (@(Get-ExactFixtureProcesses).Count -ne 0) { throw 'The test app is using its cache again.' }
    [IO.Directory]::Move($cache, $held)
    if (Test-ProfilePathPresent $cache) { throw 'The isolated cache did not move.' }
    Write-Output 'Starting the signed app again to test cache reconstruction.'
    Assert-FixtureFirewallRule $ruleName $appExecutable
    Invoke-CacheGeneration
    if ($searchGpu) {
        $after = [StorageMap.RuleEvidence.FreshProfileDiscovery]::Search([string[]] $roots.Keys, [string[]] $roots.Values, $true)
        if ($after.Status -ne 'one' -or $after.MatchedPath -cne $cache) {
            throw ('The signed offline app did not recreate a unique GPU cache at the original location. Discovery status ' + $after.Status + '.')
        }
        Assert-RealDirectory $cache
        Assert-RealDirectory $held
        $rebuiltShaders = [StorageMap.RuleEvidence.ShaderCacheEvidence]::Capture($cache)
        $retainedShaders = [StorageMap.RuleEvidence.ShaderCacheEvidence]::Capture($held)
        Write-ShaderEvidence 'rebuilt' $rebuiltShaders
        Write-ShaderEvidence 'retained' $retainedShaders
        if ($rebuiltShaders.Status -ne 'verified' -or -not $originalShaders.HasSameFiles($retainedShaders)) {
            throw 'The signed offline app did not rebuild a populated shader cache, or the retained sample changed.'
        }
        $original = $originalShaders.IndexEntries
        $rebuilt = $rebuiltShaders.IndexEntries
    }
    else {
        $rebuilt = Measure-JsEntries $cache
        if ($rebuilt -le 0 -or (Measure-JsEntries $held) -ne $original) {
            throw 'The signed offline app did not rebuild its JavaScript cache, or the held cache changed.'
        }
    }

    [ordered] @{
        package = [String] $version
        architecture = 'x64'
        target = $CacheTarget
        profile = $profileKind
        originalEntries = $original
        regeneratedEntries = $rebuilt
    } | ConvertTo-Json -Compress
}
finally {
    Stop-ExactFixtureProcesses
    Remove-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue
}
