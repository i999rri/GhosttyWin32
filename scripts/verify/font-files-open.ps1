# Which font files does the running GhosttyWin32 have open?
#
# The log names the family a style resolved to, not the file, so it cannot
# say whether bold text is drawn from the Bold file or from the Regular one
# made heavier. FreeType keeps every face it uses open, so the files the
# process holds are the answer. Restart Manager reports which processes
# hold a file; it ships with Windows, so nothing has to be installed.
#
#   pwsh scripts/verify/font-files-open.ps1                      # the families in the config
#   pwsh scripts/verify/font-files-open.ps1 -Pattern 'Iosevka'   # files whose name matches
#
# Expect one file per style the config resolves: -Regular, -Bold, -Italic
# and -BoldItalic for a family that has them. Only -Bold files means every
# style resolved to the first file of the family in name order.

param(
    # A regex over file names. Without it, the families named in the config
    # are matched with their spaces removed, which is how font files are
    # usually named.
    [string]$Pattern
)

$ErrorActionPreference = 'Stop'

$process = Get-Process GhosttyWin32 -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $process) {
    Write-Error 'GhosttyWin32 is not running.'
}

if (-not $Pattern) {
    $config = Join-Path $env:LOCALAPPDATA 'ghostty\config'
    $families = Select-String -Path $config -Pattern '^\s*font-family\s*=\s*"?([^"]+?)"?\s*$' |
        ForEach-Object { [regex]::Escape(($_.Matches[0].Groups[1].Value -replace '\s', '')) }
    if (-not $families) {
        Write-Error "No font-family in $config; pass -Pattern."
    }
    $Pattern = '^(' + ($families -join '|') + ')'
}

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class RestartManager {
    [StructLayout(LayoutKind.Sequential)]
    struct UniqueProcess { public int Pid; public System.Runtime.InteropServices.ComTypes.FILETIME Start; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct ProcessInfo {
        public UniqueProcess Process;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string AppName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string ServiceName;
        public int AppType; public int AppStatus; public int SessionId;
        [MarshalAs(UnmanagedType.Bool)] public bool Restartable;
    }
    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)] static extern int RmStartSession(out uint session, int flags, string key);
    [DllImport("rstrtmgr.dll")] static extern int RmEndSession(uint session);
    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    static extern int RmRegisterResources(uint session, uint nFiles, string[] files, uint nApps, IntPtr apps, uint nServices, string[] services);
    [DllImport("rstrtmgr.dll")]
    static extern int RmGetList(uint session, out uint needed, ref uint count, [In, Out] ProcessInfo[] info, ref uint reasons);

    public static int[] ProcessesHolding(string path) {
        uint session;
        if (RmStartSession(out session, 0, Guid.NewGuid().ToString()) != 0) return new int[0];
        try {
            if (RmRegisterResources(session, 1, new[] { path }, 0, IntPtr.Zero, 0, null) != 0) return new int[0];
            uint needed = 0, count = 0, reasons = 0;
            RmGetList(session, out needed, ref count, null, ref reasons);
            if (needed == 0) return new int[0];
            var info = new ProcessInfo[needed];
            count = needed;
            if (RmGetList(session, out needed, ref count, info, ref reasons) != 0) return new int[0];
            var pids = new List<int>();
            for (int i = 0; i < count; i++) pids.Add(info[i].Process.Pid);
            return pids.ToArray();
        } finally {
            RmEndSession(session);
        }
    }
}
'@

$dirs = (Join-Path $env:SystemRoot 'Fonts'), (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts')
$candidates = Get-ChildItem $dirs -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $Pattern }

"GhosttyWin32 (pid $($process.Id)) holds, of the files matching '$Pattern':"
$held = $candidates | Where-Object { [RestartManager]::ProcessesHolding($_.FullName) -contains $process.Id }
if ($held) { $held | ForEach-Object { "  $($_.Name)" } } else { '  (none)' }
