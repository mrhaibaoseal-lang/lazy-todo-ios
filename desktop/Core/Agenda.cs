namespace Goldfish.Core;

/// <summary>某天有哪些事，規則和手機的 Shared/DayAgenda.swift 一樣。</summary>
public static class Agenda
{
    public enum Kind { Todo, Milestone, Deadline }
    public sealed record Item(Kind Kind, string Title, string? ColorKey, bool Done, DateTime Date, bool HasTime, string? Subtitle, Todo? Todo, Milestone? Milestone, Project? Project);

    public static int IsoWeekday(DateTime d) => d.DayOfWeek == DayOfWeek.Sunday ? 7 : (int)d.DayOfWeek;
    public static DateTime WeekStart(DateTime d) => d.Date.AddDays(1 - IsoWeekday(d));
    public static List<DateTime> MonthGrid(DateTime d)
    {
        var first = new DateTime(d.Year, d.Month, 1);
        var end = WeekStart(first.AddMonths(1).AddDays(-1)).AddDays(7);
        var days = new List<DateTime>();
        for (var x = WeekStart(first); x < end; x = x.AddDays(1)) days.Add(x);
        return days;
    }

    static Item Of(View v, Todo t) => new(Kind.Todo, t.Title, v.List(t.ListID)?.ColorKey, t.IsDone, t.Due!.Value, t.HasTime, v.List(t.ListID)?.Name, t, null, null);
    static Item Of(Project p, Milestone m) => new(Kind.Milestone, m.Title, p.ColorKey, m.Done, m.Day, m.HasTime, p.Name, null, m, p);

    public static ILookup<DateTime, Item> Between(View v, DateTime from, DateTime to)
    {
        var items = v.Todos.Where(t => t.ShowInCalendar && t.Due is not null).Select(t => Of(v, t)).ToList();
        foreach (var p in v.Projects.Where(p => !p.Finished))
        {
            items.AddRange(p.Milestones.Select(m => Of(p, m)));
            if (p.End is { } e) items.Add(new(Kind.Deadline, $"{p.Name} {p.DeadlineLabel}", p.ColorKey, false, e, false, "期限", null, null, p));
        }
        return items.Where(i => i.Date >= from && i.Date < to)
            .OrderBy(i => i.Done).ThenByDescending(i => i.HasTime).ThenBy(i => i.Date).ToLookup(i => i.Date.Date);
    }

    /// <summary>今天以前還沒完成的待辦和里程碑，過最久的排前面。</summary>
    public static List<Item> Overdue(View v, DateTime today) =>
        [.. v.Todos.Where(t => !t.IsDone && t.Due < today).Select(t => Of(v, t))
            .Concat(v.Projects.Where(p => !p.Finished && p.OverdueMuted != true)
                .SelectMany(p => p.Milestones.Where(m => !m.Done && m.Day < today).Select(m => Of(p, m))))
            .OrderBy(i => i.Date)];

    public static string DayWord(DateTime d, DateTime today) => (d.Date - today.Date).Days switch
    {
        0 => "今天", 1 => "明天", 2 => "後天", -1 => "昨天",
        _ => d.Year == today.Year ? $"{d.Month}/{d.Day}" : $"{d.Year}/{d.Month}/{d.Day}",
    };
    public static string DueText(DateTime d, bool hasTime, DateTime today) => DayWord(d, today) + (hasTime ? d.ToString(" HH:mm") : "");
    public static string Countdown(DateTime d, DateTime today) => (d.Date - today.Date).Days switch
    {
        0 => "今天", < 0 and var n => $"過 {-n} 天", var n => $"{n} 天",
    };
}
