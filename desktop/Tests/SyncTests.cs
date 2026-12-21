using System.Diagnostics;
using System.Net;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using Goldfish.Core;
using Xunit;

namespace Goldfish.Tests;

/// <summary>電腦版直接對真正的 Worker 程式跑一遍：配對、下載、送修改、手機處理完、停用。</summary>
public sealed class SyncTests : IAsyncLifetime
{
    Process node = null!;
    string server = "", app = "";
    readonly string dir = Directory.CreateTempSubdirectory("goldfish").FullName;
    readonly HttpClient phone = new();
    sealed record Hello(int Port, string App);

    public async Task InitializeAsync()
    {
        var root = AppContext.BaseDirectory;
        while (!Directory.Exists(Path.Combine(root, "muse-bridge"))) root = Path.GetDirectoryName(root)!;
        node = Process.Start(new ProcessStartInfo("node", ["--import", "./test/register.js", "../desktop/Tests/server.mjs"])
        {
            WorkingDirectory = Path.Combine(root, "muse-bridge"), RedirectStandardOutput = true, RedirectStandardInput = true,
        })!;
        var hello = System.Text.Json.JsonSerializer.Deserialize<Hello>((await node.StandardOutput.ReadLineAsync())!, Json.Options)!;
        server = $"http://127.0.0.1:{hello.Port}";
        app = hello.App;
        phone.DefaultRequestHeaders.Authorization = new("Bearer", app);
    }
    public Task DisposeAsync() { node.StandardInput.Close(); node.WaitForExit(3000); Directory.Delete(dir, true); return Task.CompletedTask; }

