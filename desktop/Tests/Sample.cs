using System.Text;
using System.Text.Json.Nodes;
using Goldfish.Core;
using SkiaSharp;

namespace Goldfish.Tests;

/// <summary>假資料：格式和手機上傳的一樣。</summary>
static class Sample
{
    static string U(int n) => $"AAAAAAAA-0000-4000-8000-{n:000000000000}";
    public static readonly string Film = U(100), PdfNote = U(101), Report = U(200), FilmProject = U(300);
    static string Day(int offset, string time = "00:00") => new DateTimeOffset(DateTime.Parse($"2026-12-21T{time}").AddDays(offset), TimeSpan.FromHours(8)).UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'");

    public static void Fill(Records r, string files)
    {
        void Put(string kind, string id, JsonObject o) { o["id"] = id; r.Set(kind, id, o.ToJsonString()); }
        string[] drawers = ["期限|alarm|red", "想去想吃|steaming_bowl|orange", "拍片|clapper|orange", "技巧|magic_wand|teal", "靈感|light_bulb|purple", "草稿|memo|gray", "要買|shopping_bags|green"];
        for (var i = 0; i < drawers.Length; i++) { var p = drawers[i].Split('|'); Put("drawer", U(i + 1), new() { ["name"] = p[0], ["icon"] = "emoji:" + p[1], ["colorKey"] = p[2], ["sortIndex"] = i }); }
        string[] lists = ["學校|graduation|blue", "拍片|clapper|orange", "生活|house|green"];
        for (var i = 0; i < lists.Length; i++) { var p = lists[i].Split('|'); Put("list", U(i + 20), new() { ["name"] = p[0], ["icon"] = "emoji:" + p[1], ["colorKey"] = p[2], ["sortIndex"] = i }); }

        JsonObject Ms(int id, string t, int day, bool done, bool tentative = false) => new() { ["id"] = U(id), ["title"] = t, ["date"] = Day(day), ["hasTime"] = false, ["done"] = done, ["tentative"] = tentative, ["icon"] = "", ["noteID"] = id == 302 ? Film : null };
        Put("project", U(300), new() { ["name"] = "期末短片", ["icon"] = "emoji:clapper", ["colorKey"] = "orange", ["kindRaw"] = "film", ["startDate"] = Day(5), ["startLabel"] = "開拍", ["deadline"] = Day(16), ["deadlineLabel"] = "交片", ["finished"] = false, ["createdAt"] = Day(-20),
            ["milestones"] = new JsonArray(Ms(301, "劇本定稿", -8, true), Ms(302, "交機位圖＋分鏡", -2, false), Ms(303, "勘景", 2, false, true), Ms(304, "拍攝日", 5, false), Ms(305, "粗剪", 11, false)) });
        Put("project", U(310), new() { ["name"] = "統計期末報告", ["icon"] = "emoji:chart", ["colorKey"] = "blue", ["kindRaw"] = "course", ["deadline"] = Day(9), ["deadlineLabel"] = "交件", ["finished"] = false, ["createdAt"] = Day(-30), ["milestones"] = new JsonArray() });

        void Todo(int id, string t, int? day, string? time = null, int? list = null, bool done = false, bool flag = false, string rule = "none", int? project = null, string notes = "") =>
            Put("todo", U(id), new() { ["title"] = t, ["dueDate"] = day is { } d ? Day(d, time ?? "00:00") : null, ["hasTime"] = time is not null, ["listID"] = list is { } l ? U(l) : null, ["isDone"] = done, ["doneAt"] = done ? Day(-1) : null, ["isFlagged"] = flag, ["repeatRule"] = rule, ["projectID"] = project is { } p ? U(p) : null, ["notes"] = notes, ["showInCalendar"] = true, ["createdAt"] = Day(-5), ["sortIndex"] = id,
                ["subtasksData"] = id == 200 ? Convert.ToBase64String(Encoding.UTF8.GetBytes("""[{"id":"X","title":"跑回歸分析","done":true},{"id":"Y","title":"寫結論","done":false}]""")) : null });
        Todo(200, "交統計報告", 0, "17:00", 20, flag: true, notes: "上傳到 TronClass，檔名要有學號");
        Todo(201, "買柔光罩", 0, null, 21, project: 300);
        Todo(202, "還圖書館的書", -3, null, 20);
        Todo(203, "交週報", 1, "09:00", 20, rule: "weekly:2");
        Todo(204, "跟阿哲勘頂樓，帶測光表和捲尺，順便確認電源插座的位置還有電梯可不可以運器材", 2, "15:00", 21, project: 300);
        Todo(205, "整理房間", null, null, 22);
        Todo(206, "訂聖誕餐廳", 3, null, 22);
        Todo(207, "聖誕節", 4); Todo(208, "交換禮物", 4, "19:00", 22); Todo(209, "看展", 4, "14:00", 22); Todo(210, "寄包裹", 4, null, 22); Todo(211, "繳電話費", 4, null, 22);
        Todo(212, "洗衣服", -1, null, 22, done: true);

        void Note(string id, string text, int? drawer, JsonArray? blocks = null, int age = 1, Action<JsonObject>? more = null)
        {
            var o = new JsonObject { ["text"] = text, ["kindRaw"] = "text", ["photoFileNames"] = new JsonArray(), ["createdAt"] = Day(-age), ["updatedAt"] = Day(-age, "21:30"), ["drawerID"] = drawer is { } d ? U(d) : null, ["convertedToTodo"] = false, ["visited"] = false, ["isScript"] = false, ["pinned"] = false, ["archived"] = false, ["pdfPages"] = 0 };
            if (blocks is not null) o["blocksData"] = Convert.ToBase64String(Encoding.UTF8.GetBytes(blocks.ToJsonString()));
            more?.Invoke(o);
            Put("note", id, o);
        }
        static JsonObject B(string type, string text = "", Action<JsonObject>? more = null) { var b = new JsonObject { ["id"] = Guid.NewGuid().ToString(), ["type"] = type, ["text"] = text }; more?.Invoke(b); return b; }
        static JsonObject Item(string kind, double x, double y, double rot = 0, string label = "", string? icon = null) => new() { ["id"] = Guid.NewGuid().ToString(), ["kind"] = kind, ["x"] = x, ["y"] = y, ["rotation"] = rot, ["label"] = label, ["icon"] = icon };
        static JsonObject Plan() => new()
        {
            ["items"] = new JsonArray(Item("camera", .2, .75, -35, "A 機"), Item("camera", .8, .8, 215, "B 機"), Item("actor", .45, .4, 0, "小美"), Item("actor", .6, .45, 0, "阿哲"), Item("light", .3, .15, 0, "300d"), Item("prop", .55, .65, 0, "桌子"), Item("arrow", .7, .25, 20), Item("text", .5, .08, 0, "頂樓 夜"), Item("custom", .88, .3, 0, "麥克風", "emoji:microphone")),
            ["strokes"] = new JsonArray(new JsonObject { ["colorKey"] = "red", ["points"] = new JsonArray(.35, .55, .5, .7, .65, .55) is var a ? new JsonArray([.. Enumerable.Range(0, 3).Select(i => (JsonNode)new JsonArray(a[i * 2]!.DeepClone(), a[i * 2 + 1]!.DeepClone()))]) : null }),
        };
        static JsonObject Frame(string shot, string caption) => new() { ["id"] = Guid.NewGuid().ToString(), ["shot"] = shot, ["caption"] = caption, ["plan"] = Plan() };
        Note(Film, "期末短片 企劃\n三場戲", 3, new JsonArray(
            B("text", "三場戲、兩個場景（宿舍、頂樓）。12/26 拍攝。"), B("h2", "器材單"),
            B("gear", "FX3 ＋ 24-70", b => b["gear"] = new JsonObject { ["status"] = "packed" }), B("gear", "Aputure 300d", b => b["gear"] = new JsonObject { ["ownership"] = "borrow", ["lender"] = "系上" }),
            B("todo", "無線麥 ×2"), B("todo", "買電池", b => { b["checked"] = true; b["price"] = 120; b["qty"] = 2; }),
            B("callout", "頂樓 22:00 後不能出聲"), B("h2", "機位圖"), B("cameraPlan", "第 3 場", b => b["plan"] = Plan()),
            B("storyboard", "", b => b["frames"] = new JsonArray(Frame("中景", "小美推開鐵門"), Frame("特寫", "手抓著欄杆"), Frame("全景", "兩人對望"))),
            B("table", "", b => b["rows"] = new JsonArray(new JsonArray("場", "地點", "時間"), new JsonArray("1", "宿舍", "日"), new JsonArray("3", "頂樓", "夜"))),
            B("text", "重點：光線要暗", b => { b["bold"] = true; b["highlight"] = true; b["colorKey"] = "yellow"; }), B("bullet", "先拍頂樓"), B("divider"),
            B("noteRef", "", b => b["refID"] = PdfNote), B("link", "參考影片", b => b["url"] = "https://example.com/v"), B("image", "", b => b["photo"] = "p1.jpg"),
            B("scene", "第 3 場 外景 頂樓 夜"), B("action", "風很大。小美站在欄杆邊。"), B("character", "阿哲"), B("dialogue", "妳怎麼在這裡？"), B("transition", "切至"),
            B("audio", "課堂錄音", b => b["duration"] = 754.2), B("未來的區塊")), more: o => { o["projectID"] = U(300); o["pinned"] = true; });
        Note(PdfNote, "期末短片 劇本 v3", 3, age: 2, more: o => { o["kindRaw"] = "pdf"; o["pdfFileName"] = "s.pdf"; o["pdfPages"] = 3; o["projectID"] = U(300); });
        Note(U(102), "https://www.threads.net/x\n招牌是肉桂捲，週末人很多", 2, age: 3, more: o => { o["kindRaw"] = "url"; o["urlString"] = "https://www.threads.net/x"; o["linkTitle"] = "赤峰街 巷弄咖啡"; o["sourceName"] = "Threads"; o["photoFileNames"] = new JsonArray("p1.jpg"); });
        Note(U(103), "達文西 膚色調光\nQualifier 選膚色、柔化 2、Hue vs Sat 降飽和，最後用 Power Window 把臉框起來單獨拉亮", 4, age: 20);
        Note(U(104), "聖誕禮物清單", 7, new JsonArray(B("todo", "香氛蠟燭"), B("todo", "底片相機"), B("todo", "圍巾")), 4);
        Note(U(105), "TronClass 公告截圖", 1, age: 5, more: o => o["photoFileNames"] = new JsonArray("missing.jpg"));
        Note(U(106), "鏡頭靈感：鏡子反射\n兩人在電梯鏡子裡對話，只拍倒影", 5, age: 30);
        for (var i = 0; i < 12; i++) Note(U(110 + i), $"草稿 {i + 1}\n先記著", 6, age: 6 + i);

        using (var bmp = new SKBitmap(1200, 800))
        {
            using var c = new SKCanvas(bmp);
            using var paint = new SKPaint { Shader = SKShader.CreateLinearGradient(new(0, 0), new(1200, 800), [new SKColor(0xff8a5a2a), new SKColor(0xff3a2010)], SKShaderTileMode.Clamp) };
            c.DrawRect(0, 0, 1200, 800, paint);
            using var f = File.Create(Path.Combine(files, "p1.jpg"));
            bmp.Encode(f, SKEncodedImageFormat.Jpeg, 85);
        }
        using (var pdf = SKDocument.CreatePdf(Path.Combine(files, "s.pdf")))
            for (var i = 1; i <= 3; i++)
            {
                var c = pdf.BeginPage(595, 842);
                using var font = new SKFont(SKTypeface.Default, 40);
                using var paint = new SKPaint { Color = SKColors.Black };
                c.DrawText($"Page {i}", 80, 120, font, paint);
                pdf.EndPage();
            }
    }
}
