using System.Diagnostics;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Presenters;
using Avalonia.Controls.Primitives;
using Avalonia.Data;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform;
using Avalonia.Styling;
using Avalonia.Themes.Fluent;
using Avalonia.Threading;
using Goldfish.Core;

namespace Goldfish;

/// <summary>共用的顏色、字、按鈕、圖示、照片。</summary>
static class Ui
{
    public static IBrush C(string hex) => Brush.Parse(hex);
    public static readonly IBrush Bg = C("#202020"), Side = C("#1c1c1c"), Bar = C("#1a1a1a"), Card = C("#2a2a2a"), Input = C("#2b2b2b"), Raised = C("#363636"),
        Line = C("#2e2e2e"), Text = C("#f2f2f2"), Soft = C("#c8c8c8"), Dim = C("#9a9a9a"), Accent = C("#ff9f0a"), AccentSoft = C("#3a2a10"), AccentText = C("#ffcf86"), Red = C("#ff6961"), Green = C("#30d158");

    public static Color DrawerColor(string? key) => key switch
    {
        "red" => Color.FromRgb(255, 69, 59), "orange" => Color.FromRgb(255, 158, 10), "yellow" => Color.FromRgb(255, 214, 10),
        "green" => Color.FromRgb(48, 209, 89), "teal" => Color.FromRgb(64, 199, 224), "blue" => Color.FromRgb(10, 133, 255),
        "purple" => Color.FromRgb(191, 89, 242), "pink" => Color.FromRgb(255, 56, 94), _ => Color.FromRgb(153, 153, 163),
    };
    public static IBrush Tint(string? key, double opacity = 1) => new SolidColorBrush(DrawerColor(key), opacity);

    public static void AddStyles(Application app)
    {
        app.Styles.Add(new FluentTheme { Palettes = { [ThemeVariant.Dark] = new ColorPaletteResources { Accent = Color.Parse("#ff9f0a") } } });
        // 輸入框預設是全黑底白框，太刺眼；改成跟卡片同一系列的灰
        foreach (var kind in new[] { "TextControl", "ComboBox" })
            foreach (var state in new[] { "", "PointerOver", "Focused", "Pressed" })
            {
                app.Resources[$"{kind}Background{state}"] = Input;
                app.Resources[$"{kind}BorderBrush{state}"] = state == "Focused" ? Accent : C("#444444");
            }
        app.Resources["TextControlPlaceholderForeground"] = app.Resources["TextControlPlaceholderForegroundPointerOver"] = app.Resources["TextControlPlaceholderForegroundFocused"] = C("#b8b8b8");
        app.Resources["TextControlBorderThemeThicknessFocused"] = new Thickness(1.5);
        app.Resources["ExpanderHeaderBackground"] = app.Resources["ExpanderHeaderBackgroundPointerOver"] = app.Resources["ExpanderHeaderBackgroundPressed"] = Card;
        app.Resources["ExpanderContentBackground"] = C("#252525");
        app.Resources["ExpanderHeaderBorderBrush"] = app.Resources["ExpanderContentBorderBrush"] = C("#383838");
        Style Flat(Func<Selector, Selector> s, IBrush bg, IBrush? border = null)
        {
            var st = new Style(x => s(x.OfType<Button>().Class("flat")).Template().OfType<ContentPresenter>());
            st.Setters.Add(new Setter(ContentPresenter.BackgroundProperty, bg));
            st.Setters.Add(new Setter(ContentPresenter.BorderBrushProperty, border ?? Brushes.Transparent));
            st.Setters.Add(new Setter(ContentPresenter.ForegroundProperty, Text));
            return st;
        }
        app.Styles.Add(Flat(x => x.Class(":pointerover"), C("#14ffffff")));
        app.Styles.Add(Flat(x => x.Class(":pressed"), C("#22ffffff")));
        app.Styles.Add(Flat(x => x.Class("on"), C("#2f2f2f")));
        // 卡片類按鈕有自己的底色，滑過去只亮一點
        foreach (var state in new[] { ":pointerover", ":pressed" })
        {
            var st = new Style(x => x.OfType<Button>().Class("solid").Class(state).Template().OfType<ContentPresenter>());
            st.Setters.Add(new Setter(ContentPresenter.BackgroundProperty, new TemplateBinding(TemplatedControl.BackgroundProperty)));
            st.Setters.Add(new Setter(ContentPresenter.ForegroundProperty, new TemplateBinding(TemplatedControl.ForegroundProperty)));
            st.Setters.Add(new Setter(Visual.OpacityProperty, 0.86));
            app.Styles.Add(st);
        }
        var box = new Style(x => x.OfType<TextBox>());
        box.Setters.Add(new Setter(TextBox.SelectionBrushProperty, C("#805a3a10")));
        app.Styles.Add(box);
    }

