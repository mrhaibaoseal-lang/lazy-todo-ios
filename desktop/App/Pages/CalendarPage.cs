using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Goldfish.Core;

namespace Goldfish.Pages;

sealed class CalendarPage : Page
{
    readonly Border grid = new();
    readonly StackPanel side = new() { Spacing = 8 };
    readonly TextBlock month = Ui.T("", 24, bold: true), dayTitle = Ui.T("", 18, bold: true);
    readonly TextBox input = Ui.Field("在這天新增待辦");
    DateTime shown = Clock.Today, day = Clock.Today;

    public CalendarPage(MainWindow win) : base(win)
    {
        input.KeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter || string.IsNullOrWhiteSpace(input.Text)) return;
            M.AddTodo(input.Text, day: day);
            input.Text = "";
        };
        var bar = Ui.Row(null, month, Ui.H(6, Ui.Grey("‹", () => Move(-1)), Ui.Grey("今天", () => { Select(Clock.Today); Render(); }), Ui.Grey("›", () => Move(1))))
            .With(b => { b.Margin = new(28, 22, 28, 12); DockPanel.SetDock(b, Dock.Top); });
        var right = new Border { Width = 340, BorderBrush = Ui.Line, BorderThickness = new(1, 0, 0, 0), Background = Ui.Side, Child = Ui.Scroll(Ui.V(12, dayTitle, input, side).With(p => p.Margin = new(18, 24))) };
        DockPanel.SetDock(right, Dock.Right);
        SizeChanged += (_, e) => right.Width = Math.Clamp(e.NewSize.Width * 0.3, 220, 340);
        Content = new DockPanel { Children = { right, bar, grid.With(g => g.Padding = new(28, 0, 28, 24)) } };
    }

    void Move(int n) { shown = new DateTime(shown.Year, shown.Month, 1).AddMonths(n); Render(); }
    public void Select(DateTime d) { day = shown = d.Date; }

    public override void Render()
    {
        month.Text = $"{shown.Year} 年 {shown.Month} 月";
        var days = Agenda.MonthGrid(shown);
        var items = Agenda.Between(Data, days[0], days[^1].AddDays(1));
        var g = new Grid { ColumnDefinitions = new("*,*,*,*,*,*,*"), RowDefinitions = new("26," + string.Join(",", Enumerable.Repeat("*", days.Count / 7))), ColumnSpacing = 6, RowSpacing = 6 };
        for (var i = 0; i < 7; i++) { var h = Ui.T("一二三四五六日"[i].ToString(), 12, Ui.Dim).With(t => t.HorizontalAlignment = HorizontalAlignment.Center); Grid.SetColumn(h, i); g.Children.Add(h); }
        for (var i = 0; i < days.Count; i++)
        {
            var d = days[i];
            var cell = Cell(d, [.. items[d]]);
            Grid.SetColumn(cell, i % 7); Grid.SetRow(cell, i / 7 + 1);
            g.Children.Add(cell);
        }
        grid.Child = g;

        dayTitle.Text = $"{day.Month} 月 {day.Day} 日　{Ui.Weekday(day)}";
        side.Children.Clear();
        var list = Agenda.Between(Data, day, day.AddDays(1))[day].ToList();
        foreach (var i in list) side.Children.Add(Ui.AgendaRow(M, i, Win.Open, false));
        if (list.Count == 0) side.Children.Add(Ui.T("這天沒有事情", 13, Ui.Dim));
    }

    Control Cell(DateTime d, List<Agenda.Item> items)
    {
        var today = d == Clock.Today;
        var number = new Border { Background = today ? Ui.Accent : Brushes.Transparent, CornerRadius = new(99), MinWidth = 24, Height = 22, HorizontalAlignment = HorizontalAlignment.Left, Child = Ui.T(d.Day.ToString(), 12.5, today ? Ui.C("#111111") : d.Month == shown.Month ? Ui.Text : Ui.C("#6b6b6b"), today).With(t => t.HorizontalAlignment = HorizontalAlignment.Center) };
        var rows = new CellRows(items);
        var dock = new DockPanel { Children = { number.With(n => DockPanel.SetDock(n, Dock.Top)), rows } };
        var b = Ui.CardBtn(dock, () => { day = d; if (d.Month != shown.Month) shown = d; Render(); input.Focus(); }, d == day ? Ui.C("#35322c") : Ui.C(d.Month == shown.Month ? "#282828" : "#232323"), new(6, 5), 8);
        b.VerticalAlignment = VerticalAlignment.Stretch;
        b.VerticalContentAlignment = VerticalAlignment.Stretch;
        if (d == day) { b.BorderBrush = Ui.Accent; b.BorderThickness = new(1); }
        return b;
    }

    /// <summary>格子有多高就放幾行，放不下的寫「還有 N 件」。</summary>
    sealed class CellRows : Panel
    {
        const double RowH = 19;
        readonly List<Control> rows = [];
        readonly TextBlock more = Ui.T("", 11, Ui.Dim);
        public CellRows(List<Agenda.Item> items)
        {
            ClipToBounds = true;
            foreach (var i in items)
            {
                var t = Ui.T((i.HasTime ? i.Date.ToString("HH:mm ") : "") + i.Title, 11.5, i.Done ? Ui.Dim : Ui.Text);
                if (i.Done) t.TextDecorations = TextDecorations.Strikethrough;
                var dot = new Border { Width = 3, CornerRadius = new(2), Background = i.ColorKey is null ? Ui.Accent : Ui.Tint(i.ColorKey), Opacity = i.Done ? 0.4 : 1, Margin = new(0, 2) };
                rows.Add(Ui.Row(dot, t, gap: 5));
            }
            Children.AddRange(rows);
            Children.Add(more);
        }
        protected override Size MeasureOverride(Size s)
        {
            foreach (var c in Children) c.Measure(new(s.Width, RowH));
            return new(0, 0);
        }
        protected override Size ArrangeOverride(Size s)
        {
            var fit = (int)((s.Height - 3) / RowH);
            var n = rows.Count <= fit ? rows.Count : Math.Max(0, fit - 1);
            for (var i = 0; i < rows.Count; i++) { rows[i].Arrange(new(0, 3 + i * RowH, s.Width, RowH)); rows[i].Opacity = i < n ? 1 : 0; }
            more.Text = n < rows.Count ? $"還有 {rows.Count - n} 件" : "";
            more.Arrange(new(8, 3 + n * RowH, Math.Max(0, s.Width - 8), RowH));
            return s;
        }
    }
}
