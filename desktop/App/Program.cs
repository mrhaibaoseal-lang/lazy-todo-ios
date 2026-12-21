using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Media;
using Avalonia.Platform;
using Avalonia.Styling;
using Avalonia.Threading;
using Goldfish.Core;

namespace Goldfish;

static class Program
{
    public static string DataDir => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Goldfish");

    [STAThread]
    static int Main(string[] args)
    {
        // 只開一個：第二次打開就叫第一個跳出來
        using var single = new Mutex(true, "Local\\GoldfishDesktop", out var first);
        if (!first) { Native.SignalShow(); return 0; }
        AppDomain.CurrentDomain.UnhandledException += (_, e) => Log(e.ExceptionObject);
        TaskScheduler.UnobservedTaskException += (_, e) => { Log(e.Exception); e.SetObserved(); };
        return Build().StartWithClassicDesktopLifetime(args, ShutdownMode.OnExplicitShutdown);
    }

    public static AppBuilder Build() => AppBuilder.Configure<GoldfishApp>().UsePlatformDetect().With(new FontManagerOptions
    {
        DefaultFamilyName = OperatingSystem.IsWindows() ? "Microsoft JhengHei UI" : null,
        FontFallbacks = [new() { FontFamily = "Segoe UI Emoji" }],
    });

    /// <summary>只記錯誤本身，不記筆記內容；檔案留在這台電腦。</summary>
    public static void Log(object? error)
    {
        try
        {
            Directory.CreateDirectory(DataDir);
            var path = Path.Combine(DataDir, "error.log");
            if (File.Exists(path) && new FileInfo(path).Length > 500_000) File.Delete(path);
            File.AppendAllText(path, $"{DateTime.Now:s} {error}\n\n");
        }
        catch (IOException) { }
    }
}

sealed class GoldfishApp : Application
{
    MainWindow? main;
    QuickWindow? quick;
    Model? model;

    public override void Initialize()
    {
        Name = "金魚腦";
        RequestedThemeVariant = ThemeVariant.Dark;
        Ui.AddStyles(this);
    }

    public override void OnFrameworkInitializationCompleted()
    {
        base.OnFrameworkInitializationCompleted();
        if (ApplicationLifetime is not IClassicDesktopStyleApplicationLifetime life) return;
        Dispatcher.UIThread.UnhandledException += (_, e) => { Program.Log(e.Exception); e.Handled = true; };

        model = new Model(new Store(Program.DataDir));
        main = new MainWindow(model);
        quick = new QuickWindow(model);
        life.MainWindow = main;
        // 開機自動啟動時只待在右下角，不跳視窗
        if (!(life.Args ?? []).Contains("--tray")) main.Show();

        var open = new NativeMenuItem("打開金魚腦");
        open.Click += (_, _) => main.Reveal();
        var note = new NativeMenuItem("快速記一筆（Ctrl+Shift+Space）");
        note.Click += (_, _) => quick.Popup();
        var quit = new NativeMenuItem("結束");
        quit.Click += (_, _) => { main.Quitting = true; model.Store.SaveDrafts(); life.Shutdown(); };
        var tray = new TrayIcon
        {
            ToolTipText = "金魚腦", Icon = new WindowIcon(AssetLoader.Open(new Uri("avares://Goldfish/icon.ico"))),
            Menu = new NativeMenu { Items = { open, note, new NativeMenuItemSeparator(), quit } },
        };
        tray.Clicked += (_, _) => main.Reveal();
        TrayIcon.SetIcons(this, [tray]);
        main.QuitRequested = () => { model.Store.SaveDrafts(); life.Shutdown(); };

        Native.StartHotkey(() => Dispatcher.UIThread.Post(quick.Popup));
        Native.ListenShow(() => Dispatcher.UIThread.Post(main.Reveal));

        // 看得到視窗時每分鐘同步，收起來時每 5 分鐘
        var ticks = 0;
        DispatcherTimer.Run(() =>
        {
            if (main.IsVisible || ++ticks % 5 == 0) _ = model.Sync.Sync();
            return true;
        }, TimeSpan.FromMinutes(1));
        _ = model.Sync.Sync();
    }
}