    public static TextBlock T(string text, double size = 13, IBrush? color = null, bool bold = false, bool wrap = false) => new()
    {
        Text = text, FontSize = size, Foreground = color ?? Text, FontWeight = bold ? FontWeight.SemiBold : FontWeight.Normal,
        TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap, TextTrimming = wrap ? TextTrimming.None : TextTrimming.CharacterEllipsis,
        VerticalAlignment = VerticalAlignment.Center,
    };
    /// <summary>可以選取複製的內文。</summary>
    public static SelectableTextBlock Sel(string text, double size = 15, IBrush? color = null, bool bold = false) => new()
    {
        Text = text, FontSize = size, Foreground = color ?? C("#e0e0e0"), FontWeight = bold ? FontWeight.SemiBold : FontWeight.Normal, TextWrapping = TextWrapping.Wrap,
        LineHeight = size * 1.6, SelectionBrush = C("#805a3a10"), Cursor = new Cursor(StandardCursorType.Ibeam),
    };

    public static StackPanel V(double gap, params Control?[] c) => Stack(Orientation.Vertical, gap, c);
    public static StackPanel H(double gap, params Control?[] c) => Stack(Orientation.Horizontal, gap, c);
    static StackPanel Stack(Orientation o, double gap, Control?[] c)
    {
        var p = new StackPanel { Orientation = o, Spacing = gap };
        foreach (var x in c) if (x is not null) p.Children.Add(x);
        return p;
    }
    /// <summary>左、中（會縮）、右 一列。</summary>
    public static Grid Row(Control? left, Control? middle, Control? right = null, double gap = 10)
    {
        // 沒有的那格不留間距
        var g = new Grid { ColumnSpacing = gap };
        void Put(Control? c, GridLength w) { if (c is null) return; Grid.SetColumn(c, g.ColumnDefinitions.Count); g.ColumnDefinitions.Add(new(w)); g.Children.Add(c); }
        Put(left, GridLength.Auto); Put(middle, GridLength.Star); Put(right, GridLength.Auto);
        return g;
    }
    public static Border Box(Control? child, IBrush? bg = null, double radius = 10, Thickness? pad = null) =>
        new() { Child = child, Background = bg ?? Card, CornerRadius = new(radius), Padding = pad ?? new(14) };
    public static T With<T>(this T c, Action<T> f) where T : Control { f(c); return c; }

    public static Button Btn(object content, Action click, IBrush? bg = null, IBrush? fg = null, Thickness? pad = null, double radius = 8, string? tip = null)
    {
        var b = new Button
        {
            Content = content is string s ? new TextBlock { Text = s, FontSize = 13, FontWeight = bg == Accent ? FontWeight.SemiBold : FontWeight.Normal } : content, Padding = pad ?? new(12, 6), CornerRadius = new(radius), BorderThickness = new(0),
            Background = bg ?? Brushes.Transparent, Foreground = fg ?? Text, HorizontalContentAlignment = HorizontalAlignment.Center, Cursor = new Cursor(StandardCursorType.Hand),
        };
        b.Classes.Add(bg is null ? "flat" : "solid");
        if (tip is not null) ToolTip.SetTip(b, tip);
        // 卡片裡面還有勾選鈕：標成處理過，外層卡片就不會也被點到
        b.Click += (_, e) => { e.Handled = true; click(); };
        return b;
    }
    public static Button Primary(string text, Action click) => Btn(text, click, Accent, C("#111111"), new(16, 7));
    public static Button Grey(string text, Action click) => Btn(text, click, Raised);
    /// <summary>整張卡片可以點。</summary>
    public static Button CardBtn(Control child, Action click, IBrush? bg = null, Thickness? pad = null, double radius = 12) =>
        // 照片貼齊邊的卡片要自己把圓角外面切掉
        Btn(pad == new Thickness(0) ? new Border { Child = child, CornerRadius = new(radius), ClipToBounds = true } : child, click, bg ?? Card, pad: pad ?? new(14), radius: radius).With(b =>
        {
            b.HorizontalAlignment = HorizontalAlignment.Stretch;
            b.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            b.VerticalContentAlignment = VerticalAlignment.Top;
            b.ClipToBounds = true;
        });
    public static Button Chip(Control content, bool on, Action click) =>
        Btn(content, click, on ? C("#f2f2f2") : C("#2f2f2f"), on ? C("#111111") : Soft, new(12, 5), 99);
    public static Border Tag(string text, IBrush? bg = null, IBrush? fg = null) => new()
    {
        Background = bg ?? AccentSoft, CornerRadius = new(99), Padding = new(9, 2), Child = T(text, 11.5, fg ?? AccentText), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center,
    };

