using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace Goldfish.Core;

// 欄位和手機的 LazyTodo/Backup.swift、Shared/Blocks.swift 相同（格式說明在 docs/desktop-sync.md）。
// 看不懂的欄位直接忽略，少了的欄位用預設值，所以手機加欄位不會讓電腦壞掉。

public sealed class Drawer
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public string Icon { get; set; } = "";
    public string ColorKey { get; set; } = "blue";
    public int SortIndex { get; set; }
}

public sealed class TodoList
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public string Icon { get; set; } = "";
    public string ColorKey { get; set; } = "blue";
    public int SortIndex { get; set; }
}

public sealed class Subtask
{
    public string Title { get; set; } = "";
    public bool Done { get; set; }
}

/// <summary>這筆有沒有手機還沒收到的修改。</summary>
public enum PendingState { None, Waiting, NeedsConfirm }

public sealed class Todo
{
    public string Id { get; set; } = "";
    public string Title { get; set; } = "";
    public DateTimeOffset? DueDate { get; set; }
    public bool HasTime { get; set; }
    public bool IsDone { get; set; }
    public DateTimeOffset? DoneAt { get; set; }
    public DateTimeOffset CreatedAt { get; set; }
    public string? SourceNoteID { get; set; }
    public string Notes { get; set; } = "";
    public bool IsFlagged { get; set; }
    public string? ListID { get; set; }
    public string RepeatRule { get; set; } = "none";
    public string? SubtasksData { get; set; }
    public string? ProjectID { get; set; }
    public int SortIndex { get; set; }
    public bool ShowInCalendar { get; set; } = true;

    [JsonIgnore] public PendingState Pending { get; set; }
    /// <summary>電腦剛新增、手機還沒建立：沒有手機的 id，還不能改。</summary>
    [JsonIgnore] public bool IsNew { get; set; }
    /// <summary>到期日（台灣牆上時間）。</summary>
    [JsonIgnore] public DateTime? Due => DueDate is { } d ? Clock.Wall(d) : null;
    [JsonIgnore] public IReadOnlyList<Subtask> Subtasks => Json.FromBase64List<Subtask>(SubtasksData);
    public Todo Copy() => (Todo)MemberwiseClone();
}

public sealed class Note
{
    public string Id { get; set; } = "";
    public string Text { get; set; } = "";
    public string KindRaw { get; set; } = "text";
    public string? UrlString { get; set; }
    public string? LinkTitle { get; set; }
    public string? SourceName { get; set; }
    public List<string> PhotoFileNames { get; set; } = [];
    public DateTimeOffset CreatedAt { get; set; }
    public DateTimeOffset UpdatedAt { get; set; }
    public DateTimeOffset? DueDate { get; set; }
    public string? DrawerID { get; set; }
    public string? ProjectID { get; set; }
    public string? BlocksData { get; set; }
    public string? IconName { get; set; }
    public bool Pinned { get; set; }
    public bool Archived { get; set; }
    public string? CoverPhoto { get; set; }
    public string? PdfFileName { get; set; }
    public int PdfPages { get; set; }

    [JsonIgnore] public PendingState Pending { get; set; }
    [JsonIgnore] public bool IsNew { get; set; }
    List<Block>? blocks;
    /// <summary>內容區塊；沒有區塊的舊筆記把內文每行當一段。</summary>
    [JsonIgnore]
    public List<Block> Blocks
    {
        get => blocks ??= BlocksData is null
            ? [.. Body.Split('\n').Where(l => l.Trim() != "").Select(l => new Block { Text = l })]
            : Block.Decode(BlocksData);
        set => blocks = value;
    }

    IEnumerable<string> Lines => Text.Split('\n').Select(l => l.Trim()).Where(l => l != "");
    [JsonIgnore]
    public string Headline
    {
        get
        {
            if (!string.IsNullOrEmpty(LinkTitle)) return LinkTitle;
            var first = Lines.FirstOrDefault() ?? "";
            if (first == "" && PhotoFileNames.Count > 0) return "照片";
            if (KindRaw == "url" && first == UrlString && SourceName is not null) return SourceName;
            return first == "" ? "（沒有標題）" : first;
        }
    }
    [JsonIgnore]
    public string Body
    {
        get
        {
            if (KindRaw == "pdf") return "";
            var rest = Lines;
            if (string.IsNullOrEmpty(LinkTitle)) rest = rest.Skip(1);
            return string.Join("\n", rest.Where(l => l != UrlString));
        }
    }
    [JsonIgnore] public string? FirstPhoto => CoverPhoto ?? PhotoFileNames.FirstOrDefault() ?? Block.Flatten(Blocks).FirstOrDefault(b => b.Photo is not null)?.Photo;
    public bool Matches(string query)
    {
        var words = query.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (words.Length == 0) return true;
        var all = $"{Headline}\n{Text}\n{Block.PlainText(Blocks)}\n{UrlString}";
        return words.All(w => all.Contains(w, StringComparison.OrdinalIgnoreCase));
    }
    public Note Copy() { var n = (Note)MemberwiseClone(); n.blocks = [.. Blocks]; return n; }
}

