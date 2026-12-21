using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using Goldfish.Core;

namespace Goldfish;

/// <summary>快速記一筆：在任何程式裡按 Ctrl+Shift+Space 跳出來，Enter 存、Esc 收起。</summary>
sealed class QuickWindow : Window
{
    readonly Model model;
    readonly TextBox input = Ui.Field("記點什麼…（Shift+Enter 換行）", true, 17);
    readonly StackPanel kinds = new() { Orientation = Orientation.Horizontal, Spacing = 6 };
    readonly ComboBox place = new() { MinWidth = 150 }, project = new() { MinWidth = 140 };
    readonly TextBlock hint = Ui.T("", 12, Ui.AccentText);
    /// <summary>null＝看內容自動決定。</summary>
    bool? forced;
    bool todoMode;

    public QuickWindow(Model model)
    {
        this.model = model;
        Title = "快速記一筆";
        Width = 640; SizeToContent = SizeToContent.Height;
        WindowDecorations = WindowDecorations.None;
        CanResize = false; ShowInTaskbar = false; Topmost = true;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        TransparencyLevelHint = [WindowTransparencyLevel.Transparent];
        Background = Brushes.Transparent;
        input.MaxHeight = 260;
        input.BorderThickness = new(0);
        input.Text = model.Store.Drafts.GetValueOrDefault("quick");
        Content = new Border
        {
            Background = Ui.C("#f8202020"), BorderBrush = Ui.C("#4a4a4a"), BorderThickness = new(1), CornerRadius = new(12), Padding = new(14),
            Child = Ui.V(10, Ui.Row(null, Ui.T("快速記一筆", 12, Ui.Dim), Ui.T("Enter 存 · Esc 收起", 12, Ui.Dim)), input, Ui.Row(kinds, hint, Ui.H(8, place, project))),
        };
        input.TextChanged += (_, _) =>
        {
            if (string.IsNullOrEmpty(input.Text)) model.Store.Drafts.Remove("quick"); else model.Store.Drafts["quick"] = input.Text;
            Update();
        };
        // 要搶在輸入框換行之前處理；注音選字時的 Enter 不會是 Key.Enter，不會誤存
        AddHandler(KeyDownEvent, (_, e) =>
        {
            if (e.Key == Key.Escape) { e.Handled = true; Dismiss(); }
            else if (e.Key == Key.Enter && e.KeyModifiers is KeyModifiers.None or KeyModifiers.Control && input.IsKeyboardFocusWithin) { e.Handled = true; Save(); }
        }, Avalonia.Interactivity.RoutingStrategies.Tunnel);
        Closing += (_, e) => { if (e.CloseReason == WindowCloseReason.WindowClosing) { e.Cancel = true; Dismiss(); } };
        Reset();
    }

    public void Popup()
    {
        if (IsVisible) { Dismiss(); return; }
        Reset();
        Show();
        Activate();
        if (OperatingSystem.IsWindows() && TryGetPlatformHandle() is { } h) Native.SetForegroundWindow(h.Handle);
        Dispatcher.UIThread.Post(() => { input.Focus(); input.CaretIndex = input.Text?.Length ?? 0; });
    }
    void Dismiss() { model.Store.SaveDrafts(); Hide(); }

    void Reset()
    {
        forced = null;
        project.ItemsSource = new[] { "不放進專案" }.Concat(model.View.Projects.Where(p => !p.Finished).Select(p => p.Name)).ToList();
        project.SelectedIndex = 0;
        todoMode = false;
        FillPlaces();
        Update();
    }
    void FillPlaces()
    {
        place.ItemsSource = todoMode ? new[] { "清單：不指定" }.Concat(model.View.Lists.Select(l => l.Name)).ToList() : new[] { "抽屜：自動分" }.Concat(model.View.Drawers.Select(d => d.Name)).ToList();
        place.SelectedIndex = 0;
    }

    void Update()
    {
        var p = TodoInput.Parse(input.Text ?? "", Clock.Now);
        var want = forced ?? ((p.Date is not null || p.ListName is not null || p.Flagged) && input.Text?.Contains('\n') != true);
        if (want != todoMode) { todoMode = want; FillPlaces(); }
        kinds.Children.Clear();
        kinds.Children.Add(Ui.Chip(Ui.T("待辦", 12, todoMode ? Ui.C("#111111") : Ui.Soft), todoMode, () => { forced = true; Update(); input.Focus(); }));
        kinds.Children.Add(Ui.Chip(Ui.T("筆記", 12, todoMode ? Ui.Soft : Ui.C("#111111")), !todoMode, () => { forced = false; Update(); input.Focus(); }));
        hint.Text = todoMode && p.Date is { } d ? Agenda.DueText(d, p.HasTime, Clock.Today) + (p.Repeat == "none" ? "" : "　" + TodoInput.RepeatLabel(p.Repeat)) : "";
    }

    void Save()
    {
        if (string.IsNullOrWhiteSpace(input.Text)) { Dismiss(); return; }
        var where = place.SelectedIndex > 0 ? (string)place.SelectedItem! : null;
        var proj = project.SelectedIndex > 0 ? (string)project.SelectedItem! : null;
        if (todoMode) model.AddTodo(input.Text, where, proj); else model.AddNote(input.Text, where, proj);
        input.Text = "";
        Dismiss();
    }
}
