using System.Text.RegularExpressions;

namespace Goldfish.Core;

/// <summary>從中文句子抓日期，規則照手機的 Shared/DateParser.swift，兩邊要一致。</summary>
public static class DateParser
{
    const string PeriodTime = @"(凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|晚間|半夜)\s*(\d{1,2})(?:[點時](?:(\d{1,2})分?|(半))?|:(\d{2}))";
    const string BareHour = @"(?<![\d:第])(\d{1,2})[點時](?:(\d{1,2})分?|(半))?";
    const string Clock24 = @"(?<!\d)(\d{1,2}):(\d{2})(?!\d)";

    public static string NormalizeNumerals(string text) =>
        Regex.Replace(text, @"(?<![週周期拜這那有差第])([零〇一二兩三四五六七八九十]{1,3})(?=[點時分月日號天])",
            m => ChineseNumber(m.Groups[1].Value) is { } n ? n.ToString() : m.Value);

    static int? ChineseNumber(string s)
    {
        static int? Digit(char c) => c switch
        {
            '零' or '〇' => 0, '一' => 1, '二' or '兩' => 2, '三' => 3, '四' => 4, '五' => 5, '六' => 6, '七' => 7, '八' => 8, '九' => 9, _ => null,
        };
        var i = s.IndexOf('十');
        if (i < 0) return s.Length == 1 ? Digit(s[0]) : null;
        string left = s[..i], right = s[(i + 1)..];
        if (left.Length > 1 || right.Length > 1 || right.Contains('十')) return null;
        return (left == "" ? 1 : Digit(left[0])) * 10 + (right == "" ? 0 : Digit(right[0]));
    }

    /// <summary>句子裡有沒有寫「哪一天」（只寫時間不算）。</summary>
    public static DateTime? Day(string raw, DateTime today)
    {
        var text = NormalizeNumerals(raw);
        DateTime? day = null;
        if (text.Contains("大後天")) day = today.AddDays(3);
        else if (text.Contains("後天")) day = today.AddDays(2);
        else if (text.Contains("明天") || text.Contains("明日")) day = today.AddDays(1);
        else if (text.Contains("今天") || text.Contains("今日") || text.Contains("今晚")) day = today;

        Match m;
        if (day is null && (m = Regex.Match(text, @"(\d{1,3})\s*天後")).Success) day = today.AddDays(Int(m, 1));
        if (day is null && (m = Regex.Match(text, "(下*)(?:週|周|星期|禮拜)([一二三四五六日天])")).Success)
        {
            var next = m.Groups[1].Length;
            var target = Agenda.WeekStart(today).AddDays(next * 7 + Weekday(m.Groups[2].Value[0]) - 1);
            day = next == 0 && target < today ? target.AddDays(7) : target;
        }
        if (day is null && (m = Regex.Match(text, @"(?<!\d)(20\d{2})\s*[/.\-年]\s*(\d{1,2})\s*[/.\-月]\s*(\d{1,2})(?!\d)")).Success)
            day = Make(Int(m, 1), Int(m, 2), Int(m, 3));
        if (day is null)
        {
            m = Regex.Match(text, @"(\d{1,2})月(\d{1,2})[日號]?");
            if (!m.Success) m = Regex.Match(text, @"(?<![\d/])(\d{1,2})/(\d{1,2})(?![\d/])");
            if (m.Success)
            {
                day = Make(today.Year, Int(m, 1), Int(m, 2));
                // 過了兩個月以上才當作明年
                if (day is null || day < today.AddDays(-60)) day = Make(today.Year + 1, Int(m, 1), Int(m, 2));
            }
        }

        return day;
    }

    public static (DateTime Date, bool HasTime)? Parse(string raw, DateTime now)
    {
        var text = NormalizeNumerals(raw);
        var today = now.Date;
        var day = Day(raw, today);
        var time = Time(text, bare: day is not null);
        if (day is null)
        {
            if (time is null) return null;
            var t = today + time.Value;
            return (t < now ? t.AddDays(1) : t, true);
        }
        return time is { } x ? (day.Value + x, true) : (day.Value, false);
    }

    public static TimeSpan? ParseTime(string raw) => Time(NormalizeNumerals(raw), bare: true);

    static TimeSpan? Time(string text, bool bare)
    {
        var m = Regex.Match(text, PeriodTime);
        if (m.Success && Int(m, 2) < 24)
        {
            var min = m.Groups[3].Success ? Int(m, 3) : m.Groups[5].Success ? Int(m, 5) : m.Groups[4].Success ? 30 : 0;
            if (min < 60) return new TimeSpan(Adjust(Int(m, 2), m.Groups[1].Value), min, 0);
        }
        m = Regex.Match(text, Clock24);
        if (m.Success && Int(m, 1) < 24 && Int(m, 2) < 60) return new TimeSpan(Int(m, 1), Int(m, 2), 0);
        if (!bare) return null;
        m = Regex.Match(text, BareHour);
        if (!m.Success || Int(m, 1) >= 24) return null;
        var mi = m.Groups[2].Success ? Int(m, 2) : m.Groups[3].Success ? 30 : 0;
        return mi < 60 ? new TimeSpan(Int(m, 1), mi, 0) : null;
    }

