using System.Text.Json.Nodes;

namespace Goldfish.Core;

/// <summary>畫面用的入口：看資料、做修改、同步。</summary>
public sealed class Model
{
    public const int TitleMax = 80;   // 手機待辦標題的上限
    public Store Store { get; }
    public SyncClient Sync { get; }
    View? view;
    public View View { get { lock (Store.Ops) return view ??= View.Build(Store.Records, Store.Ops); } }
    /// <summary>true＝內容變了，false＝只有同步狀態變。</summary>
    public event Action<bool>? Changed;

    public Model(Store store, HttpMessageHandler? handler = null)
    {
        Store = store;
        Sync = new SyncClient(store, handler);
        Sync.Changed += content => { if (content) Invalidate(); Changed?.Invoke(content); };
    }

    public void Invalidate() { lock (Store.Ops) view = null; }

    void Do(string label, JsonObject item)
    {
        Sync.Add(new Op { Item = item, Label = label });
        _ = Sync.Sync();
    }

    static JsonObject Expect(Todo t) => new() { ["title"] = t.Title, ["due"] = Clock.Api(t.Due, t.HasTime) };
    static string Cut(string s, int max) => s.Length <= max ? s : s[..max];

    public void AddTodo(string raw, string? list = null, string? project = null, DateTime? day = null)
    {
        var p = TodoInput.Parse(raw, Clock.Now);
        if (p.Title == "") return;
        var (date, hasTime) = (p.Date, p.HasTime);
        // 在行事曆某一天新增：句子自己沒寫哪天就用那天，有寫時間就套上去
        if (day is { } on && p.Repeat == "none" && DateParser.Day(raw, Clock.Today) is null)
        {
            var time = DateParser.ParseTime(raw);
            (date, hasTime) = (on.Date + (time ?? TimeSpan.Zero), time is not null);
        }
        var item = new JsonObject { ["kind"] = "todo", ["title"] = Cut(p.Title, TitleMax) };
        // 標題放不下的完整內容放備註，不掉字
        if (p.Title.Length > TitleMax) item["body"] = p.Title;
        if (date is not null) item["due"] = Clock.Api(date, hasTime);
        if (p.Repeat != "none") item["repeat"] = p.Repeat;
        if (p.Flagged) item["flagged"] = true;
        var name = p.ListName is { } n ? View.Lists.FirstOrDefault(l => l.Name == n || l.Name.Contains(n) || n.Contains(l.Name))?.Name ?? n : list;
        if (name is not null) item["list"] = name;
        if (project is not null) item["project"] = project;
        Do($"新增待辦「{Cut(p.Title, 30)}」", item);
    }

    public void AddNote(string text, string? drawer = null, string? project = null)
    {
        text = text.Replace("\r\n", "\n").Trim();
        if (text == "") return;
        var nl = text.IndexOf('\n');
        var title = nl < 0 ? text : text[..nl].Trim();
        var body = nl < 0 ? "" : text[(nl + 1)..].Trim();
        // 第一行太長就當內文，標題只取開頭
        if (title.Length > TitleMax) { body = text; title = Cut(title, 40) + "…"; }
        var item = new JsonObject { ["kind"] = "note", ["title"] = title };
        if (body != "") item["body"] = body;
        if (drawer is not null) item["drawer"] = drawer;
        if (project is not null) item["project"] = project;
        Do($"新增筆記「{Cut(title, 30)}」", item);
    }

    public void AppendNote(Note n, string text)
    {
        text = text.Replace("\r\n", "\n").Trim();
        if (text == "" || n.IsNew) return;
        Do($"在「{Cut(n.Headline, 30)}」加一段", new() { ["action"] = "note_append", ["id"] = n.Id, ["body"] = text });
    }

    public void SetDone(Todo t, bool done)
    {
        if (t.IsNew || t.IsDone == done) return;
        // 勾了又取消、還沒送出去的：直接抵銷，不用麻煩手機
        var undo = Sync.Ops.LastOrDefault(o => o.Get("id") == t.Id);
        if (undo is { Sent: false } && undo.Action == (done ? "todo_reopen" : "todo_complete") && Sync.State != SyncState.Syncing) { Sync.Remove(undo); return; }
        Do($"{(done ? "完成" : "取消完成")}「{Cut(t.Title, 30)}」", new() { ["action"] = done ? "todo_complete" : "todo_reopen", ["id"] = t.Id, ["expect"] = Expect(t) });
    }

    /// <summary>null＝不改；due 給空字串＝拿掉日期。</summary>
    public void EditTodo(Todo t, string? title = null, string? due = null, string? list = null, string? notes = null, bool? flagged = null)
    {
        if (t.IsNew) return;
        var item = new JsonObject { ["action"] = "todo_edit", ["id"] = t.Id };
        if (title?.Trim() is { Length: > 0 } x && x != t.Title) item["title"] = Cut(x, TitleMax);
        if (due is not null && due != Clock.Api(t.Due, t.HasTime)) item["due"] = due;
        if (list is not null && list != (View.List(t.ListID)?.Name ?? "")) item["list"] = list;
        if (notes is not null && notes.Trim() != t.Notes.Trim()) item["body"] = notes.Trim();
        if (flagged is { } f && f != t.IsFlagged) item["flagged"] = f;
        if (item.Count == 2) return;
        item["expect"] = Expect(t);
        Do($"修改「{Cut(t.Title, 30)}」", item);
    }

    public void SetDone(Milestone m, bool done) =>
        Do($"{(done ? "完成" : "取消完成")}里程碑「{Cut(m.Title, 30)}」", new() { ["action"] = "milestone_done", ["id"] = m.Id, ["done"] = done });
}
