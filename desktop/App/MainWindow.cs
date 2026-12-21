using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform;
using Avalonia.Threading;
using Goldfish.Core;
using Goldfish.Pages;

namespace Goldfish;

/// <summary>一個分頁。內容變了就重畫，正在打字的輸入框由各頁自己留著不重建。</summary>
abstract class Page(MainWindow win) : UserControl
{
    protected MainWindow Win { get; } = win;
    protected Model M => Win.Model;
    protected View Data => Win.Model.View;
    public abstract void Render();
}

sealed class MainWindow : Window
{
    public Model Model { get; }
    public bool Quitting { get; set; }
    public Action? QuitRequested { get; set; }
    readonly Border body = new();
    readonly StackPanel nav = new() { Spacing = 1 };
    readonly Border status = new();
    readonly Panel root = new();
    readonly Dictionary<string, Page> pages = [];
    Control? overlay;
    string current = "today";
    DateTime day = Clock.Today;

    static readonly (string Key, string Name, string Icon)[] Items =
        [("today", "今日", "emoji:star"), ("todos", "待辦", "emoji:clipboard"), ("calendar", "行事曆", "emoji:calendar"), ("notes", "筆記", "emoji:memo"), ("projects", "專案", "emoji:clapper")];

    public MainWindow(Model model)
    {
        Model = model;
        Title = "金魚腦";
        Icon = new WindowIcon(AssetLoader.Open(new Uri("avares://Goldfish/icon.ico")));
        Width = 1360; Height = 860; MinWidth = 960; MinHeight = 600;
        Background = Ui.Bg;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;

        var side = new Border
        {
            Width = 210, Background = Ui.Side, Padding = new(8, 16, 8, 8),
            Child = new DockPanel
            {
                Children =
                {
                    status.With(s => DockPanel.SetDock(s, Dock.Bottom)),
                    nav,
                },
            },
        };
        DockPanel.SetDock(side, Dock.Left);
        root.Children.Add(new DockPanel { Children = { side, body } });
        Content = root;

        pages["today"] = new TodayPage(this);
        pages["todos"] = new TodosPage(this);
        pages["calendar"] = new CalendarPage(this);
        pages["notes"] = new NotesPage(this);
        pages["projects"] = new ProjectsPage(this);
        pages["settings"] = new SettingsPage(this);

        model.Changed += content => Dispatcher.UIThread.Post(() => Refresh(content));
        // 半夜換日：今天、逾期都要重算
        DispatcherTimer.Run(() => { if (Clock.Today != day) { day = Clock.Today; Refresh(true); } return true; }, TimeSpan.FromSeconds(30));
        Activated += (_, _) => _ = model.Sync.Sync();
        AddHandler(KeyDownEvent, Keys, Avalonia.Interactivity.RoutingStrategies.Tunnel);
        Go(model.Store.Token is null && model.Store.Records.Raw.Count == 0 ? "settings" : "today");
    }

    public T PageOf<T>(string key) where T : Page => (T)pages[key];

    public void Go(string key)
    {
        current = key;
        pages[key].Render();
        body.Child = pages[key];
        RenderNav();
    }

    void Refresh(bool content)
    {
        if (content || current == "settings") pages[current].Render();
        RenderNav();
    }

    public void OpenNote(string id) { PageOf<NotesPage>("notes").Select(id); Go("notes"); }
    public void OpenProject(string id) { PageOf<ProjectsPage>("projects").Select(id); Go("projects"); }
    public void OpenTodo(string id) { PageOf<TodosPage>("todos").Select(id); Go("todos"); }
    public void Open(Agenda.Item i)
    {
        if (i.Todo is { } t) OpenTodo(t.Id); else OpenProject(i.Project!.Id);
    }

