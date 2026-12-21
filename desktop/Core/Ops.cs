using System.Text.Json.Nodes;

namespace Goldfish.Core;

/// <summary>電腦上做的一筆新增或修改。先存本機、送到雲端收件匣，手機打開時才真的套用。</summary>
public sealed class Op
{
    public string Uid { get; set; } = Guid.NewGuid().ToString().ToUpperInvariant();
    /// <summary>和 lazytodo_add／lazytodo_change 的一筆相同。</summary>
    public JsonObject Item { get; set; } = [];
    public DateTimeOffset CreatedAt { get; set; } = Clock.UtcNow();
    public bool Sent { get; set; }
    public long? AckedAt { get; set; }
    public string? Status { get; set; }
    public string? Detail { get; set; }
    /// <summary>手機把它放進「等你確認」：雲端不會再告訴我們按了沒，所以不疊改過的值，只標示，等那筆資料有變才拿掉。</summary>
    public bool Parked { get; set; }
    /// <summary>給人看的一句話（設定頁「等手機收」清單）。</summary>
    public string Label { get; set; } = "";

    public string? Get(string key) => Item[key] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;
    public bool Flag(string key) => Item[key] is JsonValue v && v.TryGetValue<bool>(out var b) && b;
    [System.Text.Json.Serialization.JsonIgnore] public string? Action => Get("action");
    /// <summary>雲端不收，或手機說做不到（找不到、內容不對）：不再疊在畫面上，列在設定頁等使用者看過。</summary>
    [System.Text.Json.Serialization.JsonIgnore] public bool Failed => Status is not (null or "ok" or "awaitingConfirm" or "duplicate");
    [System.Text.Json.Serialization.JsonIgnore] public PendingState State => Status == "awaitingConfirm" ? PendingState.NeedsConfirm : PendingState.Waiting;
}

/// <summary>畫面看到的資料：手機上次上傳的內容，加上電腦還沒生效的修改。</summary>
public sealed class View
{
    public IReadOnlyList<Drawer> Drawers { get; private init; } = [];
    public IReadOnlyList<TodoList> Lists { get; private init; } = [];
    public IReadOnlyList<Todo> Todos { get; private init; } = [];
    public IReadOnlyList<Note> Notes { get; private init; } = [];
    public IReadOnlyList<Project> Projects { get; private init; } = [];
    Dictionary<string, Drawer> drawers = [];
    Dictionary<string, TodoList> lists = [];
    Dictionary<string, Note> notes = [];
    Dictionary<string, Project> projects = [];

    public Drawer? Drawer(string? id) => id is null ? null : drawers.GetValueOrDefault(id);
    public TodoList? List(string? id) => id is null ? null : lists.GetValueOrDefault(id);
    public Note? Note(string? id) => id is null ? null : notes.GetValueOrDefault(id);
    public Project? Project(string? id) => id is null ? null : projects.GetValueOrDefault(id);

