using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Goldfish.Core;

namespace Goldfish.Pages;

sealed class TodayPage : Page
{
    readonly TextBox input = Ui.Field("想到什麼就打，有日期會變待辦，沒有就存成筆記（Enter 存）", size: 15);
    readonly TextBlock hint = Ui.T("", 12, Ui.Dim);
    readonly StackPanel main = new() { Spacing = 8 };
    readonly StackPanel side = new() { Spacing = 12 };
    readonly TextBlock title = Ui.T("", 32, bold: true), weekday = Ui.T("", 13, Ui.Dim);
    bool allOverdue;

    public TodayPage(MainWindow win) : base(win)
    {
        input.KeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter || string.IsNullOrWhiteSpace(input.Text)) return;
            var todo = IsTodo(input.Text);
            if (todo) M.AddTodo(input.Text); else M.AddNote(input.Text);
            input.Text = "";
            hint.Text = todo ? "已新增待辦" : "已存成筆記";
        };
        win.KeepDraft(input, () => "today");
        input.Text = win.Model.Store.Drafts.GetValueOrDefault("today");
        input.TextChanged += (_, _) => Hint();
        Hint();
        var left = Ui.Scroll(Ui.V(16, Ui.V(0, weekday, title), Ui.V(6, input, hint), main).With(p => p.Margin = new(36, 26, 36, 30)));
        var right = new Border { Width = 330, BorderBrush = Ui.Line, BorderThickness = new(1, 0, 0, 0), Child = Ui.Scroll(side.With(s => s.Margin = new(20, 28, 20, 30))) };
        DockPanel.SetDock(right, Dock.Right);
        Content = new DockPanel { Children = { right, left } };
    }

    static bool IsTodo(string text) { var p = TodoInput.Parse(text, Clock.Now); return p.Date is not null || p.ListName is not null || p.Flagged; }
    void Hint()
    {
        if (string.IsNullOrWhiteSpace(input.Text)) { hint.Text = "例：週五前交統計報告　每週一 9點交週報 #學校 !"; return; }
        var p = TodoInput.Parse(input.Text, Clock.Now);
        hint.Text = IsTodo(input.Text) ? "→ 待辦" + (p.Date is { } d ? "　" + Agenda.DueText(d, p.HasTime, Clock.Today) : "") + (p.Repeat != "none" ? "　" + TodoInput.RepeatLabel(p.Repeat) : "") + (p.ListName is { } l ? "　清單：" + l : "") : "→ 筆記（手機會自動分到抽屜）";
    }

    public override void Render()
    {
        var today = Clock.Today;
        title.Text = $"{today.Month} 月 {today.Day} 日";
        weekday.Text = Ui.Weekday(today);
        main.Children.Clear();
        main.Children.Add(Week(today));

        var late = Agenda.Overdue(Data, today);
        if (late.Count > 0)
        {
            main.Children.Add(Head("逾期", late.Count));
            foreach (var i in late.Take(allOverdue ? int.MaxValue : 3)) main.Children.Add(Ui.AgendaRow(M, i, Win.Open, true));
            if (late.Count > 3) main.Children.Add(Ui.Btn(allOverdue ? "收起" : $"還有 {late.Count - 3} 個", () => { allOverdue = !allOverdue; Render(); }).With(b => b.HorizontalAlignment = HorizontalAlignment.Left));
        }
        var now = Agenda.Between(Data, today, today.AddDays(1))[today].ToList();
        main.Children.Add(Head("今天的事", now.Count(i => !i.Done)));
        foreach (var i in now) main.Children.Add(Ui.AgendaRow(M, i, Win.Open, false));
        if (now.Count == 0) main.Children.Add(Ui.Box(Ui.T(Data.Notes.Count + Data.Todos.Count == 0 ? "還沒有資料。先在手機打開「電腦版同步」。" : "今天沒有排事情", 13, Ui.Dim)));
        var soon = Agenda.Between(Data, today.AddDays(1), today.AddDays(8)).SelectMany(g => g).Where(i => !i.Done).ToList();
        if (soon.Count > 0)
        {
            main.Children.Add(Head("接下來 7 天", soon.Count));
            foreach (var i in soon.OrderBy(i => i.Date).Take(8)) main.Children.Add(Ui.AgendaRow(M, i, Win.Open, true));
        }

        side.Children.Clear();
        side.Children.Add(Ui.T("進行中的專案", 17, bold: true));
        var projects = Data.Projects.Where(p => !p.Finished).OrderBy(p => p.End ?? DateTime.MaxValue).ToList();
        foreach (var p in projects.Take(6)) side.Children.Add(ProjectsPage.CardFor(M, p, () => Win.OpenProject(p.Id)));
        if (projects.Count == 0) side.Children.Add(Ui.T("沒有進行中的專案", 13, Ui.Dim));
        // 每天固定翻出同一則舊的技巧／靈感
        var old = Data.Notes.Where(n => !n.Archived && !n.IsNew && Clock.Wall(n.CreatedAt) < today.AddDays(-7) && Data.Drawer(n.DrawerID)?.Name is "技巧" or "靈感").OrderBy(n => n.Id).ToList();
        if (old.Count > 0)
        {
            var n = old[(int)(today.Ticks / TimeSpan.TicksPerDay % old.Count)];
            var d = Data.Drawer(n.DrawerID)!;
            side.Children.Add(Ui.T("今天翻到一則", 17, bold: true).With(t => t.Margin = new(0, 8, 0, 0)));
            side.Children.Add(Ui.CardBtn(Ui.V(6, Ui.H(6, Ui.Icon(M, d.Icon, 16), Ui.T(d.Name, 11.5, Ui.Soft)), Ui.T(n.Headline, 15, bold: true, wrap: true), Ui.T(NotesPage.Preview(n), 12, Ui.Soft, wrap: true).With(t => t.MaxLines = 3)),
                () => Win.OpenNote(n.Id), Ui.C("#10354a")));
        }
    }

    static Control Head(string text, int n) => Ui.H(8, Ui.T(text, 17, bold: true), Ui.T(n > 0 ? n.ToString() : "", 13, Ui.Dim)).With(h => h.Margin = new(0, 12, 0, 2));

    Control Week(DateTime today)
    {
        var start = Agenda.WeekStart(today);
        var items = Agenda.Between(Data, start, start.AddDays(7));
        var g = new Grid { ColumnDefinitions = new("*,*,*,*,*,*,*"), ColumnSpacing = 8 };
        for (var i = 0; i < 7; i++)
        {
            var d = start.AddDays(i);
            var n = items[d].Count(x => !x.Done);
            var bars = Ui.H(3).With(b => b.HorizontalAlignment = HorizontalAlignment.Center);
            for (var k = 0; k < 3; k++) bars.Children.Add(new Border { Width = 10, Height = 4, CornerRadius = new(2), Background = k < n ? Ui.Accent : Ui.C("#444444") });
            var box = Ui.CardBtn(Ui.V(3, Ui.T("一二三四五六日"[i].ToString(), 11, Ui.Soft).With(Center), Ui.T(d.Day.ToString(), 20, bold: true).With(Center), bars), () => { Win.PageOf<CalendarPage>("calendar").Select(d); Win.Go("calendar"); }, d == today ? Ui.AccentSoft : Ui.C("#292929"), new(0, 10, 0, 9), 10);
            if (d == today) { box.BorderBrush = Ui.Accent; box.BorderThickness = new(1.5); }
            Grid.SetColumn(box, i);
            g.Children.Add(box);
        }
        return g;
        static void Center(TextBlock t) => t.HorizontalAlignment = HorizontalAlignment.Center;
    }
}
