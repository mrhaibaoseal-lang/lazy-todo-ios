using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Goldfish.Core;

namespace Goldfish.Pages;

sealed class SettingsPage : Page
{
    readonly StackPanel body = new() { Spacing = 12, MaxWidth = 720, HorizontalAlignment = HorizontalAlignment.Left, Margin = new(40, 28, 40, 40) };
    readonly TextBox code = Ui.Field("6 位數配對碼", size: 24), name = Ui.Field("這台電腦的名稱"), server = Ui.Field("雲端網址", size: 13);
    readonly TextBlock pairError = Ui.T("", 13, Ui.Red, wrap: true);
    readonly Button pair;
    bool confirmUnpair, confirmReload;

    public SettingsPage(MainWindow win) : base(win)
    {
        code.Width = 220; code.LetterSpacing = 6; code.MaxLength = 9;
        name.Text = M.Store.Settings.DeviceName is { Length: > 0 } n ? n : Environment.MachineName;
        server.Text = M.Store.Settings.Server;
        pair = Ui.Primary("連線", Pair);
        code.KeyDown += (_, e) => { if (e.Key == Key.Enter) Pair(); };
        body.HorizontalAlignment = HorizontalAlignment.Stretch;
        Content = Ui.Scroll(body);
    }

    async void Pair()
    {
        if (!pair.IsEnabled) return;
        if (!Uri.TryCreate(server.Text?.Trim(), UriKind.Absolute, out var u) || u.Scheme != "https") { pairError.Text = "雲端網址要是 https:// 開頭"; return; }
        M.Store.Settings.Server = u.GetLeftPart(UriPartial.Authority);
        pair.IsEnabled = false; pairError.Text = "";
        var error = await M.Sync.Pair(code.Text ?? "", string.IsNullOrWhiteSpace(name.Text) ? Environment.MachineName : name.Text.Trim());
        pair.IsEnabled = true;
        pairError.Text = error ?? "";
        if (error is null) { code.Text = ""; await M.Sync.Sync(); }
    }

    static Control Line(string title, string? small, Control? right) =>
        Ui.Row(null, Ui.V(2, Ui.T(title, 13.5, wrap: true), small is null ? null : Ui.T(small, 12, Ui.Dim, wrap: true)), right).With(r => r.Margin = new(16, 11));
    static Border Group(params Control?[] rows)
    {
        var p = new StackPanel();
        foreach (var r in rows.OfType<Control>())
        {
            if (p.Children.Count > 0) p.Children.Add(new Border { Height = 1, Background = Ui.C("#333333") });
            p.Children.Add(r);
        }
        return Ui.Box(p, Ui.C("#282828"), pad: new(0));
    }
    static Control Head(string t) => Ui.T(t, 14, Ui.Soft, true).With(x => x.Margin = new(2, 10, 0, 0));
    static ToggleSwitch Switch(bool on, Action<bool> set)
    {
        var s = new ToggleSwitch { IsChecked = on, OnContent = "", OffContent = "", MinWidth = 0 };
        s.IsCheckedChanged += (_, _) => set(s.IsChecked == true);
        return s;
    }