    public static View Build(Records records, IEnumerable<Op> ops)
    {
        var drawers = records.All<Drawer>("drawer").OrderBy(d => d.SortIndex).ToList();
        var lists = records.All<TodoList>("list").OrderBy(l => l.SortIndex).ToList();
        // 被改到的才複製一份來改，原始資料不動
        var todos = records.All<Todo>("todo").ToDictionary(t => t.Id);
        var notes = records.All<Note>("note").ToDictionary(n => n.Id);
        var projects = records.All<Project>("project").ToDictionary(p => p.Id);
        string? ByName(IEnumerable<(string Id, string Name)> all, string? name) => string.IsNullOrEmpty(name) ? null : all.FirstOrDefault(x => x.Name == name).Id;
        string? ListId(string? n) => ByName(lists.Select(l => (l.Id, l.Name)), n);
        string? ProjectId(string? n) => ByName(projects.Values.Select(p => (p.Id, p.Name)), n);

        foreach (var op in ops.Where(o => !o.Failed))
        {
            var id = op.Get("id") ?? "";
            Todo? EditTodo()
            {
                if (!todos.TryGetValue(id, out var t)) return null;
                t = t.Copy();
                t.Pending = op.State;
                return todos[id] = t;
            }
            if (op.Parked)
            {
                EditTodo();
                if (notes.TryGetValue(id, out var parked)) { parked = parked.Copy(); parked.Pending = op.State; notes[id] = parked; }
                continue;
            }
            switch (op.Action ?? op.Get("kind"))
            {
                case "todo":
                    var due = Clock.ParseApi(op.Get("due"));
                    todos[op.Uid] = new Todo
                    {
                        Id = op.Uid, Title = op.Get("title") ?? "", Notes = op.Get("body") ?? "", CreatedAt = op.CreatedAt, IsNew = true, Pending = op.State,
                        DueDate = due is { } d ? Clock.FromWall(d.Date) : null, HasTime = due?.HasTime ?? false,
                        RepeatRule = op.Get("repeat") ?? "none", IsFlagged = op.Flag("flagged"),
                        ListID = ListId(op.Get("list")), ProjectID = ProjectId(op.Get("project")),
                    };
                    break;
                case "note":
                    notes[op.Uid] = new Note
                    {
                        Id = op.Uid, Text = op.Get("title") + "\n" + op.Get("body"), CreatedAt = op.CreatedAt, UpdatedAt = op.CreatedAt, IsNew = true, Pending = op.State,
                        DrawerID = ByName(drawers.Select(x => (x.Id, x.Name)), op.Get("drawer")), ProjectID = ProjectId(op.Get("project")),
                        Blocks = Block.FromMarkdown(op.Get("body") ?? ""),
                    };
                    break;
                case "todo_complete" or "todo_reopen":
                    if (EditTodo() is { } c)
                    {
                        c.IsDone = op.Action == "todo_complete";
                        c.DoneAt = c.IsDone ? op.CreatedAt : null;
                    }
                    break;
                case "todo_edit":
                    if (EditTodo() is { } e)
                    {
                        if (op.Get("title") is { Length: > 0 } title) e.Title = title;
                        if (op.Get("due") is { } nd)
                        {
                            var x = Clock.ParseApi(nd);
                            e.DueDate = x is { } y ? Clock.FromWall(y.Date) : null;
                            e.HasTime = x?.HasTime ?? false;
                        }
                        if (op.Get("list") is { } l) e.ListID = ListId(l);
                        if (op.Get("body") is { } b) e.Notes = b;
                        if (op.Item.ContainsKey("flagged")) e.IsFlagged = op.Flag("flagged");
                    }
                    break;
                case "todo_delete":
                    // 刪除一定要在手機確認，確認前還看得到
                    if (EditTodo() is { } del) del.Pending = PendingState.NeedsConfirm;
                    break;
                case "note_append":
                    if (notes.TryGetValue(id, out var n))
                    {
                        n = n.Copy();
                        n.Pending = op.State;
                        n.Blocks.AddRange(Block.FromMarkdown(op.Get("body") ?? ""));
                        n.UpdatedAt = op.CreatedAt;
                        notes[id] = n;
                    }
                    break;
                case "milestone_done":
                    if (projects.Values.FirstOrDefault(p => p.Milestones.Any(m => m.Id == id)) is { } proj)
                    {
                        proj = proj.Copy();
                        var i = proj.Milestones.FindIndex(m => m.Id == id);
                        var m = proj.Milestones[i].Copy();
                        m.Done = op.Flag("done");
                        m.Pending = op.State;
                        proj.Milestones[i] = m;
                        projects[proj.Id] = proj;
                    }
                    break;
            }
        }
        return new View
        {
            Drawers = drawers, Lists = lists, Todos = [.. todos.Values], Notes = [.. notes.Values], Projects = [.. projects.Values],
            drawers = drawers.ToDictionary(d => d.Id), lists = lists.ToDictionary(l => l.Id), notes = notes, projects = projects,
        };
    }
}

/// <summary>手機上傳的原始內容（kind/id → JSON），讀過的物件會留著重用。</summary>
public sealed class Records
{
    public Dictionary<string, string> Raw { get; init; } = [];
    readonly Dictionary<string, object?> parsed = [];

    public void Set(string kind, string id, string? json)
    {
        var key = kind + "/" + id;
        parsed.Remove(key);
        if (json is null) Raw.Remove(key); else Raw[key] = json;
    }

    public IEnumerable<T> All<T>(string kind) where T : class
    {
        foreach (var (key, json) in Raw)
        {
            if (!key.StartsWith(kind + "/", StringComparison.Ordinal)) continue;
            if (!parsed.TryGetValue(key, out var o)) parsed[key] = o = Json.TryRead<T>(json);
            if (o is T t) yield return t;
        }
    }
}