    void RenderNav()
    {
        var today = Clock.Today;
        nav.Children.Clear();
        nav.Children.Add(Ui.H(8, new Image { Source = new Avalonia.Media.Imaging.Bitmap(AssetLoader.Open(new Uri("avares://Goldfish/icon.ico"))), Width = 20, Height = 20 }, Ui.T("金魚腦", 13, bold: true)).With(h => h.Margin = new(2, 0, 0, 12)));
        foreach (var (key, name, icon) in Items)
        {
            var n = key switch
            {
                "today" => Agenda.Between(Data, today, today.AddDays(1))[today].Count(i => !i.Done),
                "todos" => Data.Todos.Count(t => !t.IsDone),
                "projects" => Data.Projects.Count(p => !p.Finished),
                _ => 0,
            };
            nav.Children.Add(NavButton(key, Ui.Row(Ui.Icon(Model, icon), Ui.T(name, 13.5), n > 0 ? Ui.T(n.ToString(), 12, Ui.Dim) : null)));
        }
        nav.Children.Add(Ui.T("抽屜", 11, Ui.Dim).With(t => t.Margin = new(10, 16, 0, 4)));
        var notes = PageOf<NotesPage>("notes");
        foreach (var d in Data.Drawers.Take(12))
        {
            var count = Data.Notes.Count(x => x.DrawerID == d.Id && !x.Archived);
            var b = Ui.Btn(Ui.Row(Ui.Icon(Model, d.Icon), Ui.T(d.Name, 13), count > 0 ? Ui.T(count.ToString(), 12, Ui.Dim) : null), () => { notes.Filter(d.Id); Go("notes"); }, pad: new(10, 6), radius: 6);
            b.HorizontalAlignment = HorizontalAlignment.Stretch; b.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            if (current == "notes" && notes.DrawerFilter == d.Id) b.Classes.Add("on");
            nav.Children.Add(b);
        }

        var (color, text) = Model.Sync.State switch
        {
            SyncState.NotPaired => (Ui.Dim, "還沒連到手機"),
            SyncState.Offline => (Ui.AccentText, "沒有網路，先存在電腦"),
            SyncState.Revoked => (Ui.Red, "已被停用，請重新配對"),
            SyncState.Error => (Ui.Red, "同步有問題，按這裡看"),
            _ => (Ui.Green, Model.Store.LastPhoneSync is { } ms ? "手機 " + Ago(DateTimeOffset.FromUnixTimeMilliseconds(ms)) + "上傳" : "等手機第一次上傳"),
        };
        var waiting = Model.Sync.Ops.Count(o => !o.Failed);
        status.Child = NavButton("settings", Ui.Row(new Avalonia.Controls.Shapes.Ellipse { Width = 8, Height = 8, Fill = color },
            Ui.V(1, Ui.T("設定與同步", 13), Ui.T(text, 11, Ui.Dim), waiting > 0 ? Ui.T($"{waiting} 筆等手機收", 11, Ui.C("#a8d4ff")) : null)));
    }
    View Data => Model.View;

    Button NavButton(string key, Control c)
    {
        var b = Ui.Btn(c, () => { if (key == "notes") PageOf<NotesPage>("notes").Filter(null); Go(key); }, pad: new(10, 7), radius: 6);
        b.HorizontalAlignment = HorizontalAlignment.Stretch; b.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        if (current == key && !(key == "notes" && PageOf<NotesPage>("notes").DrawerFilter is not null)) b.Classes.Add("on");
        return b;
    }

    public static string Ago(DateTimeOffset t) => (Clock.UtcNow() - t) switch
    {
        { TotalMinutes: < 1 } => "剛剛", { TotalHours: < 1 } d => $"{(int)d.TotalMinutes} 分鐘前", { TotalDays: < 1 } d => $"{(int)d.TotalHours} 小時前", var d => $"{(int)d.TotalDays} 天前",
    };

