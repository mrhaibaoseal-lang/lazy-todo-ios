using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Headless;
using Avalonia.Input;
using Avalonia.Media.Imaging;
using Avalonia.Threading;
using Avalonia.VisualTree;
using Goldfish.Core;
using Goldfish.Pages;
using Xunit;

namespace Goldfish.Tests;

/// <summary>用假資料把每個畫面真的畫出來、按一按。設環境變數 SHOTS=資料夾 就把截圖存下來看。</summary>
public sealed class ScreenTests : IDisposable
{
    sealed class HeadlessApp : Application
    {
        public override void Initialize() { RequestedThemeVariant = Avalonia.Styling.ThemeVariant.Dark; Ui.AddStyles(this); }
        public static AppBuilder BuildAvaloniaApp() => AppBuilder.Configure<HeadlessApp>().UseSkia().UseHeadless(new AvaloniaHeadlessPlatformOptions { UseHeadlessDrawing = false });
    }
    static readonly Lazy<HeadlessUnitTestSession> session = new(() => HeadlessUnitTestSession.StartNew(typeof(HeadlessApp)));
    readonly string dir = Directory.CreateTempSubdirectory("goldfish").FullName;
    public void Dispose() { Clock.UtcNow = () => DateTimeOffset.UtcNow; Directory.Delete(dir, true); }

