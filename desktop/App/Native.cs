using System.Runtime.InteropServices;
using Microsoft.Win32;

namespace Goldfish;

/// <summary>只有 Windows 有的東西：全域快捷鍵、開機啟動、只開一個。其他系統（開發、截圖測試）什麼都不做。</summary>
static partial class Native
{
    const string ShowEvent = "Local\\GoldfishDesktopShow";
    public static bool HotkeyOk { get; private set; } = true;

    [LibraryImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool RegisterHotKey(nint hwnd, int id, uint mods, uint key);
    [LibraryImport("user32.dll", EntryPoint = "GetMessageW")]
    private static partial int GetMessage(out Msg msg, nint hwnd, uint min, uint max);
    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool SetForegroundWindow(nint hwnd);
    [StructLayout(LayoutKind.Sequential)]
    struct Msg { public nint Hwnd; public uint Message; public nuint W; public nint L; public uint Time; public int X, Y, Private; }

    /// <summary>Ctrl+Shift+Space。沒有視窗也收得到，所以自己開一條執行緒等。</summary>
    public static void StartHotkey(Action pressed)
    {
        if (!OperatingSystem.IsWindows()) return;
        new Thread(() =>
        {
            const uint control = 2, shift = 4, noRepeat = 0x4000, space = 0x20, wmHotkey = 0x312;
            HotkeyOk = RegisterHotKey(0, 1, control | shift | noRepeat, space);
            if (!HotkeyOk) return;
            while (GetMessage(out var m, 0, 0, 0) > 0) if (m.Message == wmHotkey) pressed();
        }) { IsBackground = true, Name = "hotkey" }.Start();
    }

    public static void ListenShow(Action show)
    {
        if (!OperatingSystem.IsWindows()) return;
        var e = new EventWaitHandle(false, EventResetMode.AutoReset, ShowEvent);
        new Thread(() => { while (e.WaitOne()) show(); }) { IsBackground = true, Name = "show" }.Start();
    }

    public static void SignalShow()
    {
        if (OperatingSystem.IsWindows() && EventWaitHandle.TryOpenExisting(ShowEvent, out var e)) using (e) e.Set();
    }

    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    public static bool StartWithWindows
    {
        get
        {
            if (!OperatingSystem.IsWindows()) return false;
            using var k = Registry.CurrentUser.OpenSubKey(RunKey);
            return k?.GetValue("Goldfish") is not null;
        }
        set
        {
            if (!OperatingSystem.IsWindows()) return;
            using var k = Registry.CurrentUser.CreateSubKey(RunKey);
            if (value) k.SetValue("Goldfish", $"\"{Environment.ProcessPath}\" --tray"); else k.DeleteValue("Goldfish", false);
        }
    }
}
