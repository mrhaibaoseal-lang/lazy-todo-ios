using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Goldfish.Core;

namespace Goldfish.Pages;

sealed class ProjectsPage : Page
{
    readonly StackPanel list = new() { Spacing = 10 };
    readonly Border detail = new();
    readonly ScrollViewer scroll;
    string? selected;

    public ProjectsPage(MainWindow win) : base(win)
    {
        scroll = Ui.Scroll(detail);
        var left = new Border { Width = 300, BorderBrush = Ui.Line, BorderThickness = new(0, 0, 1, 0), Child = Ui.Scroll(list.With(l => l.Margin = new(16, 22, 16, 30))) };
        DockPanel.SetDock(left, Dock.Left);
        Content = new DockPanel { Children = { left, scroll } };
    }

    public void Select(string id) { if (selected != id) scroll.Offset = default; selected = id; }

    static IBrush Late(DateTime d) => d.Date < Clock.Today ? Ui.Red : Ui.AccentText;

    public static Control CardFor(Model m, Project p, Action click, bool on = false)
    {
        var next = p.Next;
        var c = Ui.CardBtn(Ui.V(8,
            Ui.Row(Ui.Icon(m, p.Icon, 22), Ui.T(p.Name, 14, bold: true), p.End is { } e && !p.Finished ? Ui.T(Agenda.Countdown(e, Clock.Today), 12, Late(e)) : null),
            p.Milestones.Count == 0 ? null : Bar(p.Progress, p.ColorKey),
            next is null ? null : Ui.T($"下一步：{Agenda.DayWord(next.Day, Clock.Today)} {next.Title}", 12, next.Day < Clock.Today && !p.Finished ? Ui.Red : Ui.Dim)), click);
        if (on) { c.BorderBrush = Ui.Accent; c.BorderThickness = new(1.5); }
        return c;
    }
    static Control Bar(double v, string color) => new Border
    {
        Height = 6, CornerRadius = new(3), Background = Ui.C("#3a3a3a"), ClipToBounds = true,
        Child = new Grid { ColumnDefinitions = new(FormattableString.Invariant($"{v}*,{1 - v}*")), Children = { new Border { CornerRadius = new(3), Background = Ui.Tint(color) } } },
    };

    public override void Render()
    {
        var open = Data.Projects.Where(p => !p.Finished).OrderBy(p => p.End ?? DateTime.MaxValue).ToList();
        var done = Data.Projects.Where(p => p.Finished).OrderByDescending(p => p.CreatedAt).ToList();
        if (Data.Project(selected) is null) selected = open.FirstOrDefault()?.Id ?? done.FirstOrDefault()?.Id;
        list.Children.Clear();
        list.Children.Add(Ui.T("專案", 22, bold: true));
        foreach (var p in open) list.Children.Add(CardFor(M, p, () => { Select(p.Id); Render(); }, p.Id == selected));
        if (done.Count > 0) list.Children.Add(Ui.T("已完成", 12, Ui.Dim).With(t => t.Margin = new(0, 10, 0, 0)));
        foreach (var p in done) list.Children.Add(CardFor(M, p, () => { Select(p.Id); Render(); }, p.Id == selected).With(c => c.Opacity = 0.7));
        if (open.Count + done.Count == 0) list.Children.Add(Ui.T("還沒有專案，先在手機建立", 13, Ui.Dim));
        detail.Child = Data.Project(selected) is { } x ? Detail(x) : null;
    }