    /// <summary>假雲端：什麼都沒變、給得出照片和 PDF；記下送出的修改。</summary>
    sealed class FakeCloud(string dir) : HttpMessageHandler
    {
        public List<string> Sent { get; } = [];
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage r, CancellationToken ct)
        {
            var path = r.RequestUri!.AbsolutePath;
            static HttpResponseMessage Json(string s) => new(HttpStatusCode.OK) { Content = new StringContent(s, Encoding.UTF8, "application/json") };
            if (path.EndsWith("/pull")) return Json("{\"records\":[],\"next\":1,\"more\":false,\"lastPhoneSync\":" + DateTimeOffset.UtcNow.AddMinutes(-3).ToUnixTimeMilliseconds() + ",\"ops\":[]}");
            if (path.EndsWith("/ops"))
            {
                var body = JsonNode.Parse(await r.Content!.ReadAsStringAsync(ct))!["ops"]!.AsArray();
                foreach (var o in body) Sent.Add(o!["item"]!.ToJsonString(Core.Json.Options));
                return Json(new JsonObject { ["results"] = new JsonArray([.. body.Select(o => (JsonNode)new JsonObject { ["uid"] = o!["uid"]!.GetValue<string>(), ["ok"] = true })]) }.ToJsonString());
            }
            var file = Path.Combine(dir, Path.GetFileName(path));
            return File.Exists(file) ? new(HttpStatusCode.OK) { Content = new ByteArrayContent(await File.ReadAllBytesAsync(file, ct)) } : new(HttpStatusCode.NotFound);
        }
    }

    async Task Run(Func<MainWindow, FakeCloud, Task> test, bool paired = true)
    {
        await session.Value.Dispatch(async () =>
        {
            Clock.UtcNow = () => new DateTimeOffset(2026, 12, 21, 14, 5, 0, TimeSpan.FromHours(8));
            var assets = Path.Combine(dir, "cloud");
            Directory.CreateDirectory(assets);
            var store = new Store(Path.Combine(dir, "data"));
            if (paired) { store.SetToken("ltd_test"); Sample.Fill(store.Records, assets); store.Settings.DeviceName = "桌機"; store.LastPhoneSync = 1; }
            var cloud = new FakeCloud(assets);
            var w = new MainWindow(new Model(store, cloud));
            w.Show();
            await Settle();
            await test(w, cloud);
            w.Quitting = true;
            w.Close();
            return true;
        }, CancellationToken.None);
    }
    static async Task Settle(int ms = 250) { await Task.Delay(ms); Dispatcher.UIThread.RunJobs(); AvaloniaHeadlessPlatform.ForceRenderTimerTick(); Dispatcher.UIThread.RunJobs(); }
    static async Task Shot(Window w, string name)
    {
        await Settle();
        using var frame = w.CaptureRenderedFrame();
        Assert.NotNull(frame);
        if (Environment.GetEnvironmentVariable("SHOTS") is { } to) { Directory.CreateDirectory(to); frame.Save(Path.Combine(to, name + ".png"), PngBitmapEncoderOptions.Default); }
    }
    static T Find<T>(Visual root, Func<T, bool> ok) where T : Visual => root.GetVisualDescendants().OfType<T>().First(ok);
    static bool Says(Visual v, string s) => v.GetVisualDescendants().OfType<TextBlock>().Any(t => t.Text?.Contains(s) == true);
    static void Click(Visual v)
    {
        var top = (Window)TopLevel.GetTopLevel(v)!;
        var p = v.TranslatePoint(new(v.Bounds.Width / 2, v.Bounds.Height / 2), top)!.Value;
        top.MouseDown(p, MouseButton.Left); top.MouseUp(p, MouseButton.Left);
        Dispatcher.UIThread.RunJobs();
    }

    [Fact]
    public Task EveryPageDraws() => Run(async (w, _) =>
    {
        foreach (var p in new[] { "today", "todos", "calendar", "projects", "settings" }) { w.Go(p); await Shot(w, p); }
        w.OpenProject(Sample.FilmProject); await Shot(w, "project-film");
        w.OpenNote(Sample.Film); await Shot(w, "notes");
        w.Model.Store.Settings.NotesAsList = true; w.Go("notes"); await Shot(w, "notes-list");
        Find<ScrollViewer>(w, s => s.Content is Border { Child: NoteReader }).ScrollToEnd(); await Shot(w, "notes-end");
        w.PageOf<NotesPage>("notes").Compose(); await Shot(w, "compose");
        w.ShowPdf(w.Model.View.Note(Sample.PdfNote)!); await Settle(900); await Shot(w, "pdf");
        Assert.True(Says(w, "1 / 3"));
        w.KeyPress(Key.Escape, RawInputModifiers.None, PhysicalKey.Escape, null);
        w.OpenTodo(Sample.Report); await Shot(w, "todo-detail");
        w.Width = 960; w.Height = 600;
        foreach (var p in new[] { "today", "todos", "calendar", "notes", "projects" }) { w.Go(p); await Shot(w, "small-" + p); }
    });

    [Fact]
    public Task FirstRunAsksForCode() => Run(async (w, _) => { await Shot(w, "pair"); Assert.True(Says(w, "產生配對碼")); }, paired: false);

    [Fact]
    public Task CheckingInsideCardOnlyChecks() => Run(async (w, cloud) =>
    {
        var row = Find<Button>(w, b => b.Classes.Contains("solid") && Says(b, "交統計報告"));
        Click(Find<Button>(row, _ => true));
        await Settle();
        Assert.IsType<TodayPage>(((Border)((DockPanel)((Panel)w.Content!).Children[0]).Children[1]).Child);   // 沒有跳去待辦頁
        Assert.True(w.Model.View.Todos.First(t => t.Id == Sample.Report).IsDone);
        Assert.Contains("todo_complete", Assert.Single(cloud.Sent));
    });

    [Fact]
    public Task TypingSurvivesSyncAndRestart() => Run(async (w, _) =>
    {
        w.PageOf<NotesPage>("notes").Compose();
        w.Go("notes"); await Settle();
        var box = Find<TextBox>(w, t => t.AcceptsReturn && t.MinHeight == 320);
        box.Focus();
        w.KeyTextInput("寫到一半");
        w.Model.Sync.Add(new Op { Item = new() { ["kind"] = "todo", ["title"] = "別的東西變了" } });
        await Settle();
        Assert.Same(box, Find<TextBox>(w, t => t.MinHeight == 320));
        Assert.True(box.IsFocused);
        await Settle(1200);
        Assert.Equal("寫到一半", new Store(Path.Combine(dir, "data")).Drafts["new"]);
    });

    [Fact]
    public Task EditTodoAndAppendNote() => Run(async (w, cloud) =>
    {
        w.OpenTodo(Sample.Report); await Settle();
        Find<TextBox>(w, t => t.Text?.StartsWith("2026/12/21") == true).Text = "週五下午3點";
        Click(Find<Button>(w, b => b.Content is TextBlock { Text: "儲存" })); await Settle();
        Assert.Contains("\"due\":\"2026-12-25T15:00\"", cloud.Sent[^1]);
        Assert.Contains("\"expect\":{\"title\":\"交統計報告\",\"due\":\"2026-12-21T17:00\"}", cloud.Sent[^1]);

        w.OpenNote(Sample.Film); await Settle();
        var add = Find<TextBox>(w, t => t.PlaceholderText?.StartsWith("在這則筆記最後") == true);
        add.Text = "[ ] 借三腳架";
        add.Focus();
        w.KeyPress(Key.Enter, RawInputModifiers.Control, PhysicalKey.Enter, null); await Settle();
        Assert.Contains("note_append", cloud.Sent[^1]);
        Assert.Equal("todo", w.Model.View.Note(Sample.Film)!.Blocks[^1].Type);
        Assert.True(Says(w, "借三腳架"));
    });

    [Fact]
    public Task QuickWindowSavesTodo() => Run(async (w, cloud) =>
    {
        var q = new QuickWindow(w.Model);
        q.Popup(); await Settle();
        q.KeyTextInput("明天下午三點 跟阿哲勘頂樓"); await Shot(q, "quick");
        q.KeyPress(Key.Enter, RawInputModifiers.None, PhysicalKey.Enter, null); await Settle();
        Assert.False(q.IsVisible);
        Assert.Contains("\"due\":\"2026-12-22T15:00\"", Assert.Single(cloud.Sent));
    });
}
