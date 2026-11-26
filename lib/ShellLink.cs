using System;
using System.Runtime.InteropServices;

// Reads and writes a shortcut's AppUserModelID, the ID Windows uses to group taskbar buttons.
public static class ShellLinkAppId
{
    [ComImport, Guid("00021401-0000-0000-C000-000000000046")] class CShellLink { }

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("0000010b-0000-0000-C000-000000000046")]
    interface IPersistFile
    {
        void GetClassID(out Guid c);
        [PreserveSig] int IsDirty();
        void Load([MarshalAs(UnmanagedType.LPWStr)] string f, uint mode);
        void Save([MarshalAs(UnmanagedType.LPWStr)] string f, bool remember);
        void SaveCompleted([MarshalAs(UnmanagedType.LPWStr)] string f);
        void GetCurFile(out IntPtr f);
    }

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct PROPERTYKEY { public Guid fmtid; public uint pid; }

    [StructLayout(LayoutKind.Explicit, Size = 24)]
    struct PROPVARIANT { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; }

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99")]
    interface IPropertyStore
    {
        void GetCount(out uint c);
        void GetAt(uint i, out PROPERTYKEY k);
        void GetValue(ref PROPERTYKEY k, out PROPVARIANT v);
        void SetValue(ref PROPERTYKEY k, ref PROPVARIANT v);
        void Commit();
    }

    static PROPERTYKEY IdKey { get { return new PROPERTYKEY { fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), pid = 5 }; } }

    public static void Set(string lnk, string appId)
    {
        var file = (IPersistFile)new CShellLink();
        file.Load(lnk, 2); // STGM_READWRITE
        var store = (IPropertyStore)file;
        var key = IdKey;
        var pv = new PROPVARIANT { vt = 31, p = Marshal.StringToCoTaskMemUni(appId) }; // VT_LPWSTR
        try { store.SetValue(ref key, ref pv); store.Commit(); }
        finally { Marshal.FreeCoTaskMem(pv.p); }
        file.Save(lnk, true);
        Marshal.ReleaseComObject(file);
    }

    public static string Get(string lnk)
    {
        var file = (IPersistFile)new CShellLink();
        try
        {
            file.Load(lnk, 0); // STGM_READ
            var key = IdKey;
            PROPVARIANT v;
            ((IPropertyStore)file).GetValue(ref key, out v);
            return (v.vt == 31 && v.p != IntPtr.Zero) ? Marshal.PtrToStringUni(v.p) : null;
        }
        catch { return null; }
        finally { Marshal.ReleaseComObject(file); }
    }
}
