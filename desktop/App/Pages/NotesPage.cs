using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using Goldfish.Core;

namespace Goldfish.Pages;

sealed class NotesPage : Page
{
    readonly TextBox search = Ui.Field("搜尋筆記（Ctrl+F）", size: 13);
    readonly WrapPanel chips = new() { ItemSpacing = 6, LineSpacing = 6 };
    readonly Border list = new(), reader = new();
    readonly Grid cols = new();
    readonly ScrollViewer listScroll, readScroll;
    readonly TextBox compose = Ui.Field("第一行是標題，下面是內容。\n「- 」開頭是項目，「[ ] 」開頭是勾選，「# 」開頭是大標題。", true, 15);
    readonly TextBox append = Ui.Field("在這則筆記最後加一段…（Ctrl+Enter 加入）", true);
    readonly ComboBox drawerPick = new() { MinWidth = 150 }, projectPick = new() { MinWidth = 150 };
    string kind = "all", readerKey = "";
    string? selected;
    bool composing;
    int shown = 120;
    public string? DrawerFilter { get; private set; }

    const string Auto = "抽屜：手機自動分", NoProject = "不放進專案";

    public NotesPage(MainWindow win) : base(win)
    {
        listScroll = Ui.Scroll(list);
        readScroll = Ui.Scroll(reader);
        var tick = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(180) };
        tick.Tick += (_, _) => { tick.Stop(); shown = 120; RenderList(); };
        search.TextChanged += (_, _) => { tick.Stop(); tick.Start(); };
        search.KeyDown += (_, e) => { if (e.Key == Key.Escape) search.Text = ""; };

        win.KeepDraft(compose, () => "new");
        compose.Text = M.Store.Drafts.GetValueOrDefault("new");
        compose.MinHeight = 320;
        win.KeepDraft(append, () => selected);
        append.MinHeight = 70; append.MaxHeight = 260;
        append.AddHandler(KeyDownEvent, (_, e) => { if (e.Key == Key.Enter && e.KeyModifiers == KeyModifiers.Control) { e.Handled = true; Append(); } }, Avalonia.Interactivity.RoutingStrategies.Tunnel);
        compose.AddHandler(KeyDownEvent, (_, e) => { if (e.Key == Key.Enter && e.KeyModifiers == KeyModifiers.Control) { e.Handled = true; SaveNew(); } }, Avalonia.Interactivity.RoutingStrategies.Tunnel);

