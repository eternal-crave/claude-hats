using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

// Tags another process's top-level windows with an AppUserModelID (so the taskbar groups them
// under a matching pinned shortcut) and swaps their title-bar/Alt-Tab icon.
public static class WindowTagger
{
    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct PROPERTYKEY { public Guid fmtid; public uint pid; }

    [StructLayout(LayoutKind.Explicit, Size = 24)]
    struct PROPVARIANT { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore
    {
        void GetCount(out uint c);
        void GetAt(uint i, out PROPERTYKEY k);
        void GetValue(ref PROPERTYKEY k, out PROPVARIANT v);
        void SetValue(ref PROPERTYKEY k, ref PROPVARIANT v);
        void Commit();
    }

    [DllImport("shell32.dll")]
    static extern int SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out IPropertyStore ps);

    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr LoadImage(IntPtr hinst, string name, uint type, int cx, int cy, uint load);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr result);

    static readonly Guid FMTID_AppUserModel = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
    const uint PID_RelaunchCommand = 2, PID_RelaunchIcon = 3, PID_RelaunchName = 4, PID_ID = 5;

    static IntPtr bigIcon = IntPtr.Zero, smallIcon = IntPtr.Zero;

    public static void LoadIcons(string icoPath)
    {
        bigIcon = LoadImage(IntPtr.Zero, icoPath, 1 /*IMAGE_ICON*/, 32, 32, 0x10 /*LR_LOADFROMFILE*/);
        smallIcon = LoadImage(IntPtr.Zero, icoPath, 1, 16, 16, 0x10);
    }

    // Visible, unowned top-level windows of the given process: the ones the taskbar shows.
    public static List<IntPtr> TaskbarWindows(uint pid)
    {
        var list = new List<IntPtr>();
        EnumWindows((h, l) =>
        {
            uint p; GetWindowThreadProcessId(h, out p);
            if (p == pid && IsWindowVisible(h) && GetWindow(h, 4 /*GW_OWNER*/) == IntPtr.Zero) list.Add(h);
            return true;
        }, IntPtr.Zero);
        return list;
    }

    public static string Title(IntPtr h)
    {
        var sb = new StringBuilder(256); GetWindowText(h, sb, 256); return sb.ToString();
    }

    static void SetString(IPropertyStore ps, uint pid, string value)
    {
        var key = new PROPERTYKEY { fmtid = FMTID_AppUserModel, pid = pid };
        var pv = new PROPVARIANT { vt = 31 /*VT_LPWSTR*/, p = Marshal.StringToCoTaskMemUni(value) };
        try { ps.SetValue(ref key, ref pv); } finally { Marshal.FreeCoTaskMem(pv.p); }
    }

    public static string ReadId(IntPtr hwnd)
    {
        var iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
        IPropertyStore ps;
        if (SHGetPropertyStoreForWindow(hwnd, ref iid, out ps) != 0) return null;
        var key = new PROPERTYKEY { fmtid = FMTID_AppUserModel, pid = PID_ID };
        PROPVARIANT v; ps.GetValue(ref key, out v);
        string s = (v.vt == 31 && v.p != IntPtr.Zero) ? Marshal.PtrToStringUni(v.p) : null;
        Marshal.ReleaseComObject(ps);
        return s;
    }

    // Relaunch properties first, then the ID, as the shell expects.
    public static int Tag(IntPtr hwnd, string appId, string relaunchCommand, string relaunchName, string relaunchIcon)
    {
        var iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
        IPropertyStore ps;
        int hr = SHGetPropertyStoreForWindow(hwnd, ref iid, out ps);
        if (hr != 0) return hr;
        try
        {
            if (!string.IsNullOrEmpty(relaunchCommand))
            {
                SetString(ps, PID_RelaunchCommand, relaunchCommand);
                SetString(ps, PID_RelaunchName, relaunchName);
                SetString(ps, PID_RelaunchIcon, relaunchIcon);
            }
            SetString(ps, PID_ID, appId);
        }
        catch (Exception e) { return Marshal.GetHRForException(e); }
        finally { Marshal.ReleaseComObject(ps); }

        IntPtr r;
        if (bigIcon != IntPtr.Zero) SendMessageTimeout(hwnd, 0x80 /*WM_SETICON*/, (IntPtr)1, bigIcon, 2 /*SMTO_ABORTIFHUNG*/, 500, out r);
        if (smallIcon != IntPtr.Zero) SendMessageTimeout(hwnd, 0x80, (IntPtr)0, smallIcon, 2, 500, out r);
        return 0;
    }
}