    public static TextBox Field(string placeholder, bool multi = false, double size = 14) => new()
    {
        PlaceholderText = placeholder, FontSize = size, AcceptsReturn = multi, TextWrapping = multi ? TextWrapping.Wrap : TextWrapping.NoWrap, Padding = new(12, 9), CornerRadius = new(10),
        VerticalContentAlignment = multi ? VerticalAlignment.Top : VerticalAlignment.Center,
    };

    /// <summary>圓形勾選。</summary>
    public static Control Check(bool on, Action? toggle, IBrush? color = null, string? tip = null)
    {
        var c = color ?? Accent;
        var mark = new Panel { Width = 20, Height = 20 };
        mark.Children.Add(new Avalonia.Controls.Shapes.Ellipse { Stroke = on ? c : C("#8e8e93"), StrokeThickness = 1.6, Fill = on ? c : Brushes.Transparent });
        if (on) mark.Children.Add(new Avalonia.Controls.Shapes.Path { Data = Geometry.Parse("M5.5,10.5 L8.7,13.6 L14.5,7"), Stroke = C("#111111"), StrokeThickness = 2, StrokeLineCap = PenLineCap.Round });
        if (toggle is null) { mark.Opacity = 0.6; mark.VerticalAlignment = VerticalAlignment.Center; mark.Margin = new(4); if (tip is not null) ToolTip.SetTip(mark, tip); return mark; }
        var b = Btn(mark, toggle, pad: new(4), radius: 99, tip: tip);
        b.VerticalAlignment = VerticalAlignment.Center;
        Avalonia.Automation.AutomationProperties.SetName(b, on ? "取消完成" : "完成");
        return b;
    }

    public static Control? PendingTag(PendingState p) => p switch
    {
        PendingState.Waiting => Tag("等手機收", C("#1f3550"), C("#a8d4ff")).With(t => ToolTip.SetTip(t, "已經記下來了，手機打開金魚腦後才會真的改")),
        PendingState.NeedsConfirm => Tag("等手機確認").With(t => ToolTip.SetTip(t, "請在手機金魚腦的今日頁按確認")),
        _ => null,
    };

    static readonly Dictionary<string, Bitmap?> bundled = [];
    static Bitmap? Bundled(string name)
    {
        if (bundled.TryGetValue(name, out var b)) return b;
        var uri = new Uri($"avares://Goldfish/Icons/{name}.png");
        return bundled[name] = name.All(ch => char.IsAsciiLetterOrDigit(ch) || ch == '_') && AssetLoader.Exists(uri) ? new Bitmap(AssetLoader.Open(uri)) : null;
    }
    /// <summary>手機的圖示字串（emoji:、app:、img:；其他是蘋果系統符號，電腦沒有，用書籤代替）。</summary>
    public static Control Icon(Model m, string? r, double size = 18)
    {
        r ??= "";
        var img = new Image { Width = size, Height = size, VerticalAlignment = VerticalAlignment.Center };
        RenderOptions.SetBitmapInterpolationMode(img, BitmapInterpolationMode.HighQuality);
        if (r.StartsWith("img:")) _ = Load(img, m, "Icons/" + r[4..], 192);
        img.Source = r.StartsWith("emoji:") ? Bundled("e_" + r[6..]) : r.StartsWith("app:") ? Bundled("a_" + r[4..]) : null;
        if (img.Source is null && !r.StartsWith("img:")) img.Source = Bundled("e_bookmark_tabs");
        return img;
    }