        var top = Ui.V(10, search, chips)
            .With(t => { t.Margin = new(18, 18, 18, 10); DockPanel.SetDock(t, Dock.Top); });
        var left = new Border { BorderBrush = Ui.Line, BorderThickness = new(0, 0, 1, 0), Child = new DockPanel { Children = { top, listScroll } } };
        cols.Children.Add(left);
        cols.Children.Add(readScroll);
        Grid.SetColumn(readScroll, 1);
        Content = cols;
        SizeChanged += (_, e) => { if (e.WidthChanged && !M.Store.Settings.NotesAsList) Render(); };
    }

    public void Filter(string? drawer) { DrawerFilter = drawer; shown = 120; listScroll.Offset = default; }
    public void Select(string id) { selected = id; composing = false; }
    public void FocusSearch() => Dispatcher.UIThread.Post(() => { search.Focus(); search.SelectAll(); });
    public void Compose() { composing = true; Render(); Dispatcher.UIThread.Post(() => compose.Focus()); }

    /// <summary>卡片排法時右邊內文的寬度。</summary>
    int ReaderWidth => (int)Math.Clamp(Bounds.Width * 0.44, 380, 640);

    void SaveNew()
    {
        if (string.IsNullOrWhiteSpace(compose.Text)) return;
        M.AddNote(compose.Text, drawerPick.SelectedIndex > 0 ? (string)drawerPick.SelectedItem! : null, projectPick.SelectedIndex > 0 ? (string)projectPick.SelectedItem! : null);
        compose.Text = "";
        composing = false;
        selected = M.View.Notes.Where(n => n.IsNew).MaxBy(n => n.CreatedAt)?.Id;
        Render();
    }

    void Append()
    {
        if (Data.Note(selected) is not { IsNew: false } n || string.IsNullOrWhiteSpace(append.Text)) return;
        M.AppendNote(n, append.Text);
        append.Text = "";
        Dispatcher.UIThread.Post(() => readScroll.ScrollToEnd(), DispatcherPriority.Background);
    }

    public override void Render()
    {
        cols.ColumnDefinitions = M.Store.Settings.NotesAsList ? new("340,*") : new($"*,{ReaderWidth}");
        chips.Children.Clear();
        chips.Children.Add(Ui.Btn(M.Store.Settings.NotesAsList ? "卡片" : "清單", () => { M.Store.Settings.NotesAsList ^= true; M.Store.SaveSettings(); Render(); }, Ui.Raised, pad: new(12, 5), radius: 99, tip: "切換排法"));
        chips.Children.Add(Ui.Btn("＋ 新筆記", Compose, Ui.Accent, Ui.C("#111111"), new(12, 5), 99, "Ctrl+N"));
        foreach (var (k, name) in new[] { ("all", "全部"), ("photo", "照片"), ("url", "網址"), ("pdf", "PDF"), ("plan", "機位圖／分鏡"), ("archived", "已收起") })
            chips.Children.Add(Ui.Chip(Ui.T(name, 12, kind == k ? Ui.C("#111111") : Ui.Soft), kind == k, () => { kind = k; shown = 120; Render(); }));
        RenderList();
        RenderReader();
    }

    bool Match(Note n) => (kind == "archived") == n.Archived && (DrawerFilter is null || n.DrawerID == DrawerFilter) && kind switch
    {
        "photo" => n.FirstPhoto is not null, "url" => n.UrlString is not null, "pdf" => n.PdfFileName is not null,
        "plan" => Block.Flatten(n.Blocks).Any(b => b.Type is "cameraPlan" or "storyboard"), _ => true,
    } && n.Matches(search.Text ?? "");

    void RenderList()
    {
        var notes = Data.Notes.Where(Match).OrderByDescending(n => n.Pinned).ThenByDescending(n => n.UpdatedAt).ToList();
        var asList = M.Store.Settings.NotesAsList;
        var width = Bounds.Width - ReaderWidth - 36;
        var n = asList ? 1 : Math.Clamp((int)(width / 215), 1, 5);
        var g = new Grid { ColumnDefinitions = new(string.Join(",", Enumerable.Repeat("*", n))), ColumnSpacing = 12 };
        var columns = Enumerable.Range(0, n).Select(_ => new StackPanel { Spacing = 12 }).ToArray();
        var heights = new double[n];
        for (var i = 0; i < n; i++) { Grid.SetColumn(columns[i], i); g.Children.Add(columns[i]); }
        foreach (var note in notes.Take(shown))
        {
            // 放進目前最短的那一欄
            var i = Array.IndexOf(heights, heights.Min());
            var (card, h) = CardFor(note, asList);
            columns[i].Children.Add(card);
            heights[i] += h;
        }
        var p = Ui.V(12, g).With(x => x.Margin = new(18, 4, 18, 30));
        if (notes.Count == 0) p.Children.Add(Ui.T(Data.Notes.Count == 0 ? "還沒有筆記" : "找不到符合的筆記", 13, Ui.Dim));
        if (notes.Count > shown) p.Children.Add(Ui.Grey($"再多顯示（還有 {notes.Count - shown} 則）", () => { shown += 200; RenderList(); }));
        list.Child = p;
    }

    public static string Preview(Note n)
    {
        var s = string.Join(" ", Block.PlainText(n.Blocks).Split('\n').Select(x => x.Trim()).Where(x => x != ""));
        return s.Length > 160 ? s[..160] : s;
    }

    (Control, double) CardFor(Note n, bool compact)
    {
        var d = Data.Drawer(n.DrawerID);
        var h = 78.0;
        var p = new StackPanel();
        var plan = Block.Flatten(n.Blocks).Select(b => b.Plan ?? b.Frames?.FirstOrDefault(f => !f.Plan.IsEmpty)?.Plan).FirstOrDefault(x => x is { IsEmpty: false });
        if (n.FirstPhoto is { } photo) { var ph = compact ? 90 : 140; p.Children.Add(Ui.Photo(M, photo, true, ph)); h += ph; }
        else if (plan is not null) { p.Children.Add(new PlanCanvas(M, plan, 4 / 3.0) { Margin = new(8, 8, 8, 0), MaxHeight = compact ? 90 : 160, HorizontalAlignment = HorizontalAlignment.Left }); h += compact ? 90 : 160; }
        else if (n.PdfFileName is not null) { p.Children.Add(new Border { Height = 70, Background = Ui.C("#f4f1ea"), Child = Ui.T($"PDF · {n.PdfPages} 頁", 12, Ui.C("#555555")).With(t => t.HorizontalAlignment = HorizontalAlignment.Center) }); h += 70; }
        var preview = Preview(n);
        if (preview != "") h += 40;
        var project = Data.Project(n.ProjectID)?.Name;
        p.Children.Add(Ui.V(5, Ui.T((n.Pinned ? "📌 " : "") + n.Headline, 13.5, bold: true, wrap: true).With(t => { t.MaxLines = 2; t.TextTrimming = TextTrimming.CharacterEllipsis; }),
            preview == "" ? null : Ui.T(preview, 12, Ui.C("#b5b5b5"), wrap: true).With(t => { t.MaxLines = compact ? 1 : 3; t.TextTrimming = TextTrimming.CharacterEllipsis; }),
            Ui.Row(d is null ? null : Ui.Icon(M, d.Icon, 14), Ui.T(string.Join(" · ", new[] { d?.Name, project, n.SourceName }.Where(x => !string.IsNullOrEmpty(x))), 11, Ui.Dim), Ui.PendingTag(n.Pending), 5)).With(x => x.Margin = new(12, 10)));
        var b = Ui.CardBtn(p, () => { Select(n.Id); Render(); }, pad: new(0));
        if (selected == n.Id && !composing) { b.BorderBrush = Ui.Accent; b.BorderThickness = new(1.5); }
        return (b, h);
    }

    void RenderReader()
    {
        if (composing)
        {
            if (readerKey == "new") return;
            readerKey = "new";
            drawerPick.ItemsSource = new[] { Auto }.Concat(Data.Drawers.Select(d => d.Name)).ToList();
            drawerPick.SelectedItem = Data.Drawer(DrawerFilter)?.Name ?? Auto;
            projectPick.ItemsSource = new[] { NoProject }.Concat(Data.Projects.Where(p => !p.Finished).Select(p => p.Name)).ToList();
            projectPick.SelectedIndex = 0;
            Detach(compose); Detach(drawerPick); Detach(projectPick);
            reader.Child = Ui.V(14, Ui.T("新筆記", 22, bold: true), compose, new WrapPanel { ItemSpacing = 8, LineSpacing = 8, Children = { drawerPick, projectPick } },
                Ui.H(8, Ui.Primary("存（Ctrl+Enter）", SaveNew), Ui.Grey("先放著", () => { composing = false; Render(); }))).With(p => p.Margin = new(28, 24));
            readScroll.Offset = default;
            return;
        }
        var n = Data.Note(selected);
        if (n is null)
        {
            // 剛新增的筆記被手機收走、換成正式的那一則：打開內容一樣的
            readerKey = "";
            reader.Child = Ui.T("點一則筆記來看", 14, Ui.Dim).With(t => { t.HorizontalAlignment = HorizontalAlignment.Center; t.Margin = new(0, 120, 0, 0); });
            return;
        }
        var key = $"{n.Id}|{n.UpdatedAt}|{n.Blocks.Count}|{n.Pending}|{n.BlocksData?.GetHashCode()}|{n.Text.GetHashCode()}|{n.DrawerID}|{n.ProjectID}";
        if (key == readerKey) return;   // 沒變就不重畫，捲到哪裡、選了什麼字都留著
        if (!readerKey.StartsWith(n.Id)) { readScroll.Offset = default; append.Text = M.Store.Drafts.GetValueOrDefault(n.Id) ?? ""; }
        readerKey = key;
        Detach(append);
        reader.Child = new NoteReader(Win, n, append, Append);
    }

    static void Detach(Control c) => (c.Parent as Panel)?.Children.Remove(c);
}

