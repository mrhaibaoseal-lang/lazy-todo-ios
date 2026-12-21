using System.Runtime.InteropServices;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform;

namespace Goldfish;

/// <summary>用 PDFium（Chrome 看 PDF 用的同一套）把頁面畫成圖片。PDFium 不能同時多條執行緒叫，所以全部排隊。</summary>
sealed partial class Pdf : IDisposable
{
    const string Lib = "pdfium";
    [LibraryImport(Lib)] private static partial void FPDF_InitLibrary();
    [LibraryImport(Lib, StringMarshalling = StringMarshalling.Utf8)] private static partial nint FPDF_LoadDocument(string path, string? password);
    [LibraryImport(Lib)] private static partial void FPDF_CloseDocument(nint doc);
    [LibraryImport(Lib)] private static partial int FPDF_GetPageCount(nint doc);
    [LibraryImport(Lib)] private static partial int FPDF_GetPageSizeByIndex(nint doc, int page, out double w, out double h);
    [LibraryImport(Lib)] private static partial nint FPDF_LoadPage(nint doc, int page);
    [LibraryImport(Lib)] private static partial void FPDF_ClosePage(nint page);
    [LibraryImport(Lib)] private static partial nint FPDFBitmap_CreateEx(int w, int h, int format, nint scan0, int stride);
    [LibraryImport(Lib)] private static partial int FPDFBitmap_FillRect(nint bmp, int x, int y, int w, int h, uint argb);
    [LibraryImport(Lib)] private static partial void FPDFBitmap_Destroy(nint bmp);
    [LibraryImport(Lib)] private static partial void FPDF_RenderPageBitmap(nint bmp, nint page, int x, int y, int w, int h, int rotate, int flags);

    static readonly Lock gate = new();
    static bool ready;
    nint doc;
    public Size[] Pages { get; }

    Pdf(nint doc)
    {
        this.doc = doc;
        Pages = new Size[FPDF_GetPageCount(doc)];
        for (var i = 0; i < Pages.Length; i++)
            Pages[i] = FPDF_GetPageSizeByIndex(doc, i, out var w, out var h) != 0 && w > 0 && h > 0 ? new(w, h) : new(595, 842);
    }

    public static Pdf? Open(string path)
    {
        lock (gate)
        {
            if (!ready) { FPDF_InitLibrary(); ready = true; }
            var d = FPDF_LoadDocument(path, null);
            return d == 0 ? null : new Pdf(d);
        }
    }

    public Bitmap? Render(int page, int width)
    {
        lock (gate)
        {
            if (doc == 0) return null;
            var p = FPDF_LoadPage(doc, page);
            if (p == 0) return null;
            try
            {
                // 極長的頁面限制高度，不然一頁就吃掉幾百 MB
                var height = Math.Clamp((int)Math.Round(width * Pages[page].Height / Pages[page].Width), 1, 8000);
                var bmp = new WriteableBitmap(new PixelSize(width, height), new Vector(96, 96), PixelFormat.Bgra8888, AlphaFormat.Opaque);
                using var fb = bmp.Lock();
                const int bgra = 4, annotations = 1, lcdText = 2;
                var target = FPDFBitmap_CreateEx(width, height, bgra, fb.Address, fb.RowBytes);
                FPDFBitmap_FillRect(target, 0, 0, width, height, 0xFFFFFFFF);
                FPDF_RenderPageBitmap(target, p, 0, 0, width, height, 0, annotations | lcdText);
                FPDFBitmap_Destroy(target);
                return bmp;
            }
            finally { FPDF_ClosePage(p); }
        }
    }

    public void Dispose()
    {
        lock (gate) { if (doc != 0) FPDF_CloseDocument(doc); doc = 0; }
    }
}

/// <summary>往下捲的 PDF。只畫看得到的那幾頁，幾百頁也不會卡。</summary>
sealed class PdfView : UserControl
{
    readonly StackPanel pages = new() { Spacing = 14, Margin = new(0, 0, 0, 30) };
    readonly ScrollViewer scroll;
    readonly TextBlock number = Ui.T("", 12);
    readonly List<Image> images = [];
    readonly HashSet<int> busy = [];
    Pdf? pdf;
    bool closed;

    public PdfView(string file, double width)
    {
        scroll = Ui.Scroll(pages);
        Content = new Panel
        {
            Children =
            {
                scroll,
                Ui.Box(number, Ui.C("#cc1a1a1a"), 99, new(12, 5)).With(b => { b.HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Center; b.VerticalAlignment = Avalonia.Layout.VerticalAlignment.Bottom; b.Margin = new(12); b.IsHitTestVisible = false; }),
            },
        };
        scroll.ScrollChanged += (_, _) => Update();
        DetachedFromVisualTree += (_, _) => { closed = true; pdf?.Dispose(); };
        Load(file, width);
    }

    async void Load(string file, double width)
    {
        try { pdf = await Task.Run(() => Pdf.Open(file)); }
        catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException) { Program.Log(e); }
        if (closed) { pdf?.Dispose(); return; }
        if (pdf is null) { number.Text = "這份 PDF 打不開（可能有密碼）"; return; }
        foreach (var s in pdf.Pages)
        {
            var img = new Image { Width = width, Height = width * s.Height / s.Width, Stretch = Stretch.Fill };
            images.Add(img);
            pages.Children.Add(new Border { Background = Brushes.White, Child = img, HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Center });
        }
        LayoutUpdated += First;
        void First(object? o, EventArgs e) { LayoutUpdated -= First; Update(); }
    }

    void Update()
    {
        if (pdf is null) return;
        double top = scroll.Offset.Y, bottom = top + Math.Max(scroll.Viewport.Height, 400), y = 0;
        var current = 0;
        for (var i = 0; i < images.Count; i++)
        {
            var h = images[i].Height;
            if (y < (top + bottom) / 2) current = i;
            var near = y < bottom + 600 && y + h > top - 600;
            if (near && images[i].Source is null) Draw(i);
            else if (!near && images[i].Source is not null) images[i].Source = null;
            y += h + pages.Spacing;
        }
        number.Text = $"{current + 1} / {images.Count}";
    }

    async void Draw(int i)
    {
        if (!busy.Add(i)) return;
        var scale = TopLevel.GetTopLevel(this)?.RenderScaling ?? 1;
        var w = images[i].Width;
        var bmp = await Task.Run(() => pdf!.Render(i, (int)(w * scale)));
        busy.Remove(i);
        if (!closed) images[i].Source = bmp;
    }
}
