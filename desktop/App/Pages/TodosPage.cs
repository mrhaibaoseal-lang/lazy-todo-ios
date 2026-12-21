using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Goldfish.Core;

namespace Goldfish.Pages;

sealed class TodosPage : Page
{
    readonly TextBox input = Ui.Field("新增待辦（例：明天下午三點 勘景 #拍片）");
    readonly StackPanel filters = new() { Spacing = 1 }, list = new() { Spacing = 8 };
    readonly TextBlock title = Ui.T("", 22, bold: true);
    readonly Border detail = new() { Width = 340, BorderBrush = Ui.Line, BorderThickness = new(1, 0, 0, 0), Background = Ui.Side };
    string filter = "all";
    string? selected, editing;
    int shown = 200;

    public TodosPage(MainWindow win) : base(win)
    {
        input.KeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter || string.IsNullOrWhiteSpace(input.Text)) return;
            // 正在看某個清單就放進那個清單；在「今天」就排今天
            M.AddTodo(input.Text, Data.List(filter)?.Name, day: filter == "today" ? Clock.Today : null);
            input.Text = "";
        };
        win.KeepDraft(input, () => "todo");
        input.Text = win.Model.Store.Drafts.GetValueOrDefault("todo");
        var left = new Border { Width = 190, BorderBrush = Ui.Line, BorderThickness = new(0, 0, 1, 0), Padding = new(8, 20), Child = Ui.Scroll(filters) };
        DockPanel.SetDock(left, Dock.Left);
        DockPanel.SetDock(detail, Dock.Right);
        var top = Ui.V(12, title, input).With(t => { t.Margin = new(24, 22, 24, 12); DockPanel.SetDock(t, Dock.Top); });
        Content = new DockPanel { Children = { left, detail, top, Ui.Scroll(list.With(l => l.Margin = new(24, 0, 24, 30))) } };
    }

    public void Select(string id)
    {
        selected = id;
        if (Data.Todos.FirstOrDefault(t => t.Id == id) is { } t && !In(t)) filter = t.IsDone ? "done" : "all";
    }

    bool In(Todo t) => filter switch
    {
        "all" => !t.IsDone, "today" => !t.IsDone && t.Due < Clock.Today.AddDays(1), "flag" => !t.IsDone && t.IsFlagged, "done" => t.IsDone, _ => !t.IsDone && t.ListID == filter,
    };

    public override void Render()
    {
        if (filter.Length > 5 && Data.List(filter) is null) filter = "all";
        filters.Children.Clear();
        void Add(string key, string name, string icon, int n)
        {
            var b = Ui.Btn(Ui.Row(Ui.Icon(M, icon), Ui.T(name, 13), Ui.T(n > 0 ? n.ToString() : "", 12, Ui.Dim)), () => { filter = key; shown = 200; Render(); }, pad: new(10, 7), radius: 6);
            b.HorizontalAlignment = HorizontalAlignment.Stretch; b.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            if (filter == key) { b.Classes.Add("on"); title.Text = name; }
            filters.Children.Add(b);
        }
        var today = Clock.Today;
        var open = Data.Todos.Where(t => !t.IsDone).ToList();
        Add("all", "全部", "emoji:clipboard", open.Count);
        Add("today", "今天", "emoji:star", open.Count(t => t.Due < today.AddDays(1)));
        Add("flag", "重要", "emoji:fire", open.Count(t => t.IsFlagged));
        Add("done", "已完成", "emoji:trophy", 0);
        filters.Children.Add(Ui.T("清單", 11, Ui.Dim).With(t => t.Margin = new(10, 14, 0, 4)));
        foreach (var l in Data.Lists) Add(l.Id, l.Name, l.Icon, open.Count(t => t.ListID == l.Id));

        list.Children.Clear();
        var items = Data.Todos.Where(In).ToList();
        if (filter == "done") Group("", items.OrderByDescending(t => t.DoneAt));
        else
        {
            var dated = items.Where(t => t.Due is not null).OrderBy(t => t.Due).ThenByDescending(t => t.IsFlagged).ToList();
            Group("逾期", dated.Where(t => t.Due < today));
            Group("今天", dated.Where(t => t.Due >= today && t.Due < today.AddDays(1)));
            Group("之後", dated.Where(t => t.Due >= today.AddDays(1)));
            Group("沒有日期", items.Where(t => t.Due is null).OrderByDescending(t => t.IsFlagged).ThenBy(t => t.SortIndex).ThenByDescending(t => t.CreatedAt));
        }
        if (items.Count == 0) list.Children.Add(Ui.Box(Ui.T("這裡沒有待辦", 13, Ui.Dim)));
        RenderDetail();
    }

    void Group(string name, IEnumerable<Todo> todos)
    {
        var all = todos.ToList();
        if (all.Count == 0) return;
        if (name != "") list.Children.Add(Ui.T(name, 13, name == "逾期" ? Ui.Red : Ui.Soft, true).With(t => t.Margin = new(0, 8, 0, 0)));
        foreach (var t in all.Take(shown)) list.Children.Add(RowFor(t));
        if (all.Count > shown) list.Children.Add(Ui.Btn($"再多顯示（還有 {all.Count - shown} 個）", () => { shown += 300; Render(); }));
    }

    Control RowFor(Todo t)
    {
        var today = Clock.Today;
        var l = Data.List(t.ListID);
        var name = Ui.T(t.Title, 14, t.IsDone ? Ui.Dim : Ui.Text);
        if (t.IsDone) name.TextDecorations = TextDecorations.Strikethrough;
        var meta = string.Join("　", new[] { l?.Name, Data.Project(t.ProjectID)?.Name, TodoInput.RepeatLabel(t.RepeatRule), t.Subtasks.Count > 0 ? $"{t.Subtasks.Count(s => s.Done)}/{t.Subtasks.Count}" : null, t.Notes != "" ? "有備註" : null }.Where(s => !string.IsNullOrEmpty(s)));
        var due = t.Due is { } d ? Ui.T(Agenda.DueText(d, t.HasTime, today), 12, !t.IsDone && d < today ? Ui.Red : Ui.Dim) : null;
        var b = Ui.CardBtn(Ui.Row(Ui.Check(t.IsDone, t.IsNew ? null : () => M.SetDone(t, !t.IsDone), l is null ? Ui.Accent : Ui.Tint(l.ColorKey), t.IsNew ? "手機收到後就能打勾" : null),
                Ui.V(2, name, meta == "" ? null : Ui.T(meta, 11.5, Ui.Dim)), Ui.H(8, Ui.PendingTag(t.Pending), t.IsFlagged ? Ui.T("!", 15, Ui.Red, true) : null, due)),
            () => { selected = t.Id; Render(); }, selected == t.Id ? Ui.C("#33302a") : null, new(8, 7, 14, 7), 10);
        return b;
    }

    void RenderDetail()
    {
        var t = Data.Todos.FirstOrDefault(x => x.Id == selected);
        detail.IsVisible = t is not null;
        if (t is null) { editing = null; detail.Child = null; return; }
        // 同一件正在編輯就不重建，不然同步一下就把打到一半的字洗掉
        var version = $"{t.Id}|{t.Title}|{t.DueDate}|{t.ListID}|{t.Notes}|{t.IsFlagged}|{t.IsNew}|{t.Pending}";
        if (editing == version) return;
        if (editing?.StartsWith(t.Id) == true && detail.IsKeyboardFocusWithin) return;
        editing = version;

        var name = Ui.Field("標題", true, 15);
        name.AcceptsReturn = false; name.MaxLength = Model.TitleMax; name.Text = t.Title;
        var due = Ui.Field("沒有日期（可以打「週五下午3點」）");
        due.Text = t.Due is { } d ? d.ToString(t.HasTime ? "yyyy/M/d HH:mm" : "yyyy/M/d") : "";
        var dueHint = Ui.T("", 12, Ui.Dim);
        (string? Api, string Hint) ReadDue()
        {
            if (string.IsNullOrWhiteSpace(due.Text)) return ("", "沒有日期");
            return DateParser.Parse(due.Text, Clock.Now) is { } p ? (Clock.Api(p.Date, p.HasTime), $"{p.Date:yyyy/M/d} {Ui.Weekday(p.Date)}" + (p.HasTime ? $" {p.Date:HH:mm}" : "")) : (null, "看不懂這個日期，不會改");
        }
        due.TextChanged += (_, _) => dueHint.Text = ReadDue().Hint;
        dueHint.Text = ReadDue().Hint;
        var quick = new WrapPanel { ItemSpacing = 6, LineSpacing = 6 };
        foreach (var (label, value) in new[] { ("今天", "今天"), ("明天", "明天"), ("下週一", "下週一"), ("拿掉", "") })
            quick.Children.Add(Ui.Chip(Ui.T(label, 12), false, () => due.Text = value));
        var lists = new ComboBox { HorizontalAlignment = HorizontalAlignment.Stretch, ItemsSource = new[] { "（沒有清單）" }.Concat(Data.Lists.Select(l => l.Name)).ToList() };
        lists.SelectedItem = Data.List(t.ListID)?.Name ?? "（沒有清單）";
        var notes = Ui.Field("備註", true, 13);
        notes.MinHeight = 110; notes.MaxHeight = 300; notes.Text = t.Notes;
        var flag = new CheckBox { Content = "重要", IsChecked = t.IsFlagged };
        var save = Ui.Primary("儲存", () =>
        {
            M.EditTodo(t, name.Text, ReadDue().Api, lists.SelectedIndex <= 0 ? "" : (string)lists.SelectedItem!, notes.Text ?? "", flag.IsChecked);
            Render();
        });
        foreach (var c in new Control[] { name, due, lists, notes, flag }) c.IsEnabled = !t.IsNew;
        save.IsEnabled = quick.IsEnabled = !t.IsNew;

        var p = Ui.V(10, Ui.Row(null, Ui.T("待辦內容", 15, bold: true), Ui.Btn("✕", () => { selected = null; Render(); }, tip: "關閉")),
            Ui.PendingTag(t.Pending), t.IsNew ? Ui.T("手機打開收到之後，才能在這裡修改。", 12, Ui.Dim, wrap: true) : null,
            name, Ui.T("日期", 12, Ui.Dim), due, dueHint, quick, Ui.T("清單", 12, Ui.Dim), lists, Ui.T("備註", 12, Ui.Dim), notes, flag, save.With(b => b.HorizontalAlignment = HorizontalAlignment.Left));
        if (TodoInput.RepeatLabel(t.RepeatRule) is { Length: > 0 } r) p.Children.Add(Ui.T("重複：" + r, 12, Ui.Dim));
        if (Data.Project(t.ProjectID) is { } pr) p.Children.Add(Ui.Grey("專案：" + pr.Name, () => Win.OpenProject(pr.Id)));
        if (Data.Note(t.SourceNoteID) is { } n) p.Children.Add(Ui.Grey("來自筆記：" + n.Headline, () => Win.OpenNote(n.Id)));
        if (t.Subtasks.Count > 0)
        {
            p.Children.Add(Ui.T("子項目（在手機上打勾）", 12, Ui.Dim));
            foreach (var s in t.Subtasks) p.Children.Add(Ui.T((s.Done ? "✓ " : "○ ") + s.Title, 13, s.Done ? Ui.Dim : Ui.Text, wrap: true));
        }
        detail.Child = Ui.Scroll(p.With(x => x.Margin = new(18, 20)));
    }
}