/// <summary>右邊的筆記內文。</summary>
sealed class NoteReader : UserControl
{
    readonly MainWindow win;
    Model M => win.Model;

    public NoteReader(MainWindow win, Note n, TextBox append, Action add)
    {
        this.win = win;
        var d = M.View.Drawer(n.DrawerID);
        var tags = new WrapPanel { ItemSpacing = 8, LineSpacing = 6 };
        if (d is not null) tags.Children.Add(Ui.H(5, Ui.Icon(M, d.Icon, 16), Ui.T(d.Name, 12, Ui.Soft)));
        if (M.View.Project(n.ProjectID) is { } p) tags.Children.Add(Ui.Btn(Ui.T(p.Name, 12, Ui.AccentText), () => win.OpenProject(p.Id), Ui.AccentSoft, pad: new(10, 3), radius: 99));
        if (n.DueDate is { } due) tags.Children.Add(Ui.Tag(Agenda.DueText(Clock.Wall(due), false, Clock.Today)));
        tags.Children.Add(Ui.T($"改於 {Clock.Wall(n.UpdatedAt):yyyy/M/d HH:mm}", 11.5, Ui.Dim));
        if (Ui.PendingTag(n.Pending) is { } tag) tags.Children.Add(tag);

        var body = new StackPanel { Spacing = 10 };
        body.Children.Add(tags);
        body.Children.Add(Ui.Row(n.IconName is null ? null : Ui.Icon(M, n.IconName, 34), Ui.Sel(n.Headline, 26, Ui.Text, true).With(t => t.LineHeight = 36)));
        if (n.UrlString is { } url)
        {
            body.Children.Add(Ui.Grey("在瀏覽器打開" + (n.SourceName is { } s ? "（" + s + "）" : ""), () => Ui.OpenUrl(url)).With(b => b.HorizontalAlignment = HorizontalAlignment.Left));
        }
        if (n.PdfFileName is not null) body.Children.Add(Ui.Primary($"看 PDF（{n.PdfPages} 頁）", () => win.ShowPdf(n)).With(b => b.HorizontalAlignment = HorizontalAlignment.Left));
        foreach (var name in n.PhotoFileNames) body.Children.Add(Photo(name));
        AddBlocks(body, n.Blocks, 0);

        body.Children.Add(new Border { Height = 1, Background = Ui.Line, Margin = new(0, 14, 0, 4) });
        if (n.IsNew) body.Children.Add(Ui.T("這則是在電腦新增的，手機收到後才能再加內容。", 12, Ui.Dim, wrap: true));
        else
        {
            body.Children.Add(append);
            body.Children.Add(Ui.Row(Ui.Grey("加到最後", add), Ui.T("原本的內容要在手機改", 11.5, Ui.Dim)));
        }
        body.Margin = new(28, 24, 28, 50);
        body.MaxWidth = 820;
        Content = body;
    }

