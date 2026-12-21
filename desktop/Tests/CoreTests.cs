using System.Text;
using Goldfish.Core;
using Xunit;

namespace Goldfish.Tests;

public class CoreTests
{
    static readonly DateTime Now = new(2026, 12, 21, 14, 0, 0);   // 週一

    [Theory]
    [InlineData("明天下午三點 跟阿哲勘頂樓", "2026-12-22T15:00")]
    [InlineData("週五前交統計報告", "2026-12-25")]
    [InlineData("下週三下午3點開會", "2026-12-30T15:00")]
    [InlineData("12/25 聖誕節", "2026-12-25")]
    [InlineData("1/5 開學", "2027-01-05")]
    [InlineData("12/8 劇本", "2026-12-08")]
    [InlineData("2027年1月16日 交片", "2027-01-16")]
    [InlineData("晚上8點半 看片", "2026-12-21T20:30")]
    [InlineData("早上9點 起床", "2026-12-22T09:00")]
    [InlineData("三天後 還書", "2026-12-24")]
    [InlineData("這一點很重要", "")]
    [InlineData("買牛奶", "")]
    [InlineData("13/45 亂寫", "")]
    public void ParsesDatesLikePhone(string text, string want)
    {
        var r = DateParser.Parse(text, Now);
        Assert.Equal(want, Clock.Api(r?.Date, r?.HasTime ?? false));
    }

    [Theory]
    [InlineData("每週一 9點交週報 #學校 !", "每週一 9點交週報", "2026-12-28T09:00", "weekly:1", "學校", true)]
    [InlineData("每天 吃維他命", "每天 吃維他命", "2026-12-21", "daily", null, false)]
    [InlineData("每月5號 繳房租", "每月5號 繳房租", "2027-01-05", "monthly", null, false)]
    [InlineData("平日早上8點 上班！", "平日早上8點 上班", "2026-12-22T08:00", "weekly:1,2,3,4,5", null, true)]
    public void ParsesTodoInput(string raw, string title, string due, string repeat, string? list, bool flagged)
    {
        var r = TodoInput.Parse(raw, Now);
        Assert.Equal((title, due, repeat, list, flagged), (r.Title, Clock.Api(r.Date, r.HasTime), r.Repeat, r.ListName, r.Flagged));
    }

    [Fact]
    public void BadBlockOnlyLosesThatBlock()
    {
        var json = """[{"id":"A","type":"text","text":"好"},{"type":"text","text":5},{"type":"brandNew","text":"新種類","x":[1]}]""";
        var bs = Block.Decode(Convert.ToBase64String(Encoding.UTF8.GetBytes(json)));
        Assert.Equal(["text", "unsupported", "brandNew"], bs.Select(b => b.Type));
        Assert.Equal("unsupported", Assert.Single(Block.Decode("不是base64")).Type);
    }

    [Fact]
    public void MonthGridStartsMonday()
    {
        var g = Agenda.MonthGrid(new DateTime(2026, 12, 9));
        Assert.Equal((new DateTime(2026, 11, 30), new DateTime(2027, 1, 3), 35), (g[0], g[^1], g.Count));
    }

    [Fact]
    public void CorruptFileIsKeptAside()
    {
        var dir = Directory.CreateTempSubdirectory("goldfish").FullName;
        File.WriteAllText(Path.Combine(dir, "ops.json"), "[{壞掉");
        Assert.Empty(new Store(dir).Ops);
        Assert.True(File.Exists(Path.Combine(dir, "ops.json.bad")));
        Directory.Delete(dir, true);
    }
}
