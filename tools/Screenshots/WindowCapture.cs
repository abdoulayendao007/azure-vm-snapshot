// Captures a window by its handle, even when another window covers it: nothing else on the screen is ever read.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;

public static class WindowCapture
{
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] struct Point { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] struct MinMaxInfo { public Point Reserved, MaxSize, MaxPosition, MinTrackSize, MaxTrackSize; }
    delegate bool EnumProc(IntPtr window, IntPtr parameter);

    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc callback, IntPtr parameter);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr window, StringBuilder name, int size);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr window, StringBuilder text, int size);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr window, int attribute, out Rect rect, int size);
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);

    // The first visible window of a class in a process (0 = any process), with this title when one is given
    public static IntPtr Find(int processId, string className, string title)
    {
        IntPtr found = IntPtr.Zero;
        EnumWindows((window, parameter) =>
        {
            uint owner; GetWindowThreadProcessId(window, out owner);
            if ((processId != 0 && owner != (uint)processId) || !IsWindowVisible(window)) return true;
            var name = new StringBuilder(256); GetClassName(window, name, 256);
            var text = new StringBuilder(256); GetWindowText(window, text, 256);
            if (name.ToString() != className || (!string.IsNullOrEmpty(title) && text.ToString() != title)) return true;
            found = window; return false;
        }, IntPtr.Zero);
        return found;
    }

    // Answers a message box: 6 = Yes, 7 = No, 2 = OK of a single button box
    public static void Answer(IntPtr dialog, int button) { PostMessage(dialog, 0x0111, (IntPtr)button, IntPtr.Zero); }

    // Square corners, so that the image has no dark corner
    public static void SquareCorners(IntPtr window) { int value = 1; DwmSetWindowAttribute(window, 33, ref value, 4); }

    // Lets the window be taller than a small screen (WM_GETMINMAXINFO)
    public static IntPtr AllowAnySize(IntPtr window, int message, IntPtr w, IntPtr l, ref bool handled)
    {
        if (message != 0x0024) return IntPtr.Zero;
        var info = (MinMaxInfo)Marshal.PtrToStructure(l, typeof(MinMaxInfo));
        info.MaxTrackSize.X = 8000; info.MaxTrackSize.Y = 8000;
        Marshal.StructureToPtr(info, l, true);
        handled = true;
        return IntPtr.Zero;
    }

    public static Bitmap Capture(IntPtr window)
    {
        Rect outer, visible;
        GetWindowRect(window, out outer);
        if (DwmGetWindowAttribute(window, 9, out visible, Marshal.SizeOf(typeof(Rect))) != 0) visible = outer;
        using (var full = new Bitmap(outer.Right - outer.Left, outer.Bottom - outer.Top, PixelFormat.Format32bppRgb))
        {
            using (var graphics = Graphics.FromImage(full))
            {
                IntPtr context = graphics.GetHdc();
                try { if (!PrintWindow(window, context, 2)) throw new InvalidOperationException("PrintWindow failed."); }
                finally { graphics.ReleaseHdc(context); }
            }
            // Without the thin border: Windows draws it itself, and it comes out black here
            const int border = 2;
            var area = new Rectangle(visible.Left - outer.Left + border, visible.Top - outer.Top + border, visible.Right - visible.Left - 2 * border, visible.Bottom - visible.Top - 2 * border);
            return full.Clone(area, PixelFormat.Format24bppRgb);
        }
    }

    // Saves a PNG of 256 colors, about half the size: the most used colors, and the nearest one for the others
    public static void Save(Bitmap image, string path)
    {
        int width = image.Width, height = image.Height;
        var all = new Rectangle(0, 0, width, height);
        var pixels = new int[width * height];
        using (var copy = image.Clone(all, PixelFormat.Format32bppRgb))
        {
            var source = copy.LockBits(all, ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
            Marshal.Copy(source.Scan0, pixels, 0, pixels.Length);
            copy.UnlockBits(source);
        }
        var counts = new Dictionary<int, int>();
        for (int i = 0; i < pixels.Length; i++) { int color = pixels[i] & 0xFFFFFF, n; counts.TryGetValue(color, out n); counts[color] = n + 1; }
        var palette = counts.OrderByDescending(c => c.Value).Take(256).Select(c => c.Key).ToArray();
        var nearest = new Dictionary<int, byte>();
        foreach (int color in counts.Keys)
        {
            int best = 0, distance = int.MaxValue;
            for (int p = 0; p < palette.Length && distance > 0; p++)
            {
                int r = ((color >> 16) & 255) - ((palette[p] >> 16) & 255), g = ((color >> 8) & 255) - ((palette[p] >> 8) & 255), b = (color & 255) - (palette[p] & 255);
                int d = r * r + g * g + b * b;
                if (d < distance) { distance = d; best = p; }
            }
            nearest[color] = (byte)best;
        }
        using (var indexed = new Bitmap(width, height, PixelFormat.Format8bppIndexed))
        {
            var colors = indexed.Palette;
            for (int p = 0; p < 256; p++) colors.Entries[p] = p < palette.Length ? Color.FromArgb(255, Color.FromArgb(palette[p])) : Color.Black;
            indexed.Palette = colors;
            var target = indexed.LockBits(all, ImageLockMode.WriteOnly, PixelFormat.Format8bppIndexed);
            var row = new byte[width];
            for (int y = 0; y < height; y++)
            {
                for (int x = 0; x < width; x++) row[x] = nearest[pixels[y * width + x] & 0xFFFFFF];
                Marshal.Copy(row, 0, new IntPtr(target.Scan0.ToInt64() + (long)y * target.Stride), width);
            }
            indexed.UnlockBits(target);
            indexed.Save(path, ImageFormat.Png);
        }
    }

    // The dialog drawn in the middle of its window, as the user sees both
    public static Bitmap Overlay(Bitmap window, Bitmap dialog)
    {
        var image = (Bitmap)window.Clone();
        using (var graphics = Graphics.FromImage(image))
        {
            int x = (image.Width - dialog.Width) / 2, y = (image.Height - dialog.Height) / 2;
            for (int i = 12; i > 0; i--) using (var brush = new SolidBrush(Color.FromArgb(7, 0, 0, 0))) graphics.FillRectangle(brush, x - i, y - i + 6, dialog.Width + 2 * i, dialog.Height + 2 * i);
            graphics.DrawImage(dialog, x, y, dialog.Width, dialog.Height);
        }
        return image;
    }
}