    Control Detail(Project p)
    {
        var today = Clock.Today;
        var body = new StackPanel { Spacing = 14, Margin = new(30, 26, 30, 40), MaxWidth = 1100, HorizontalAlignment = HorizontalAlignment.Stretch };
        body.Children.Add(Ui.Row(Ui.Icon(M, p.Icon, 40), Ui.T(p.Name, 28, bold: true), p.Finished ? Ui.Tag("已完成", Ui.C("#1f3a2a"), Ui.C("#9be8b5")) : null));

        // 倒數：還沒到的重要日期優先，再來是期限
        var days = new WrapPanel { ItemSpacing = 12, LineSpacing = 12 };
        void Count(string label, DateTime? d)
        {
            if (d is not { } x) return;
            days.Children.Add(Ui.Box(Ui.V(1, Ui.T(label, 12, Ui.AccentText), Ui.T(Agenda.Countdown(x, today), 26, x < today && !p.Finished ? Ui.Red : Ui.Text, true), Ui.T($"{x.Month}/{x.Day} {Ui.Weekday(x)}", 11.5, Ui.C("#e8c99a"))), Ui.AccentSoft, 14, new(18, 12)));
        }
        Count(p.StartLabel, p.Start);
        Count(p.DeadlineLabel, p.End);
        if (p.Milestones.Count > 0)
            days.Children.Add(Ui.Box(Ui.V(1, Ui.T("進度", 12, Ui.Soft), Ui.T($"{p.Progress:P0}".Replace(" ", ""), 26, bold: true), Ui.T($"{p.Milestones.Count(m => m.Done)}/{p.Milestones.Count} 個里程碑", 11.5, Ui.Dim)), radius: 14, pad: new(18, 12)));
        if (days.Children.Count > 0) body.Children.Add(days);

        if (p.Milestones.Count > 0)
        {
            body.Children.Add(Ui.T("時間軸", 17, bold: true).With(t => t.Margin = new(0, 8, 0, 0)));
            var line = new StackPanel();
            var next = p.Next;
            foreach (var m in p.Sorted)
            {
                var name = Ui.T(m.Title, 14, m.Done ? Ui.Dim : Ui.Text, m == next);
                if (m.Done) name.TextDecorations = TextDecorations.Strikethrough;
                var late = !m.Done && !p.Finished && m.Day < today;
                var when = Ui.T(Agenda.DueText(m.Day, m.HasTime, today) + (m.Tentative ? "　暫訂" : "") + (late ? $"　過 {(today - m.Day.Date).Days} 天" : ""), 12, late ? Ui.Red : m.Tentative ? Ui.C("#ffd60a") : Ui.Dim);
                var note = Data.Note(m.NoteID) is { } n ? Ui.Btn("看筆記", () => Win.OpenNote(n.Id), pad: new(8, 3)) : null;
                line.Children.Add(Ui.Row(Ui.Check(m.Done, () => M.SetDone(m, !m.Done), Ui.Green), Ui.V(1, name, when), Ui.H(8, Ui.PendingTag(m.Pending), note)).With(r => r.Margin = new(0, 5)));
            }
            body.Children.Add(Ui.Box(line, pad: new(10, 8, 16, 8)));
        }

        var todos = Data.Todos.Where(t => t.ProjectID == p.Id && !t.IsDone).OrderBy(t => t.Due ?? DateTime.MaxValue).ToList();
        if (todos.Count > 0)
        {
            body.Children.Add(Ui.T("待辦", 17, bold: true).With(t => t.Margin = new(0, 8, 0, 0)));
            foreach (var t in todos)
                body.Children.Add(Ui.CardBtn(Ui.Row(Ui.Check(false, t.IsNew ? null : () => M.SetDone(t, true)), Ui.T(t.Title, 14), Ui.H(8, Ui.PendingTag(t.Pending), t.Due is { } d ? Ui.T(Agenda.DueText(d, t.HasTime, today), 12, d < today ? Ui.Red : Ui.Dim) : null)), () => Win.OpenTodo(t.Id), pad: new(8, 7, 14, 7), radius: 10));
        }

        var notes = Data.Notes.Where(n => n.ProjectID == p.Id && !n.Archived).OrderByDescending(n => n.UpdatedAt).ToList();
        body.Children.Add(Ui.T("筆記", 17, bold: true).With(t => t.Margin = new(0, 8, 0, 0)));
        if (notes.Count == 0) body.Children.Add(Ui.T("這個專案還沒有筆記", 13, Ui.Dim));
        var wrap = new WrapPanel { ItemSpacing = 12, LineSpacing = 12 };
        foreach (var n in notes)
        {
            var plan = Block.Flatten(n.Blocks).Select(b => b.Plan ?? b.Frames?.FirstOrDefault(f => !f.Plan.IsEmpty)?.Plan).FirstOrDefault(x => x is { IsEmpty: false });
            Control cover = n.FirstPhoto is { } ph ? Ui.Photo(M, ph, true, 105)
                : plan is not null ? new Border { Height = 105, Background = Ui.C("#1a1a1c"), Child = new PlanCanvas(M, plan, 4 / 3.0) { HorizontalAlignment = HorizontalAlignment.Center } }
                : n.PdfFileName is not null ? new Border { Height = 105, Background = Ui.C("#f4f1ea"), Child = Ui.T($"PDF · {n.PdfPages} 頁", 12, Ui.C("#555555")).With(t => t.HorizontalAlignment = HorizontalAlignment.Center) }
                : new Border { Height = 105, Padding = new(12, 10), Background = Ui.C("#313131"), Child = Ui.T(NotesPage.Preview(n), 11.5, Ui.Soft, wrap: true).With(t => t.VerticalAlignment = VerticalAlignment.Top) };
            wrap.Children.Add(Ui.CardBtn(new StackPanel { Children = { cover, Ui.T(n.Headline, 13).With(t => t.Margin = new(12, 9)) } }, () => Win.OpenNote(n.Id), pad: new(0)).With(b => { b.Width = 190; b.HorizontalAlignment = HorizontalAlignment.Left; }));
        }
        body.Children.Add(wrap);
        return body;
    }
}