    /// <summary>全視窗看圖、看 PDF、看機位圖。Esc 或點旁邊關掉。</summary>
    public void Show(Control content, string title, Control? extra = null)
    {
        CloseOverlay();
        var close = Ui.Btn("關閉（Esc）", CloseOverlay, Ui.Raised);
        var bar = Ui.Row(null, Ui.T(title, 14, bold: true), Ui.H(8, extra, close)).With(b => { b.Margin = new(20, 12); DockPanel.SetDock(b, Dock.Top); });
        overlay = new Border { Background = Ui.C("#f2141414"), Child = new DockPanel { Children = { bar, new Border { Padding = new(20, 0, 20, 20), Child = content } } } };
        root.Children.Add(overlay);
        close.Focus();
    }
    void CloseOverlay()
    {
        if (overlay is null) return;
        root.Children.Remove(overlay);
        overlay = null;
    }
    public void ShowPhoto(string name) => Show(new Border { Child = Ui.Photo(Model, name, false).With(p => { p.HorizontalAlignment = HorizontalAlignment.Center; ((Panel)p).VerticalAlignment = VerticalAlignment.Center; }) }, "照片");
    public async void ShowPdf(Note n)
    {
        var path = "PDFs/" + n.PdfFileName;
        Show(Ui.T("載入中…", 14, Ui.Dim).With(t => t.HorizontalAlignment = HorizontalAlignment.Center), n.Headline);
        var mine = overlay;
        var file = await Model.Sync.File(path);
        if (overlay != mine) return;
        if (file is null) { Show(Ui.T("這份 PDF 還沒從手機上傳，或現在沒有網路", 14, Ui.Dim).With(t => t.HorizontalAlignment = HorizontalAlignment.Center), n.Headline); return; }
        Show(new PdfView(file, Math.Clamp(Bounds.Width - 160, 500, 1000)), n.Headline, Ui.Grey("用其他程式開", () => Ui.Shell(file)));
    }

    void Keys(object? s, KeyEventArgs e)
    {
        if (e.Key == Key.Escape && overlay is not null) { CloseOverlay(); e.Handled = true; return; }
        if (e.Key == Key.F5) { _ = Model.Sync.Sync(); e.Handled = true; return; }
        if (!e.KeyModifiers.HasFlag(KeyModifiers.Control) || e.KeyModifiers.HasFlag(KeyModifiers.Shift) || e.KeyModifiers.HasFlag(KeyModifiers.Alt)) return;
        var i = e.Key - Key.D1;
        if (i >= 0 && i < Items.Length) { Go(Items[i].Key); e.Handled = true; }
        else if (e.Key == Key.N) { Go("notes"); PageOf<NotesPage>("notes").Compose(); e.Handled = true; }
        else if (e.Key == Key.F) { Go("notes"); PageOf<NotesPage>("notes").FocusSearch(); e.Handled = true; }
    }

    public void Reveal()
    {
        Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
        if (OperatingSystem.IsWindows() && TryGetPlatformHandle() is { } h) Native.SetForegroundWindow(h.Handle);
    }

    protected override void OnClosing(WindowClosingEventArgs e)
    {
        base.OnClosing(e);
        if (Quitting || e.CloseReason is WindowCloseReason.OSShutdown or WindowCloseReason.ApplicationShutdown) return;
        Model.Store.SaveDrafts();
        e.Cancel = true;
        if (Model.Store.Settings.CloseToTray) Hide();
        else { Quitting = true; Dispatcher.UIThread.Post(() => QuitRequested?.Invoke()); }
    }

    /// <summary>輸入框接上草稿：打字就記住，關掉再開還在。</summary>
    public void KeepDraft(TextBox box, Func<string?> key)
    {
        box.TextChanged += (_, _) =>
        {
            if (key() is not { } k) return;
            if (string.IsNullOrEmpty(box.Text)) Model.Store.Drafts.Remove(k); else Model.Store.Drafts[k] = box.Text;
            saveDrafts ??= new DispatcherTimer(TimeSpan.FromSeconds(1), DispatcherPriority.Background, (t, _) => { ((DispatcherTimer)t!).Stop(); Model.Store.SaveDrafts(); });
            saveDrafts.Stop(); saveDrafts.Start();
        };
    }
    DispatcherTimer? saveDrafts;
}