    async Task<JsonNode> Phone(string path, JsonObject body)
    {
        var r = await phone.PostAsync(server + path, new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json"));
        Assert.True(r.IsSuccessStatusCode, await r.Content.ReadAsStringAsync());
        return JsonNode.Parse(await r.Content.ReadAsStringAsync())!;
    }
    static JsonNode Rec(string kind, string id, JsonObject data)
    {
        data["id"] = id;
        var json = data.ToJsonString();
        return new JsonObject { ["kind"] = kind, ["id"] = id, ["json"] = json, ["hash"] = Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(json))) };
    }
    Task Push(params JsonNode[] records) => Phone("/api/sync/push", new() { ["records"] = new JsonArray(records), ["done"] = true });
    async Task Ack(string status)
    {
        var items = (JsonArray)JsonNode.Parse(await phone.GetStringAsync(server + "/api/inbox"))!["items"]!;
        var ids = items.Select(i => i!["id"]!.GetValue<string>()).ToArray();
        var results = new JsonObject();
        foreach (var id in ids) results[id] = new JsonObject { ["status"] = status };
        await Phone("/api/ack", new() { ["ids"] = new JsonArray([.. ids.Select(i => (JsonNode)i)]), ["results"] = results });
        await Task.Delay(5);   // 手機是 ack 之後才上傳
    }
    Model NewModel()
    {
        var s = new Store(dir);
        s.Settings.Server = server;
        return new Model(s);
    }
    async Task<Model> Paired()
    {
        var m = NewModel();
        var code = (await Phone("/api/sync/pair", []))["code"]!.GetValue<string>();
        Assert.Null(await m.Sync.Pair(code, "桌機"));
        return m;
    }
    const string T1 = "11111111-0000-4000-8000-000000000001", N1 = "22222222-0000-4000-8000-000000000001", L1 = "33333333-0000-4000-8000-000000000001";
    static JsonNode Todo(string title, bool done = false, string? due = "2026-12-22T16:00:00Z") =>
        Rec("todo", T1, new() { ["title"] = title, ["dueDate"] = due, ["hasTime"] = false, ["isDone"] = done, ["createdAt"] = "2026-12-01T00:00:00Z", ["listID"] = L1, ["showInCalendar"] = true, ["futureField"] = new JsonObject { ["x"] = 1 } });

    [Fact]
    public async Task WrongCodeIsRefused()
    {
        var m = NewModel();
        Assert.NotNull(await m.Sync.Pair("12", "x"));
        Assert.Contains("配對碼", await m.Sync.Pair("000000", "x"));
        Assert.Equal(SyncState.NotPaired, m.Sync.State);
    }

    [Fact]
    public async Task EditStaysOnScreenUntilPhoneAppliedAndUploaded()
    {
        await Push(Todo("交報告"), Rec("list", L1, new() { ["name"] = "學校", ["sortIndex"] = 0 }));
        var m = await Paired();
        await m.Sync.Sync();
        var t = Assert.Single(m.View.Todos);
        Assert.Equal(new DateTime(2026, 12, 23), t.Due);
        Assert.Equal("學校", m.View.List(t.ListID)!.Name);

        m.SetDone(t, true);
        Assert.True(m.View.Todos[0].IsDone);
        await m.Sync.Sync();
        Assert.True(Assert.Single(m.Sync.Ops).Sent);
        // 手機收了但還沒上傳新的內容：畫面不能跳回沒完成
        await Ack("ok");
        await m.Sync.Sync();
        Assert.True(m.View.Todos[0].IsDone);
        await Push(Todo("交報告", done: true));
        await m.Sync.Sync();
        Assert.Empty(m.Sync.Ops);
        Assert.True(m.View.Todos[0].IsDone);
        Assert.Equal(PendingState.None, m.View.Todos[0].Pending);
    }

    [Fact]
    public async Task NewTodoIsReplacedByPhoneCopy()
    {
        await Push(Rec("list", L1, new() { ["name"] = "學校", ["sortIndex"] = 0 }));
        var m = await Paired();
        await m.Sync.Sync();
        m.AddTodo("2026/12/25 下午3點 交週報 #學校 !");
        var t = Assert.Single(m.View.Todos);
        Assert.True(t is { IsNew: true, IsFlagged: true, HasTime: true, ListID: L1 });
        await m.Sync.Sync();
        var inbox = JsonNode.Parse(await phone.GetStringAsync(server + "/api/inbox"))!["items"]![0]!;
        Assert.Equal("2026-12-25T15:00", inbox["due"]!.GetValue<string>());
        Assert.Equal("desktop", inbox["source"]!.GetValue<string>());
        await Ack("ok");
        await Push(Todo("2026/12/25 下午3點 交週報"));
        await m.Sync.Sync();
        Assert.Equal(T1, Assert.Single(m.View.Todos).Id);
    }

    [Fact]
    public async Task WaitingForConfirmShowsOldValueUntilRecordChanges()
    {
        await Push(Todo("交報告"));
        var m = await Paired();
        await m.Sync.Sync();
        m.EditTodo(m.View.Todos[0], title: "交期末報告");
        Assert.Equal("交期末報告", m.View.Todos[0].Title);
        await m.Sync.Sync();
        await Ack("awaitingConfirm");
        await Push();
        await m.Sync.Sync();
        Assert.Equal("交報告", m.View.Todos[0].Title);
        Assert.Equal(PendingState.NeedsConfirm, m.View.Todos[0].Pending);
        await Push(Todo("交期末報告"));
        await m.Sync.Sync();
        Assert.Empty(m.Sync.Ops);
        Assert.Equal("交期末報告", m.View.Todos[0].Title);
    }

    [Fact]
    public async Task OfflineEditsSurviveRestartAndSendLater()
    {
        await Push(Todo("交報告"));
        var m = await Paired();
        await m.Sync.Sync();
        m.Store.Settings.Server = "http://127.0.0.1:1";
        m.Store.SaveSettings();
        m.SetDone(m.View.Todos[0], true);
        await m.Sync.Sync();
        Assert.Equal(SyncState.Offline, m.Sync.State);

        var again = NewModel();   // 重開
        Assert.True(again.View.Todos[0].IsDone);
        Assert.False(Assert.Single(again.Sync.Ops).Sent);
        await again.Sync.Sync();
        Assert.True(Assert.Single(again.Sync.Ops).Sent);
    }

    [Fact]
    public async Task FailedEditGoesBackAndIsListed()
    {
        await Push(Todo("交報告"));
        var m = await Paired();
        await m.Sync.Sync();
        m.SetDone(m.View.Todos[0], true);
        await m.Sync.Sync();
        await Ack("notFound");
        await m.Sync.Sync();
        Assert.False(m.View.Todos[0].IsDone);
        Assert.True(Assert.Single(m.Sync.Ops).Failed);
    }

    [Fact]
    public async Task LargeNoteManyPagesFilesAndDelete()
    {
        var many = Enumerable.Range(0, 130).Select(i => Rec("todo", $"44444444-0000-4000-8000-{i:000000000000}", new() { ["title"] = $"待辦{i}" })).ToArray();
        await Push(many);
        var big = new string('長', 100_000);
        await Push(Rec("note", N1, new() { ["text"] = "大筆記\n" + big, ["createdAt"] = "2026-12-01T00:00:00Z", ["updatedAt"] = "2026-12-01T00:00:00Z" }));
        await phone.PutAsync(server + "/api/sync/file/Photos/a.jpg", new ByteArrayContent([1, 2, 3]));
        var m = await Paired();
        await m.Sync.Sync();
        Assert.Equal(130, m.View.Todos.Count);
        Assert.Equal(big, Assert.Single(m.View.Notes).Body);

        var path = await m.Sync.File("Photos/a.jpg");
        Assert.Equal([1, 2, 3], await File.ReadAllBytesAsync(path!));
        Assert.Null(await m.Sync.File("Photos/none.jpg"));
        Assert.Null(await m.Sync.File("../token.bin"));

        await Phone("/api/sync/push", new() { ["records"] = new JsonArray(), ["deletes"] = new JsonArray(new JsonObject { ["kind"] = "note", ["id"] = N1 }), ["done"] = true });
        await m.Sync.Sync();
        Assert.Empty(m.View.Notes);
        Assert.Equal(130, new Store(dir).Records.All<Todo>("todo").Count());
    }

    [Fact]
    public async Task RevokedDeviceKeepsData()
    {
        await Push(Todo("交報告"));
        var m = await Paired();
        await m.Sync.Sync();
        var devices = JsonNode.Parse(await phone.GetStringAsync(server + "/api/sync/devices"))!["devices"]!;
        await phone.DeleteAsync(server + "/api/sync/devices/" + devices[0]!["id"]);
        await m.Sync.Sync();
        Assert.Equal(SyncState.Revoked, m.Sync.State);
        Assert.Single(m.View.Todos);
    }

    [Fact]
    public async Task CheckThenUncheckBeforeSendingCancelsOut()
    {
        await Push(Todo("交報告"));
        var m = await Paired();
        await m.Sync.Sync();
        m.Sync.Add(new Op { Item = new() { ["action"] = "todo_complete", ["id"] = T1 } });
        m.SetDone(m.View.Todos[0], false);
        Assert.Empty(m.Sync.Ops);
    }
}