    Control Photo(string name) => new Border { CornerRadius = new(10), ClipToBounds = true, MaxHeight = 520, HorizontalAlignment = HorizontalAlignment.Left, Child = Ui.Photo(M, name, false, click: () => win.ShowPhoto(name)) };

    static IBrush? Color(Block b) => b.ColorKey is { Length: > 0 } k ? Ui.Tint(k) : null;
    Control Words(Block b, double size = 15, bool bold = false)
    {
        var t = Ui.Sel(b.Text, size, Color(b), bold || b.Bold == true);
        if (b.Highlight != true) return t;
        return new Border { Background = Ui.Tint(b.ColorKey ?? "yellow", 0.22), CornerRadius = new(5), Padding = new(6, 1), HorizontalAlignment = HorizontalAlignment.Left, Child = t };
    }

    void AddBlocks(StackPanel to, List<Block> blocks, int depth)
    {
        foreach (var b in blocks) if (Make(b, depth) is { } c) to.Children.Add(c);
    }

    Control? Make(Block b, int depth)
    {
        static Control Dot(Control mark, Control words) { mark.VerticalAlignment = VerticalAlignment.Top; return Ui.Row(mark, words); }
        switch (b.Type)
        {
            case "h1": return Words(b, 22, true).With(c => c.Margin = new(0, 10, 0, 0));
            case "h2": return Words(b, 18, true).With(c => c.Margin = new(0, 8, 0, 0));
            case "text": return b.Text == "" ? new Border { Height = 6 } : Words(b);
            case "bullet": return Dot(Ui.T("•", 15, Ui.Dim).With(t => t.Margin = new(6, 2, 0, 0)), Words(b));
            case "todo":
                var price = b.Price is { } pr ? $"${pr:N0}" + (b.Qty > 1 ? $" ×{b.Qty}" : "") : "";
                return Ui.Row(Ui.Check(b.Checked, null, Ui.Green, "勾選要在手機上").With(c => { c.Opacity = 1; c.VerticalAlignment = VerticalAlignment.Top; c.Margin = new(0, 2, 0, 0); }), Words(b).With(w => w.Opacity = b.Checked ? 0.55 : 1), Ui.T(price, 13, Ui.Dim));
            case "gear":
                var g = b.Gear ?? new();
                var state = g.Status switch { "packed" => "已裝箱", "back" => "已帶回", _ => "要帶" };
                var own = g.Ownership switch { "borrow" => "借" + (g.Lender == "" ? "" : "自 " + g.Lender), "rent" => "租" + (g.Lender == "" ? "" : "自 " + g.Lender), "buy" => "要買", _ => "" };
                return Ui.Box(Ui.Row(Ui.Icon(M, b.Icon ?? "emoji:movie_camera", 18), Words(b, 14), Ui.H(6, own == "" ? null : Ui.T(own, 12, Ui.Dim), Ui.Tag(state, g.Status == "need" ? null : Ui.C("#1f3a2a"), g.Status == "need" ? null : Ui.C("#9be8b5")))), pad: new(12, 7));
            case "toggle":
                return new Expander { IsExpanded = true, HorizontalAlignment = HorizontalAlignment.Stretch, Header = Ui.T(b.Text, 14, bold: true), Content = Ui.Sel(b.Body, 14) };
            case "aiSummary":
                var ai = Ui.V(8, Ui.T(b.Text == "" ? "AI 整理" : b.Text, 13, Ui.C("#a8d4ff"), true), Ui.Sel(b.Body, 14));
                AddBlocks(ai, b.Children, depth + 1);
                return Ui.Box(ai, Ui.C("#16283a"));
            case "callout": return Ui.Box(Words(b), Ui.Tint(b.ColorKey ?? "orange", 0.16), pad: new(14, 10));
            case "divider": return new Border { Height = 1, Background = Ui.C("#3a3a3a"), Margin = new(0, 6) };
            case "table": return Table(b.Rows);
            case "link":
                return Ui.CardBtn(Ui.V(2, Ui.T(b.Text == "" ? b.Url ?? "" : b.Text, 14, Ui.C("#8ab4ff")), b.Text == "" ? null : Ui.T(b.Url ?? "", 11.5, Ui.Dim)), () => Ui.OpenUrl(b.Url), pad: new(14, 10), radius: 10);
            case "subpage":
                var sub = new StackPanel { Spacing = 10, Margin = new(4) };
                if (depth < 6) AddBlocks(sub, b.Children, depth + 1);
                return new Expander { HorizontalAlignment = HorizontalAlignment.Stretch, Header = Ui.H(8, Ui.Icon(M, b.Icon ?? "emoji:bookmark_tabs"), Ui.T(b.Text == "" ? "子頁面" : b.Text, 14, bold: true)), Content = sub };
            case "noteRef":
                if (M.View.Note(b.RefID) is not { } r) return Ui.Box(Ui.T("引用的筆記已經不在了", 13, Ui.Dim));
                return Ui.CardBtn(Ui.V(4, Ui.H(6, Ui.T("引用", 11, Ui.Dim), Ui.T(r.Headline, 14, bold: true)), Ui.T(NotesPage.Preview(r), 12, Ui.Soft, wrap: true).With(t => t.MaxLines = 4)), () => win.OpenNote(r.Id));
            case "image":
                return Ui.V(6, b.Photo is null ? null : Photo(b.Photo), b.Text == "" ? null : Ui.Sel(b.Text, 13, Ui.Soft));
            case "icon": return Ui.Icon(M, b.Icon, b.IconSize switch { 0 => 32, 2 => 96, _ => 60 }).With(i => i.HorizontalAlignment = HorizontalAlignment.Left);
            case "cameraPlan":
                if (b.Plan is not { } plan) return null;
                return Ui.V(6, b.Text == "" ? null : Ui.T(b.Text, 13, Ui.Soft), Plan(plan, 4 / 3.0, 620, b.Text == "" ? "機位圖" : b.Text));
            case "storyboard": return Story(b.Frames ?? []);
            case "audio":
                return Ui.Box(Ui.Row(Ui.Icon(M, "emoji:microphone", 20), Ui.T((b.Text == "" ? "錄音" : b.Text) + (b.Duration is { } s ? $"（{(int)s / 60}:{(int)s % 60:00}）" : ""), 14), Ui.T("錄音只能在手機聽", 12, Ui.Dim)));
            // 劇本格式
            case "scene": return Words(b, 15, true).With(c => c.Margin = new(0, 14, 0, 0));
            case "action": return Words(b);
            case "character": return Words(b, 15, true).With(c => { c.HorizontalAlignment = HorizontalAlignment.Center; c.Margin = new(0, 6, 0, 0); });
            case "dialogue": return Words(b).With(c => { c.HorizontalAlignment = HorizontalAlignment.Center; c.MaxWidth = 380; });
            case "transition": return Words(b, 14, true).With(c => c.HorizontalAlignment = HorizontalAlignment.Right);
            default: return b.Text != "" ? Words(b) : Ui.Box(Ui.T("這一段的格式電腦版還看不懂，請在手機看", 12, Ui.Dim), pad: new(12, 8));
        }
    }

