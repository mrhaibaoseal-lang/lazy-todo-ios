using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Goldfish.Core;

public enum SyncState { NotPaired, Idle, Syncing, Offline, Revoked, Error }

/// <summary>和雲端來回：先送出電腦的修改，再拿手機新上傳的內容。格式見 docs/desktop-sync.md。</summary>
public sealed class SyncClient
{
    sealed record PullRecord(string Kind, string Id, long Seq, bool Deleted, string? Json, bool Large);
    sealed record OpStatus(string Id, long? AckedAt, string? Status, string? Detail);
    sealed record PullPage(List<PullRecord> Records, long Next, bool More, long? LastPhoneSync, List<OpStatus>? Ops);
    sealed record OpResult(string? Uid, bool Ok, string? Error);
    sealed record OpsReply(List<OpResult> Results);
    sealed record ClaimReply(string Token, string DeviceId);

    readonly Store store;
    readonly HttpClient http;
    readonly SemaphoreSlim one = new(1, 1);
    readonly Dictionary<string, Task<string?>> downloads = [];
    readonly SemaphoreSlim fileSlots = new(4, 4);

    public SyncState State { get; private set; }
    public string? Error { get; private set; }
    /// <summary>資料或狀態變了（可能在背景執行緒叫）。true＝內容有變。</summary>
    public event Action<bool>? Changed;

    public SyncClient(Store store, HttpMessageHandler? handler = null)
    {
        this.store = store;
        http = new HttpClient(handler ?? new SocketsHttpHandler { PooledConnectionLifetime = TimeSpan.FromMinutes(5), ConnectTimeout = TimeSpan.FromSeconds(10) })
        {
            Timeout = TimeSpan.FromSeconds(60),
        };
        State = store.Token is null ? SyncState.NotPaired : SyncState.Idle;
    }

    HttpRequestMessage Request(HttpMethod m, string path, HttpContent? body = null)
    {
        var r = new HttpRequestMessage(m, store.Settings.Server.TrimEnd('/') + "/api/sync" + path) { Content = body };
        if (store.Token is { } t) r.Headers.Authorization = new AuthenticationHeaderValue("Bearer", t);
        return r;
    }

    static string? ErrorText(string body)
    {
        try { return JsonNode.Parse(body)?["error"]?.GetValue<string>(); }
        catch (Exception e) when (e is JsonException or InvalidOperationException) { return null; }
    }

    async Task<T> Send<T>(HttpRequestMessage req, CancellationToken ct)
    {
        using var res = await http.SendAsync(req, ct);
        var text = await res.Content.ReadAsStringAsync(ct);
        if (!res.IsSuccessStatusCode) throw new HttpRequestException(ErrorText(text) ?? $"雲端回應 {(int)res.StatusCode}", null, res.StatusCode);
        return JsonSerializer.Deserialize<T>(text, Json.Options) ?? throw new JsonException("empty");
    }

    static HttpContent Body(JsonNode n) => new StringContent(n.ToJsonString(Json.Options), System.Text.Encoding.UTF8, "application/json");