public sealed class Milestone
{
    public string Id { get; set; } = "";
    public string Title { get; set; } = "";
    public DateTimeOffset Date { get; set; }
    public bool HasTime { get; set; }
    public bool Tentative { get; set; }
    public bool Done { get; set; }
    public string Icon { get; set; } = "";
    public string? NoteID { get; set; }

    [JsonIgnore] public PendingState Pending { get; set; }
    [JsonIgnore] public DateTime Day => Clock.Wall(Date);
    public Milestone Copy() => (Milestone)MemberwiseClone();
}

public sealed class Project
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public string Icon { get; set; } = "";
    public string ColorKey { get; set; } = "purple";
    public string KindRaw { get; set; } = "blank";
    public DateTimeOffset? StartDate { get; set; }
    public string StartLabel { get; set; } = "開始";
    public DateTimeOffset? Deadline { get; set; }
    public string DeadlineLabel { get; set; } = "期限";
    public bool Finished { get; set; }
    public DateTimeOffset CreatedAt { get; set; }
    public bool? OverdueMuted { get; set; }
    public List<Milestone> Milestones { get; set; } = [];

    [JsonIgnore] public DateTime? Start => StartDate is { } d ? Clock.Wall(d) : null;
    [JsonIgnore] public DateTime? End => Deadline is { } d ? Clock.Wall(d) : null;
    [JsonIgnore] public List<Milestone> Sorted => [.. Milestones.OrderBy(m => m.Date)];
    [JsonIgnore] public Milestone? Next => Sorted.FirstOrDefault(m => !m.Done);
    [JsonIgnore] public double Progress => Milestones.Count == 0 ? 0 : (double)Milestones.Count(m => m.Done) / Milestones.Count;
    public Project Copy() { var p = (Project)MemberwiseClone(); p.Milestones = [.. Milestones]; return p; }
}

public sealed class PlanItem
{
    public string Kind { get; set; } = "";
    public double X { get; set; }
    public double Y { get; set; }
    public double Rotation { get; set; }
    public string Label { get; set; } = "";
    public string? Icon { get; set; }
}
public sealed class PlanStroke
{
    public List<List<double>> Points { get; set; } = [];
    public string ColorKey { get; set; } = "white";
}
public sealed class CameraPlan
{
    public List<PlanItem> Items { get; set; } = [];
    public List<PlanStroke> Strokes { get; set; } = [];
    [JsonIgnore] public bool IsEmpty => Items.Count == 0 && Strokes.Count == 0;
}
public sealed class StoryFrame
{
    public CameraPlan Plan { get; set; } = new();
    public string Caption { get; set; } = "";
    public string Shot { get; set; } = "";
}
public sealed class GearInfo
{
    public string Status { get; set; } = "need";
    public string Ownership { get; set; } = "own";
    public string Lender { get; set; } = "";
}

public sealed class Block
{
    public string Id { get; set; } = "";
    public string Type { get; set; } = "text";
    public string Text { get; set; } = "";
    public string Body { get; set; } = "";
    public bool Checked { get; set; }
    public List<Block> Children { get; set; } = [];
    public List<List<string>> Rows { get; set; } = [];
    public string? RefID { get; set; }
    public string? Url { get; set; }
    public string? Photo { get; set; }
    public CameraPlan? Plan { get; set; }
    public List<StoryFrame>? Frames { get; set; }
    public string? Icon { get; set; }
    public bool? Bold { get; set; }
    public string? ColorKey { get; set; }
    public bool? Highlight { get; set; }
    public int? IconSize { get; set; }
    public int? Price { get; set; }
    public int? Qty { get; set; }
    public GearInfo? Gear { get; set; }
    public double? Duration { get; set; }

    /// <summary>一塊一塊讀：某一塊格式怪掉只丟那一塊，不會整篇打不開。</summary>
    public static List<Block> Decode(string base64)
    {
        var list = new List<Block>();
        try
        {
            if (JsonNode.Parse(Convert.FromBase64String(base64)) is not JsonArray arr) return list;
            foreach (var n in arr)
                try { if (n.Deserialize<Block>(Json.Options) is { } b) list.Add(b); }
                catch (JsonException) { list.Add(new Block { Type = "unsupported" }); }
        }
        catch (Exception e) when (e is FormatException or JsonException) { list.Add(new Block { Type = "unsupported" }); }
        return list;
    }

