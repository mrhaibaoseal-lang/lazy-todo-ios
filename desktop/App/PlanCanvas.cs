using System.Globalization;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Goldfish.Core;

namespace Goldfish;

/// <summary>機位圖／分鏡草圖，座標是 0–1 的比例，樣子照手機的 CameraPlanCanvas。</summary>
sealed class PlanCanvas(Model model, CameraPlan plan, double aspect) : Control
{
    static readonly Dictionary<string, (string Name, Color Color, string Glyph)> Kinds = new()
    {
        ["camera"] = ("攝影機", Color.FromRgb(10, 133, 255), "M-9,-6 h11 a2,2 0 0 1 2,2 v8 a2,2 0 0 1 -2,2 h-11 a2,2 0 0 1 -2,-2 v-8 a2,2 0 0 1 2,-2 z M6,-2 L11,-5 V5 L6,2 z"),
        ["actor"] = ("演員", Color.FromRgb(255, 158, 10), "M0,-9 a4,4 0 1 1 -0.01,0 z M-8,8 a8,7 0 0 1 16,0 z"),
        ["light"] = ("燈", Color.FromRgb(255, 214, 10), "M0,-9 a6,6 0 0 1 3,11 v2 h-6 v-2 a6,6 0 0 1 3,-11 z M-3,6 h6 v2 h-6 z"),
        ["prop"] = ("道具", Color.FromRgb(48, 209, 89), "M-8,-4 L0,-8 L8,-4 L0,0 z M-8,-2 L-1,1.5 V9 L-8,5.5 z M8,-2 L1,1.5 V9 L8,5.5 z"),
        ["arrow"] = ("箭頭", Colors.White, "M-11,-1.5 H4 V-6 L12,0 L4,6 V1.5 H-11 z"),
        ["text"] = ("文字", Color.FromRgb(191, 89, 242), ""),
    };

    protected override Size MeasureOverride(Size available)
    {
        var w = double.IsInfinity(available.Width) ? 480 : available.Width;
        if (!double.IsInfinity(available.Height)) w = Math.Min(w, available.Height * aspect);
        return new(w, w / aspect);
    }

    public override void Render(DrawingContext ctx)
    {
        double w = Bounds.Width, h = Bounds.Height;
        var rect = new Rect(0, 0, w, h);
        using var _ = ctx.PushClip(new RoundedRect(rect, 12));
        ctx.FillRectangle(new SolidColorBrush(Color.FromRgb(26, 26, 28)), rect);
        var grid = new Pen(new SolidColorBrush(Colors.White, 0.06));
        for (var i = 1; i < 8; i++) ctx.DrawLine(grid, new(w * i / 8, 0), new(w * i / 8, h));
        for (var i = 1; i < 6; i++) ctx.DrawLine(grid, new(0, h * i / 6), new(w, h * i / 6));

        // 小圖（分鏡格）裡的圖示跟著縮小
        var k = Math.Clamp(w / 480, 0.45, 1.6);
        foreach (var s in plan.Strokes)
        {
            var pts = s.Points.Where(p => p.Count >= 2).Select(p => new Point(p[0] * w, p[1] * h)).ToList();
            if (pts.Count < 2) continue;
            var pen = new Pen(s.ColorKey == "white" ? Brushes.White : Ui.Tint(s.ColorKey), 3 * k, lineCap: PenLineCap.Round, lineJoin: PenLineJoin.Round);
            ctx.DrawGeometry(null, pen, new PolylineGeometry(pts, false));
        }
        foreach (var it in plan.Items)
        {
            var at = new Point(it.X * w, it.Y * h);
            if (it.Kind == "custom")
            {
                var icon = (Ui.Icon(model, it.Icon, 40) as Image)?.Source;
                if (icon is not null) ctx.DrawImage(icon, new Rect(at.X - 20 * k, at.Y - 20 * k, 40 * k, 40 * k));
                Label(ctx, it.Label, at + new Point(0, 30 * k), Colors.White, 11 * k);
                continue;
            }
            var (_, color, glyph) = Kinds.GetValueOrDefault(it.Kind, Kinds["prop"]);
            if (it.Kind == "text") { Label(ctx, it.Label == "" ? "文字" : it.Label, at, Colors.White, 14 * k); continue; }
            using (ctx.PushTransform(Matrix.CreateScale(k, k) * Matrix.CreateRotation(it.Rotation * Math.PI / 180) * Matrix.CreateTranslation(at.X, at.Y)))
            {
                if (it.Kind != "arrow") ctx.DrawEllipse(new SolidColorBrush(color, 0.9), null, new Point(0, 0), 17, 17);
                ctx.DrawGeometry(it.Kind is "light" ? Brushes.Black : Brushes.White, null, Geometry.Parse(glyph));
            }
            Label(ctx, it.Label, at + new Point(0, 27 * k), Colors.White, 11 * k);
        }
    }

    static void Label(DrawingContext ctx, string text, Point center, Color color, double size)
    {
        if (text == "") return;
        var t = new FormattedText(text, CultureInfo.CurrentCulture, FlowDirection.LeftToRight, new Typeface(FontFamily.Default, weight: FontWeight.SemiBold), size, new SolidColorBrush(color));
        ctx.DrawText(t, new Point(center.X - t.Width / 2, center.Y - t.Height / 2));
    }
}