    /// <summary>用手機上的 6 位數配對碼連線。成功回 null，失敗回給使用者看的原因。</summary>
    public async Task<string?> Pair(string code, string name, CancellationToken ct = default)
    {
        var digits = string.Concat(code.Where(char.IsAsciiDigit));
        if (digits.Length != 6) return "配對碼是 6 個數字";
        try
        {
            var r = await Send<ClaimReply>(Request(HttpMethod.Post, "/pair/claim", Body(new JsonObject { ["code"] = digits, ["name"] = name })), ct);
            store.SetToken(r.Token);
            store.Settings.DeviceName = name;
            store.SaveSettings();
            Set(SyncState.Idle, null, false);
            return null;
        }
        catch (HttpRequestException e) when (e.StatusCode is HttpStatusCode.Forbidden) { return e.Message; }
        catch (HttpRequestException e) when (e.StatusCode is HttpStatusCode.NotFound) { return "雲端還沒更新到支援電腦版的版本"; }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or JsonException) { return "連不上雲端，請檢查網路再試一次"; }
    }

    public void Unpair()
    {
        store.SetToken(null);
        Set(SyncState.NotPaired, null, false);
    }

    /// <summary>全部重新下載。舊內容先留在畫面上，新的拿完才換掉。</summary>
    public async void Reload()
    {
        await one.WaitAsync();
        try { store.Since = 0; reload = true; }
        finally { one.Release(); }
        await Sync();
    }
    bool reload;

    void Set(SyncState s, string? error, bool content)
    {
        State = s; Error = error;
        Changed?.Invoke(content);
    }

    /// <summary>記下一筆修改並馬上存檔；送出交給下一次同步。</summary>
    public void Add(Op op)
    {
        lock (store.Ops) { store.Ops.Add(op); store.SaveOps(); }
        Changed?.Invoke(true);
    }

    /// <summary>拿掉一筆：還沒送出的＝取消；已經有結果的＝看過了。</summary>
    public void Remove(Op op)
    {
        lock (store.Ops) { store.Ops.Remove(op); store.SaveOps(); }
        Changed?.Invoke(true);
    }

    public Op[] Ops { get { lock (store.Ops) return [.. store.Ops]; } }

    public async Task Sync(CancellationToken ct = default)
    {
        if (store.Token is null) return;
        await one.WaitAsync(ct);
        try
        {
            if (store.Token is null) return;
            Set(SyncState.Syncing, null, false);
            var changed = await SendOps(ct);
            changed |= await Pull(ct);
            Set(SyncState.Idle, null, changed);
        }
        catch (HttpRequestException e) when (e.StatusCode is HttpStatusCode.Unauthorized) { Set(SyncState.Revoked, "這台電腦已經被停用，請用新的配對碼重新連線", false); }
        catch (HttpRequestException e) when (e.StatusCode is not null) { Set(SyncState.Error, e.Message, false); }
        catch (Exception e) when (e is HttpRequestException or IOException || (e is TaskCanceledException && !ct.IsCancellationRequested)) { Set(SyncState.Offline, null, false); }
        catch (JsonException) { Set(SyncState.Error, "雲端回傳的內容看不懂", false); }
        finally { one.Release(); }
    }

    async Task<bool> SendOps(CancellationToken ct)
    {
        var any = false;
        while (true)
        {
            Op[] batch;
            lock (store.Ops) batch = [.. store.Ops.Where(o => !o.Sent && !o.Failed).Take(50)];
            if (batch.Length == 0) return any;
            var arr = new JsonArray([.. batch.Select(o => (JsonNode)new JsonObject { ["uid"] = o.Uid, ["item"] = o.Item.DeepClone() })]);
            var r = await Send<OpsReply>(Request(HttpMethod.Post, "/ops", Body(new JsonObject { ["ops"] = arr })), ct);
            lock (store.Ops)
            {
                foreach (var o in batch)
                {
                    var res = r.Results.FirstOrDefault(x => x.Uid == o.Uid);
                    if (res is { Ok: true }) o.Sent = true;
                    else { o.Status = "rejected"; o.Detail = res?.Error ?? "雲端沒有收"; }
                }
                store.SaveOps();
            }
            any = true;
        }
    }

    async Task<bool> Pull(CancellationToken ct)
    {
        // 全部頁面拿完才一起換上，拿到一半斷線就當作沒拿，下次從同一個地方再來
        var got = new List<(string Kind, string Id, string? Json)>();
        var since = store.Since;
        PullPage page;
        do
        {
            page = await Send<PullPage>(Request(HttpMethod.Get, $"/pull?since={since}"), ct);
            foreach (var r in page.Records)
            {
                var json = r.Json;
                if (r.Large)
                {
                    using var res = await http.SendAsync(Request(HttpMethod.Get, $"/record?kind={Uri.EscapeDataString(r.Kind)}&id={Uri.EscapeDataString(r.Id)}"), ct);
                    // 剛好又被改掉：略過，新的那筆 seq 比較後面，等一下就會拿到
                    if (res.StatusCode == HttpStatusCode.NotFound) continue;
                    res.EnsureSuccessStatusCode();
                    json = await res.Content.ReadAsStringAsync(ct);
                }
                got.Add((r.Kind, r.Id, r.Deleted ? null : json));
            }
            since = page.Next;
        } while (page.More);

        lock (store.Ops)
        {
            if (reload) { store.ClearData(); reload = false; }
            foreach (var (kind, id, json) in got) store.Records.Set(kind, id, json);
            store.Since = since;
            store.LastPhoneSync = page.LastPhoneSync;
            store.LastSync = Clock.UtcNow();
            store.SaveData();
            return Settle(page.Ops ?? [], page.LastPhoneSync, [.. got.Select(g => g.Id)]) || got.Count > 0;
        }
    }

    /// <summary>手機處理完、而且處理後又上傳過的修改，雲端已經是新資料，就不用再疊在畫面上了。</summary>
    bool Settle(List<OpStatus> statuses, long? lastPhone, HashSet<string> changedIds)
    {
        var changed = false;
        var byId = statuses.ToDictionary(s => s.Id);
        foreach (var o in store.Ops.Where(o => o.Sent).ToArray())
        {
            if (o.Parked && changedIds.Contains(o.Get("id") ?? "")) { store.Ops.Remove(o); changed = true; continue; }
            if (!byId.TryGetValue(o.Uid, out var s))
            {
                // 雲端只留 7 天內的結果；太舊的一定早就處理完了
                if (Clock.UtcNow() - o.CreatedAt > TimeSpan.FromDays(8) && o.AckedAt is not null) { store.Ops.Remove(o); changed = true; }
                continue;
            }
            if (o.AckedAt != s.AckedAt || o.Status != s.Status) { o.AckedAt = s.AckedAt; o.Status = s.Status; o.Detail = s.Detail; changed = true; }
            if (o.AckedAt is { } at && lastPhone > at && o.Status is "ok" or "duplicate") { store.Ops.Remove(o); changed = true; }
            else if (!o.Parked && o.AckedAt is { } a && lastPhone > a && o.Status == "awaitingConfirm") { o.Parked = true; changed = true; }
        }
        if (changed) store.SaveOps();
        return changed;
    }

    /// <summary>照片／PDF／圖示的本機路徑；沒有就下載。拿不到回 null。檔案不會改內容，下載過就一直用。</summary>
    public Task<string?> File(string path)
    {
        var parts = path.Split('/');
        if (parts.Length != 2 || parts.Any(p => p is "" or "." or ".." || p.AsSpan().IndexOfAny(Path.GetInvalidFileNameChars()) >= 0 || p.Contains('\\'))) return Task.FromResult<string?>(null);
        var local = Path.Combine(store.FilesDir, parts[0], parts[1]);
        if (System.IO.File.Exists(local)) return Task.FromResult<string?>(local);
        if (store.Token is null) return Task.FromResult<string?>(null);
        lock (downloads)
        {
            if (downloads.TryGetValue(path, out var t) && !(t.IsCompleted && t.Result is null)) return t;
            return downloads[path] = Download($"/file/{parts[0]}/{Uri.EscapeDataString(parts[1])}", local);
        }
    }

    async Task<string?> Download(string url, string local)
    {
        await fileSlots.WaitAsync();
        try
        {
            using var res = await http.SendAsync(Request(HttpMethod.Get, url), HttpCompletionOption.ResponseHeadersRead);
            if (!res.IsSuccessStatusCode) return null;
            Directory.CreateDirectory(Path.GetDirectoryName(local)!);
            var tmp = local + ".part";
            await using (var f = System.IO.File.Create(tmp)) await res.Content.CopyToAsync(f);
            System.IO.File.Move(tmp, local, true);
            return local;
        }
        catch (Exception e) when (e is HttpRequestException or IOException or TaskCanceledException) { return null; }
        finally { fileSlots.Release(); }
    }
}