    static int Adjust(int h, string period) => period switch
    {
        "下午" or "傍晚" or "晚上" or "晚間" => h < 12 ? h + 12 : h,
        "中午" => h < 11 ? h + 12 : h,
        "凌晨" => h == 12 ? 0 : h,
        "半夜" => h == 12 ? 0 : h < 6 ? h : h < 12 ? h + 12 : h,
        _ => h,
    };

    static int Int(Match m, int g) => int.Parse(m.Groups[g].Value);
    static DateTime? Make(int y, int mo, int d) => mo is >= 1 and <= 12 && d >= 1 && d <= DateTime.DaysInMonth(y, mo) ? new DateTime(y, mo, d) : null;
    /// <summary>1＝週一 … 7＝週日</summary>
    public static int Weekday(char c) => c switch { '一' => 1, '二' => 2, '三' => 3, '四' => 4, '五' => 5, '六' => 6, _ => 7 };
}

/// <summary>「每週一 9點交週報 #學校 !」→ 重複＋時間＋清單＋重要（照手機 Shared/TodoInput.swift）。</summary>
public sealed record TodoInput(string Title, DateTime? Date, bool HasTime, string Repeat, string? ListName, bool Flagged)
{
    public static TodoInput Parse(string raw, DateTime now)
    {
        var text = raw.Trim();
        var flagged = false;
        while (text.EndsWith('!') || text.EndsWith('！')) { flagged = true; text = text[..^1].TrimEnd(); }
        string? list = null;
        var m = Regex.Match(text, @"(?:^|\s)[#＃]([^\s#＃!！]+)");
        if (m.Success) { list = m.Groups[1].Value; text = text.Replace("#" + list, "").Replace("＃" + list, "").Trim(); }

        var (kind, days, monthDay) = RepeatOf(text);
        var parsed = DateParser.Parse(text, now);
        DateTime? date = parsed?.Date;
        var hasTime = parsed?.HasTime ?? false;
        if (kind != "none")
        {
            var time = DateParser.ParseTime(text);
            hasTime = time is not null;
            var at = time ?? TimeSpan.Zero;
            switch (kind)
            {
                case "monthly":
                    var day = monthDay ?? now.Day;
                    var first = new DateTime(now.Year, now.Month, 1);
                    DateTime In(DateTime month) => month.AddDays(Math.Min(day, DateTime.DaysInMonth(month.Year, month.Month)) - 1) + at;
                    date = In(first);
                    if (date < now.Date || (time is not null && date < now)) date = In(first.AddMonths(1));
                    break;
                case "yearly":
                    date ??= now.Date;
                    break;
                default:
                    bool Ok(DateTime d) => kind == "daily" || days.Contains(Agenda.IsoWeekday(d));
                    var x = now.Date;
                    while (!Ok(x)) x = x.AddDays(1);
                    if (time is not null && x + at < now) do x = x.AddDays(1); while (!Ok(x));
                    date = x + at;
                    break;
            }
        }
        var rule = kind == "weekly" ? "weekly:" + string.Join(",", days) : kind;
        return new(text == "" ? raw.Trim() : text, date, hasTime, rule, list, flagged);
    }

    static (string Kind, int[] Days, int? MonthDay) RepeatOf(string text)
    {
        var m = Regex.Match(text, "每(?:週|周|星期|禮拜)([一二三四五六日天]{1,7})");
        if (m.Success) return ("weekly", [.. m.Groups[1].Value.Select(DateParser.Weekday).Distinct().Order()], null);
        if (text.Contains("平日") || text.Contains("每個工作日")) return ("weekly", [1, 2, 3, 4, 5], null);
        if (text.Contains("每天") || text.Contains("每日")) return ("daily", [], null);
        m = Regex.Match(text, @"每月\s*(\d{1,2})\s*[號日]?");
        if (m.Success && int.Parse(m.Groups[1].Value) is >= 1 and <= 31 and var d) return ("monthly", [], d);
        if (text.Contains("每月")) return ("monthly", [], null);
        return text.Contains("每年") ? ("yearly", [], null) : ("none", [], null);
    }

    public static string RepeatLabel(string rule)
    {
        if (!rule.StartsWith("weekly:")) return rule switch { "daily" => "每天", "monthly" => "每月", "yearly" => "每年", _ => "" };
        int[] days = [.. rule[7..].Split(',').Select(s => int.TryParse(s, out var n) ? n : 0).Where(n => n is >= 1 and <= 7)];
        if (days.Length == 0) return "";
        if (days.Length == 7) return "每天";
        return days.SequenceEqual([1, 2, 3, 4, 5]) ? "平日" : "每週" + string.Concat(days.Select(n => "一二三四五六日"[n - 1]));
    }
}