    public override void Render()
    {
        // 正在打配對碼時不要重畫，會把游標弄掉
        if (body.IsKeyboardFocusWithin && (code.IsFocused || name.IsFocused || server.IsFocused) && M.Sync.State is SyncState.NotPaired or SyncState.Revoked && body.Children.Count > 0) return;
        foreach (var c in new Control[] { code, name, server, pairError, pair }) (c.Parent as Panel)?.Children.Remove(c);
        body.Children.Clear();
        body.Children.Add(Ui.T("設定與同步", 26, bold: true));
        var state = M.Sync.State;
        if (M.Store.Token is null || state == SyncState.Revoked)
        {
            if (state == SyncState.Revoked) body.Children.Add(Ui.Box(Ui.T("這台電腦已經在手機上被停用。看過的內容還在，用新的配對碼就能重新連線。", 13, Ui.C("#ffb3ae"), wrap: true), Ui.C("#3a1f1f")));
            body.Children.Add(Ui.Box(Ui.V(12,
                Ui.T("連到你的手機", 18, bold: true),
                Ui.T("1. 手機打開金魚腦 → 設定 → 電腦版，打開同步\n2. 按「產生配對碼」\n3. 把 6 個數字打在這裡（10 分鐘內有效）", 14, Ui.Soft, wrap: true).With(t => t.LineHeight = 24),
                Ui.H(10, code, pair), pairError,
                Ui.T("這台電腦的名稱（手機上會看到）", 12, Ui.Dim), name.With(n => { n.Width = 300; n.HorizontalAlignment = HorizontalAlignment.Left; }),
                new Expander { Header = Ui.T("進階：雲端網址", 12, Ui.Dim), Content = server }), pad: new(20)));
        }
        else
        {
            var (color, text) = state switch
            {
                SyncState.Syncing => (Ui.Green, "同步中…"), SyncState.Offline => (Ui.AccentText, "沒有網路"), SyncState.Error => (Ui.Red, "同步失敗：" + M.Sync.Error), _ => (Ui.Green, "已連線"),
            };
            var last = M.Store.LastSync is { } l ? $"電腦上次更新：{MainWindow.Ago(l)}" : "還沒更新過";
            var phone = M.Store.LastPhoneSync is { } ms ? $"手機上次上傳：{MainWindow.Ago(DateTimeOffset.FromUnixTimeMilliseconds(ms))}" : "手機還沒上傳過，請打開手機的金魚腦";
            body.Children.Add(Head("同步"));
            body.Children.Add(Group(
                Ui.Row(new Avalonia.Controls.Shapes.Ellipse { Width = 10, Height = 10, Fill = color }, Ui.V(2, Ui.T(text, 13.5, wrap: true), Ui.T(phone + "　" + last, 12, Ui.Dim, wrap: true)), Ui.Grey("立即同步", () => _ = M.Sync.Sync())).With(r => r.Margin = new(16, 11)),
                Line("這台電腦", M.Store.Settings.DeviceName, confirmUnpair
                    ? Ui.H(6, Ui.Btn("確定中斷", () => { confirmUnpair = false; M.Sync.Unpair(); Render(); }, Ui.C("#5a2320")), Ui.Grey("取消", () => { confirmUnpair = false; Render(); }))
                    : Ui.Grey("中斷連線", () => { confirmUnpair = true; Render(); })),
                Line("重新下載全部內容", "畫面和手機對不起來時用。還沒送出的修改會留著。", confirmReload
                    ? Ui.H(6, Ui.Grey("確定重新下載", () => { confirmReload = false; M.Sync.Reload(); }), Ui.Grey("取消", () => { confirmReload = false; Render(); }))
                    : Ui.Grey("重新下載", () => { confirmReload = true; Render(); })),
                Line("手機的資料是正本", "電腦新增和修改的東西，會在你下次打開手機的金魚腦時套用。", null)));
        }

        var ops = M.Sync.Ops;
        if (ops.Length > 0)
        {
            body.Children.Add(Head($"電腦上的修改（{ops.Length}）"));
            body.Children.Add(Group([.. ops.Reverse().Take(50).Select(o =>
            {
                var (s, b) = o switch
                {
                    { Failed: true } => ("沒有成功：" + (o.Detail ?? o.Status), "知道了"),
                    { Status: "awaitingConfirm" } => ("等你在手機的今日頁按確認", "不再顯示"),
                    { Sent: false } => ("還沒送出（有網路會自動送）", "取消這個修改"),
                    { AckedAt: not null } => ("手機收到了，等它上傳新內容", null),
                    _ => ("已送到雲端，等手機打開", (string?)null),
                };
                return Line(o.Label == "" ? "修改" : o.Label, s, b is null ? null : Ui.Grey(b, () => M.Sync.Remove(o)));
            })]));
        }

        body.Children.Add(Head("這台電腦"));
        body.Children.Add(Group(
            Line("快速記一筆", Native.HotkeyOk ? "在任何程式裡按 Ctrl＋Shift＋Space" : "Ctrl＋Shift＋Space 被別的程式用走了，先從右下角的圖示打開", null),
            Line("關閉視窗時留在右下角", "關掉的話，按 ✕ 就是完全結束，快速記一筆也不能用", Switch(M.Store.Settings.CloseToTray, v => { M.Store.Settings.CloseToTray = v; M.Store.SaveSettings(); })),
            OperatingSystem.IsWindows() ? Line("開機時自動啟動", "只待在右下角，不會跳出視窗", Switch(Native.StartWithWindows, v => Native.StartWithWindows = v)) : null));
        body.Children.Add(Head("快捷鍵"));
        body.Children.Add(Group(Line("Ctrl+N 新筆記　Ctrl+F 搜尋筆記　Ctrl+1–5 換分頁　F5 同步　Esc 關掉大圖", null, null)));
        body.Children.Add(Ui.T($"金魚腦電腦版 {typeof(SettingsPage).Assembly.GetName().Version?.ToString(3)} 試用版", 12, Ui.Dim).With(t => t.Margin = new(2, 8, 0, 0)));
    }
}