    public static IEnumerable<Block> Flatten(IEnumerable<Block> bs) => bs.SelectMany(b => Flatten(b.Children).Prepend(b));

    public static string PlainText(IEnumerable<Block> bs) => string.Join("\n", bs.Select(b => b.Type switch
    {
        "divider" or "noteRef" or "icon" or "audio" => "",
        "table" => string.Join("\n", b.Rows.Select(r => string.Join(" | ", r))),
        "storyboard" => string.Join("\n", (b.Frames ?? []).Select(f => f.Caption).Where(c => c != "")),
        "subpage" => b.Text + "\n" + PlainText(b.Children),
        "link" => b.Text + "\n" + b.Url,
        _ => b.Body == "" ? b.Text : b.Text + "\n" + b.Body,
    }).Where(s => s.Trim() != ""));

    /// <summary>手機收到附加的文字會怎麼變成區塊（LazyTodo/Muse/MuseInbox.swift 的 MarkdownBlocks），先在電腦照樣顯示。</summary>
    public static List<Block> FromMarkdown(string text)
    {
        var list = new List<Block>();
        foreach (var raw in text.Split('\n'))
        {
            var l = raw.Trim();
            if (l == "") continue;
            if (l is "---" or "***" or "___") list.Add(new() { Type = "divider" });
            else if (l.StartsWith("## ") || l.StartsWith("### ")) list.Add(new() { Type = "h2", Text = l.TrimStart('#').Trim() });
            else if (l.StartsWith("# ")) list.Add(new() { Type = "h1", Text = l[2..].Trim() });
            else if (System.Text.RegularExpressions.Regex.Match(l, @"^(?:[-*]\s+)?\[([ xX])\]\s*(.+)$") is { Success: true } m)
                list.Add(new() { Type = "todo", Text = m.Groups[2].Value, Checked = m.Groups[1].Value != " " });
            else if (l.StartsWith("- ") || l.StartsWith("* ") || l.StartsWith("• ")) list.Add(new() { Type = "bullet", Text = l[2..].Trim() });
            else if (l.StartsWith('>')) list.Add(new() { Type = "callout", Text = l[1..].Trim() });
            else list.Add(new() { Text = l });
        }
        return list;
    }
}

public static class Json
{
    public static readonly JsonSerializerOptions Options = new(JsonSerializerDefaults.Web)
    {
        PropertyNameCaseInsensitive = false,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
    };

    public static T? TryRead<T>(string json) where T : class
    {
        try { return JsonSerializer.Deserialize<T>(json, Options); }
        catch (JsonException) { return null; }
    }

    public static IReadOnlyList<T> FromBase64List<T>(string? base64)
    {
        if (base64 is null) return [];
        try { return JsonSerializer.Deserialize<List<T>>(Convert.FromBase64String(base64), Options) ?? []; }
        catch (Exception e) when (e is FormatException or JsonException) { return []; }
    }
}

/// <summary>手機和雲端都用台灣時間記日期，電腦不管設成哪個時區都照台灣時間顯示。</summary>
public static class Clock
{
    static readonly TimeSpan Taipei = TimeSpan.FromHours(8);
    public static Func<DateTimeOffset> UtcNow = () => DateTimeOffset.UtcNow;
    public static DateTime Now => Wall(UtcNow());
    public static DateTime Today => Now.Date;
    public static DateTime Wall(DateTimeOffset d) => DateTime.SpecifyKind(d.ToOffset(Taipei).DateTime, DateTimeKind.Unspecified);
    public static DateTimeOffset FromWall(DateTime d) => new(DateTime.SpecifyKind(d, DateTimeKind.Unspecified), Taipei);
    /// <summary>API 用的牆上時間：YYYY-MM-DD 或 YYYY-MM-DDTHH:mm，沒有＝空字串。</summary>
    public static string Api(DateTime? d, bool hasTime) =>
        d is { } x ? x.ToString(hasTime ? "yyyy-MM-dd'T'HH:mm" : "yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture) : "";
    public static (DateTime Date, bool HasTime)? ParseApi(string? s)
    {
        var inv = System.Globalization.CultureInfo.InvariantCulture;
        if (DateTime.TryParseExact(s, "yyyy-MM-dd'T'HH:mm", inv, 0, out var t)) return (t, true);
        return DateTime.TryParseExact(s, "yyyy-MM-dd", inv, 0, out var d) ? (d, false) : null;
    }
}
