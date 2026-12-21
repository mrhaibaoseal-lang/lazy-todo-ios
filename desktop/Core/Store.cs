using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Goldfish.Core;

public sealed class Settings
{
    public string Server { get; set; } = "https://lazytodo-muse.mr-haibaoseal.workers.dev";
    public string DeviceName { get; set; } = "";
    public bool CloseToTray { get; set; } = true;
    public bool NotesAsList { get; set; }
}

/// <summary>存在這台電腦的東西。每個檔案都先寫暫存檔再換上去，寫到一半斷電也不會壞。</summary>
public sealed class Store
{
    sealed class Data
    {
        public long Since { get; set; }
        public long? LastPhoneSync { get; set; }
        public DateTimeOffset? LastSync { get; set; }
        public Dictionary<string, string> Records { get; set; } = [];
    }

    readonly string dir;
    readonly Lock gate = new();
    public string FilesDir { get; }
    public Records Records { get; private set; }
    public List<Op> Ops { get; private set; }
    public Settings Settings { get; private set; }
    /// <summary>打到一半還沒送出的字（new＝新筆記、quick＝快速記一筆、其他＝筆記 id），關掉再開還在。</summary>
    public Dictionary<string, string> Drafts { get; }
    public long Since { get; set; }
    public long? LastPhoneSync { get; set; }
    public DateTimeOffset? LastSync { get; set; }
    public string? Token { get; private set; }

    public Store(string dir)
    {
        this.dir = dir;
        FilesDir = Path.Combine(dir, "files");
        Directory.CreateDirectory(FilesDir);
        var d = Read<Data>("data.json") ?? new Data();
        Since = d.Since; LastPhoneSync = d.LastPhoneSync; LastSync = d.LastSync;
        Records = new Records { Raw = d.Records };
        Ops = Read<List<Op>>("ops.json") ?? [];
        Settings = Read<Settings>("settings.json") ?? new Settings();
        Drafts = Read<Dictionary<string, string>>("drafts.json") ?? [];
        Token = ReadToken();
    }

    public void SaveData() => Write("data.json", new Data { Since = Since, LastPhoneSync = LastPhoneSync, LastSync = LastSync, Records = Records.Raw });
    public void SaveOps() => Write("ops.json", Ops);
    public void SaveDrafts() => Write("drafts.json", Drafts);
    public void SaveSettings() => Write("settings.json", Settings);

    /// <summary>忘掉下載來的內容（換手機、重新下載用）。還沒生效的修改留著。</summary>
    public void ClearData()
    {
        Records = new Records();
        Since = 0; LastPhoneSync = null; LastSync = null;
        SaveData();
    }

    T? Read<T>(string name) where T : class
    {
        var path = Path.Combine(dir, name);
        if (!File.Exists(path)) return null;
        try { return JsonSerializer.Deserialize<T>(File.ReadAllBytes(path), Json.Options); }
        catch (JsonException)
        {
            // 壞掉的檔案留一份，不直接蓋掉
            File.Move(path, path + ".bad", true);
            return null;
        }
    }

    void Write<T>(string name, T value) => WriteBytes(name, JsonSerializer.SerializeToUtf8Bytes(value, Json.Options));

    void WriteBytes(string name, byte[] bytes)
    {
        lock (gate)
        {
            var path = Path.Combine(dir, name);
            using (var f = new FileStream(path + ".tmp", FileMode.Create, FileAccess.Write))
            {
                f.Write(bytes);
                f.Flush(true);
            }
            File.Move(path + ".tmp", path, true);
        }
    }

    // 權杖用 Windows 帳號加密，別的帳號或別台電腦拿到檔案也解不開。Linux／macOS 只有開發測試會用到。
    string? ReadToken()
    {
        var path = Path.Combine(dir, "token.bin");
        if (!File.Exists(path)) return null;
        try
        {
            var b = File.ReadAllBytes(path);
            return Encoding.UTF8.GetString(OperatingSystem.IsWindows() ? ProtectedData.Unprotect(b, null, DataProtectionScope.CurrentUser) : b);
        }
        catch (CryptographicException) { return null; }
    }

    public void SetToken(string? token)
    {
        Token = token;
        if (token is null) { File.Delete(Path.Combine(dir, "token.bin")); return; }
        var b = Encoding.UTF8.GetBytes(token);
        WriteBytes("token.bin", OperatingSystem.IsWindows() ? ProtectedData.Protect(b, null, DataProtectionScope.CurrentUser) : b);
    }
}
