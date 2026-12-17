using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

namespace StorageMap.Windows
{
    // Test-only: inspect the launcher's zero-capability AppContainer token before its first instruction.
    public sealed class AntigravityFixtureContainer : IDisposable
    {
        private const int TokenCapabilities = 30, TokenAppContainerSid = 31;
        private const uint QueryLimited = 0x1000, TokenQuery = 8, Suspended = 4;
        private const uint ExtendedStartupInfo = 0x00080000, UnicodeEnvironment = 0x00000400;
        private static readonly IntPtr SecurityCapabilitiesAttribute = new IntPtr(0x00020009);
        private readonly string name;
        private IntPtr sid;

        public AntigravityFixtureContainer(string name)
        {
            this.name = name;
            Marshal.ThrowExceptionForHR(CreateAppContainerProfile(name, name, "Disposable cache evidence", IntPtr.Zero, 0, out sid));
            if (sid == IntPtr.Zero) throw new InvalidOperationException("The fixture AppContainer has no SID.");
        }

        public string Sid { get { return new SecurityIdentifier(sid).Value; } }

        public static bool IsSingleLink(SafeFileHandle file)
        {
            FileInformation info;
            if (!GetFileInformationByHandle(file, out info)) throw Error("verify the generated cache file");
            return info.Links == 1 && (info.Attributes & (0x10 | 0x40 | 0x400 | 0x1000 | 0x40000 | 0x400000)) == 0;
        }