    Control Plan(CameraPlan plan, double aspect, double width, string title) =>
        Ui.Btn(new PlanCanvas(M, plan, aspect) { MaxWidth = width }, () => win.Show(new PlanCanvas(M, plan, aspect) { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center }, title), Brushes.Transparent, pad: new(0), radius: 12, tip: "點一下放大")
            .With(b => { b.HorizontalAlignment = HorizontalAlignment.Left; b.HorizontalContentAlignment = HorizontalAlignment.Stretch; });

    Control Story(List<StoryFrame> frames)
    {
        var w = new WrapPanel { ItemSpacing = 12, LineSpacing = 12 };
        for (var i = 0; i < frames.Count; i++)
        {
            var f = frames[i];
            var title = $"分鏡 {i + 1}" + (f.Shot == "" ? "" : "　" + f.Shot);
            w.Children.Add(Ui.V(5, Plan(f.Plan, 16 / 9.0, 205, title), Ui.T(title, 12, bold: true), f.Caption == "" ? null : Ui.Sel(f.Caption, 12.5, Ui.Soft)).With(p => p.Width = 205));
        }
        return w;
    }

    static Control Table(List<List<string>> rows)
    {
        var n = rows.Count == 0 ? 0 : rows.Max(r => r.Count);
        if (n == 0) return new Border();
        var g = new Grid { ColumnDefinitions = new(string.Join(",", Enumerable.Repeat("Auto", n))), RowDefinitions = new(string.Join(",", Enumerable.Repeat("Auto", rows.Count))) };
        for (var r = 0; r < rows.Count; r++)
            for (var c = 0; c < n; c++)
            {
                var cell = new Border { BorderBrush = Ui.C("#3a3a3a"), BorderThickness = new(c == 0 ? 1 : 0, r == 0 ? 1 : 0, 1, 1), Padding = new(10, 6), MinWidth = 70, MaxWidth = 280, Background = r == 0 ? Ui.C("#2f2f2f") : null, Child = Ui.Sel(c < rows[r].Count ? rows[r][c] : "", 13, bold: r == 0) };
                Grid.SetRow(cell, r); Grid.SetColumn(cell, c);
                g.Children.Add(cell);
            }
        return new ScrollViewer { HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Auto, VerticalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled, Content = g, HorizontalAlignment = HorizontalAlignment.Left };
    }
}