    static readonly Dictionary<string, WeakReference<Bitmap>> photos = [];
    static async Task<bool> Load(Image img, Model m, string path, int width)
    {
        var key = path + "@" + width;
        if (photos.TryGetValue(key, out var w) && w.TryGetTarget(out var hit)) { img.Source = hit; return true; }
        var file = await m.Sync.File(path);
        if (file is null) return false;
        try
        {
            var bmp = await Task.Run(() => { using var s = File.OpenRead(file); return width > 0 ? Bitmap.DecodeToWidth(s, width) : new Bitmap(s); });
            photos[key] = new(bmp);
            img.Source = bmp;
            return true;
        }
        catch (Exception e) when (e is IOException or ArgumentException or InvalidOperationException or NullReferenceException) { return false; }
    }
    /// <summary>照片（先抓，抓到才出現；還沒上傳就寫一行字）。thumb＝用手機做好的縮圖。</summary>
    public static Control Photo(Model m, string name, bool thumb, double height = double.NaN, Action? click = null)
    {
        var img = new Image { Stretch = thumb ? Stretch.UniformToFill : Stretch.Uniform, HorizontalAlignment = thumb ? HorizontalAlignment.Stretch : HorizontalAlignment.Left };
        RenderOptions.SetBitmapInterpolationMode(img, BitmapInterpolationMode.HighQuality);
        var hint = T("", 12, Dim).With(t => t.HorizontalAlignment = HorizontalAlignment.Center);
        var p = new Panel { Background = C("#262626"), Height = height, MinHeight = 60, ClipToBounds = true, Children = { hint, img } };
        async void Go()
        {
            var ok = (thumb && await Load(img, m, "Photos/t_" + name, 480)) || await Load(img, m, "Photos/" + name, thumb ? 480 : 1600);
            if (ok) { p.MinHeight = 0; if (!thumb) p.Background = Brushes.Transparent; }
            else hint.Text = "照片還沒從手機上傳";
        }
        Go();
        if (click is null) return p;
        p.Cursor = new Cursor(StandardCursorType.Hand);
        p.PointerPressed += (_, e) => { if (e.GetCurrentPoint(p).Properties.IsLeftButtonPressed) { e.Handled = true; click(); } };
        return p;
    }

    /// <summary>只開 http／https，其他連結（可能會執行程式）一律不開。</summary>
    public static void OpenUrl(string? url)
    {
        if (Uri.TryCreate(url, UriKind.Absolute, out var u) && u.Scheme is "http" or "https") Shell(u.AbsoluteUri);
    }
    public static void Shell(string target)
    {
        try { Process.Start(new ProcessStartInfo(target) { UseShellExecute = true })?.Dispose(); }
        catch (System.ComponentModel.Win32Exception) { }
    }

    public static ScrollViewer Scroll(Control c) => new() { Content = c, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
    public static string Weekday(DateTime d) => "星期" + "一二三四五六日"[Agenda.IsoWeekday(d) - 1];

    /// <summary>行事的一列：勾選＋名稱＋日期。</summary>
    public static Control AgendaRow(Model m, Agenda.Item i, Action<Agenda.Item> open, bool showDate)
    {
        var today = Clock.Today;
        Action? toggle = i switch
        {
            { Todo: { IsNew: false } t } => () => m.SetDone(t, !t.IsDone),
            { Milestone: { } ms } => () => m.SetDone(ms, !ms.Done),
            _ => null,
        };
        var late = !i.Done && i.Date.Date < today;
        var when = showDate ? Agenda.DueText(i.Date, i.HasTime, today) : i.HasTime ? i.Date.ToString("HH:mm") : i.Kind switch { Agenda.Kind.Deadline => "期限", Agenda.Kind.Milestone => "里程碑", _ => "" };
        var title = T(i.Title, 14, i.Done ? Dim : Text);
        if (i.Done) title.TextDecorations = TextDecorations.Strikethrough;
        var body = V(2, title, i.Subtitle is null ? null : T(i.Subtitle, 11.5, Dim));
        var check = i.Kind == Agenda.Kind.Deadline ? new Border { Width = 28, Child = Icon(m, i.Project!.Icon, 20) } : Check(i.Done, toggle, i.ColorKey is null ? Accent : Tint(i.ColorKey), toggle is null ? "手機收到後就能打勾" : null);
        var right = H(8, PendingTag(i.Todo?.Pending ?? i.Milestone?.Pending ?? PendingState.None), T(when, 12, late ? Red : Dim));
        return CardBtn(Row(check, body, right), () => open(i), pad: new(8, 7, 14, 7), radius: 10);
    }
}