        public Running Launch(string executable, string arguments, string workDirectory, string environmentBlock, string[] permitted)
        {
            var security = new Capabilities { Sid = sid };
            IntPtr attributeSize = IntPtr.Zero;
            InitializeProcThreadAttributeList(IntPtr.Zero, 1, 0, ref attributeSize);
            if (attributeSize == IntPtr.Zero) throw Error("allocate launch attributes");
            IntPtr attributes = Marshal.AllocHGlobal(attributeSize);
            IntPtr data = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(Capabilities)));
            IntPtr environment = Marshal.StringToHGlobalUni(environmentBlock);
            var child = new ProcessInformation();
            IntPtr job = IntPtr.Zero;
            bool initialized = false;
            try
            {
                initialized = InitializeProcThreadAttributeList(attributes, 1, 0, ref attributeSize);
                if (!initialized) throw Error("initialize launch attributes");
                Marshal.StructureToPtr(security, data, false);
                if (!UpdateProcThreadAttribute(attributes, 0, SecurityCapabilitiesAttribute, data,
                    new IntPtr(Marshal.SizeOf(typeof(Capabilities))), IntPtr.Zero, IntPtr.Zero)) throw Error("set zero capabilities");

                job = CreateJobObjectW(IntPtr.Zero, null);
                if (job == IntPtr.Zero) throw Error("create fixture job");
                var limits = new ExtendedJobLimits();
                limits.Basic.Flags = 0x00002000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
                if (!SetInformationJobObject(job, 9, ref limits, (uint)Marshal.SizeOf(typeof(ExtendedJobLimits))))
                    throw Error("set fixture job limits");

                var info = new StartupInfoEx();
                info.Info.Size = (uint)Marshal.SizeOf(typeof(StartupInfoEx));
                info.Attributes = attributes;
                var command = new StringBuilder("\"" + executable + "\" " + arguments);
                if (!CreateProcessW(executable, command, IntPtr.Zero, IntPtr.Zero, false,
                    Suspended | ExtendedStartupInfo | UnicodeEnvironment, environment, workDirectory, ref info, out child))
                    throw Error("create suspended AppContainer launcher");
                if (!AssignProcessToJobObject(job, child.Process)) throw Error("assign launcher to fixture job");
                if (!String.Equals(Image(child.Process), executable, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidOperationException("The suspended image did not match the pinned launcher path.");
                CheckToken(child.Process, sid, true);
                if (ResumeThread(child.Thread) == UInt32.MaxValue) throw Error("resume verified launcher");

                var running = new Running(job, child.Process, child.Id, sid, permitted);
                job = IntPtr.Zero;
                child.Process = IntPtr.Zero;
                return running;
            }
            finally
            {
                if (child.Process != IntPtr.Zero)
                {
                    TerminateProcess(child.Process, 1);
                    CloseHandle(child.Process);
                }
                if (child.Thread != IntPtr.Zero) CloseHandle(child.Thread);
                if (job != IntPtr.Zero) CloseHandle(job);
                if (initialized) DeleteProcThreadAttributeList(attributes);
                Marshal.FreeHGlobal(environment);
                Marshal.FreeHGlobal(data);
                Marshal.FreeHGlobal(attributes);
            }
        }

        public void Dispose()
        {
            if (sid == IntPtr.Zero) return;
            FreeSid(sid);
            sid = IntPtr.Zero;
            Marshal.ThrowExceptionForHR(DeleteAppContainerProfile(name));
        }

        public sealed class Running : IDisposable
        {
            private IntPtr job, process;
            private readonly IntPtr expectedSid;
            private readonly HashSet<string> executables;
            public int Id { get; private set; }

            internal Running(IntPtr job, IntPtr process, int id, IntPtr sid, string[] permitted)
            {
                this.job = job;
                this.process = process;
                Id = id;
                expectedSid = sid;
                executables = new HashSet<string>(permitted, StringComparer.OrdinalIgnoreCase);
            }

            public bool LauncherExited { get { return WaitForSingleObject(process, 0) == 0; } }

            public uint ExitCode
            {
                get
                {
                    if (!LauncherExited) throw new InvalidOperationException("The fixture launcher is still running.");
                    uint code;
                    if (!GetExitCodeProcess(process, out code)) throw Error("read the workbench launcher exit code");
                    return code;
                }
            }

            public void VerifyProcesses()
            {
                const int maximum = 128;
                int bytes = 8 + maximum * IntPtr.Size;
                IntPtr list = Marshal.AllocHGlobal(bytes);
                try
                {
                    uint ignored;
                    if (!QueryInformationJobObject(job, 3, list, (uint)bytes, out ignored)) throw Error("enumerate fixture processes");
                    int count = Marshal.ReadInt32(list, 4);
                    if (count < 0 || count > maximum || Marshal.ReadInt32(list) != count)
                        throw new InvalidOperationException("The fixture process list exceeded its verified scope.");
                    for (int i = 0; i < count; i++)
                    {
                        uint id = checked((uint)Marshal.ReadIntPtr(list, 8 + i * IntPtr.Size).ToInt64());
                        IntPtr handle = OpenProcess(QueryLimited | 0x00100000, false, id);
                        if (handle == IntPtr.Zero)
                        {
                            if (Marshal.GetLastWin32Error() == 87) continue; // Process exited during the snapshot.
                            throw Error("inspect a fixture process");
                        }
                        try
                        {
                            bool member;
                            if (!IsProcessInJob(handle, job, out member)) throw Error("confirm fixture job membership");
                            if (!member || WaitForSingleObject(handle, 0) == 0) continue;
                            if (!executables.Contains(Image(handle)))
                                throw new InvalidOperationException("A fixture job process ran outside the firewall-covered payload.");
                            CheckToken(handle, expectedSid, false);
                        }
                        finally { CloseHandle(handle); }
                    }
                }
                finally { Marshal.FreeHGlobal(list); }
            }

            public void Dispose()
            {
                try
                {
                    if (job == IntPtr.Zero) return;
                    if (!TerminateJobObject(job, 1)) throw Error("stop all fixture job processes");
                    IntPtr accounting = Marshal.AllocHGlobal(48);
                    try
                    {
                        DateTime deadline = DateTime.UtcNow.AddSeconds(5);
                        do
                        {
                            uint ignored;
                            if (!QueryInformationJobObject(job, 1, accounting, 48, out ignored)) throw Error("check for remaining fixture processes");
                            if (Marshal.ReadInt32(accounting, 40) == 0) return;
                            Thread.Sleep(75);
                        } while (DateTime.UtcNow < deadline);
                        throw new InvalidOperationException("Fixture job processes did not exit before cache review.");
                    }
                    finally { Marshal.FreeHGlobal(accounting); }
                }
                finally
                {
                    if (job != IntPtr.Zero) CloseHandle(job);
                    if (process != IntPtr.Zero) CloseHandle(process);
                    job = process = IntPtr.Zero;
                }
            }
        }

        private static string Image(IntPtr handle)
        {
            var name = new StringBuilder(32768);
            uint length = (uint)name.Capacity;
            if (!QueryFullProcessImageNameW(handle, 0, name, ref length)) throw Error("read fixture image path");
            string path = name.ToString();
            return path.StartsWith(@"\\?\", StringComparison.Ordinal) ? path.Substring(4) : path;
        }

        private static void CheckToken(IntPtr process, IntPtr expectedSid, bool exact)
        {
            IntPtr token;
            if (!OpenProcessToken(process, TokenQuery, out token)) throw Error("open AppContainer token");
            IntPtr buffer = Marshal.AllocHGlobal(8192);
            try
            {
                uint ignored;
                if (!GetTokenInformation(token, TokenAppContainerSid, buffer, 8192, out ignored)) throw Error("read AppContainer SID");
                IntPtr observed = Marshal.ReadIntPtr(buffer);
                if (observed == IntPtr.Zero || (exact && !EqualSid(observed, expectedSid)))
                    throw new InvalidOperationException("The process lacks the required AppContainer identity.");
                if (!GetTokenInformation(token, TokenCapabilities, buffer, 8192, out ignored)) throw Error("read AppContainer capabilities");
                if (Marshal.ReadInt32(buffer) != 0)
                    throw new InvalidOperationException("The fixture process had capabilities that were not granted.");
            }
            finally
            {
                Marshal.FreeHGlobal(buffer);
                CloseHandle(token);
            }
        }

        private static Win32Exception Error(string operation)
        {
            int code = Marshal.GetLastWin32Error();
            return new Win32Exception(code, "Fixture Windows operation failed: " + operation + " (" + code + ").");
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct Capabilities { internal IntPtr Sid, Items; internal uint Count, Reserved; }
        [StructLayout(LayoutKind.Sequential)]
        private struct StartupInfo
        {
            internal uint Size;
            internal IntPtr Reserved, Desktop, Title;
            internal uint X, Y, Width, Height, CharsX, CharsY, Fill, Flags;
            internal ushort Show, ExtraSize;
            internal IntPtr Extra, Input, Output, Error;
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct StartupInfoEx { internal StartupInfo Info; internal IntPtr Attributes; }
        [StructLayout(LayoutKind.Sequential)]
        private struct ProcessInformation { internal IntPtr Process, Thread; internal int Id, ThreadId; }
        [StructLayout(LayoutKind.Sequential)]
        private struct FileInformation
        {
            internal uint Attributes, CreatedLow, CreatedHigh, AccessedLow, AccessedHigh, WrittenLow, WrittenHigh;
            internal uint Volume, SizeHigh, SizeLow, Links, IdHigh, IdLow;
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct BasicJobLimits
        {
            internal long ProcessTime, JobTime;
            internal uint Flags;
            internal UIntPtr MinWorkingSet, MaxWorkingSet;
            internal uint ActiveProcessLimit;
            internal UIntPtr Affinity;
            internal uint Priority, Scheduling;
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct ExtendedJobLimits
        {
            internal BasicJobLimits Basic;
            internal ulong ReadCount, WriteCount, OtherCount, ReadBytes, WriteBytes, OtherBytes;
            internal UIntPtr ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
        }

        [DllImport("userenv.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern int CreateAppContainerProfile(string name, string display, string description, IntPtr capabilities, uint count, out IntPtr sid);
        [DllImport("userenv.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern int DeleteAppContainerProfile(string name);
        [DllImport("advapi32.dll", ExactSpelling = true)]
        private static extern IntPtr FreeSid(IntPtr sid);
        [DllImport("advapi32.dll", ExactSpelling = true)]
        private static extern bool EqualSid(IntPtr first, IntPtr second);
        [DllImport("advapi32.dll", ExactSpelling = true, SetLastError = true)]
        private static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
        [DllImport("advapi32.dll", ExactSpelling = true, SetLastError = true)]
        private static extern bool GetTokenInformation(IntPtr token, int kind, IntPtr info, uint length, out uint returned);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        private static extern bool InitializeProcThreadAttributeList(IntPtr attributes, int count, int flags, ref IntPtr size);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        private static extern bool UpdateProcThreadAttribute(IntPtr attributes, uint flags, IntPtr attribute, IntPtr value, IntPtr length, IntPtr previous, IntPtr returned);
        [DllImport("kernel32.dll", ExactSpelling = true)]
        private static extern void DeleteProcThreadAttributeList(IntPtr attributes);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
        private static extern bool CreateProcessW(string app, StringBuilder command, IntPtr processSecurity, IntPtr threadSecurity,
            bool handles, uint flags, IntPtr environment, string directory, ref StartupInfoEx info, out ProcessInformation child);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
        private static extern IntPtr CreateJobObjectW(IntPtr attributes, string name);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        private static extern bool SetInformationJobObject(IntPtr job, int kind, ref ExtendedJobLimits info, uint length);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        private static extern bool QueryInformationJobObject(IntPtr job, int kind, IntPtr info, uint length, out uint returned);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        private static extern bool GetFileInformationByHandle(SafeFileHandle file, out FileInformation info);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        private static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        private static extern bool IsProcessInJob(IntPtr process, IntPtr job, out bool member);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        private static extern bool TerminateJobObject(IntPtr job, uint code);
        [DllImport("kernel32.dll", ExactSpelling = true)]
        private static extern bool TerminateProcess(IntPtr process, uint code);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        private static extern bool GetExitCodeProcess(IntPtr process, out uint code);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        private static extern uint ResumeThread(IntPtr thread);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        private static extern IntPtr OpenProcess(uint access, bool inherit, uint id);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool QueryFullProcessImageNameW(IntPtr process, uint flags, StringBuilder path, ref uint length);
        [DllImport("kernel32.dll", ExactSpelling = true)]
        private static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);
        [DllImport("kernel32.dll", ExactSpelling = true)]
        private static extern bool CloseHandle(IntPtr handle);
    }
}
