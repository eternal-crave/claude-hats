using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

// Recolours Claude's logo to another hue (keeping its shading) and writes .png and .ico files.
public static class IconMaker
{
    static void ToHsl(double r, double g, double b, out double h, out double s, out double l)
    {
        double max = Math.Max(r, Math.Max(g, b)), min = Math.Min(r, Math.Min(g, b));
        l = (max + min) / 2; h = 0; s = 0;
        double d = max - min;
        if (d < 1e-9) return;
        s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
        if (max == r) h = (g - b) / d + (g < b ? 6 : 0);
        else if (max == g) h = (b - r) / d + 2;
        else h = (r - g) / d + 4;
        h *= 60;
    }

    static double HueToRgb(double p, double q, double t)
    {
        if (t < 0) t += 1; if (t > 1) t -= 1;
        if (t < 1.0 / 6) return p + (q - p) * 6 * t;
        if (t < 1.0 / 2) return q;
        if (t < 2.0 / 3) return p + (q - p) * (2.0 / 3 - t) * 6;
        return p;
    }

    static void ToRgb(double h, double s, double l, out double r, out double g, out double b)
    {
        if (s < 1e-9) { r = g = b = l; return; }
        double q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q, hk = h / 360;
        r = HueToRgb(p, q, hk + 1.0 / 3); g = HueToRgb(p, q, hk); b = HueToRgb(p, q, hk - 1.0 / 3);
    }

    // hue < 0 keeps the original colours.
    public static byte[] Recolor(string pngPath, double hue)
    {
        using (var src = new Bitmap(pngPath))
        using (var bmp = new Bitmap(src.Width, src.Height, PixelFormat.Format32bppArgb))
        {
            using (var gr = Graphics.FromImage(bmp)) gr.DrawImage(src, 0, 0, src.Width, src.Height);
            if (hue >= 0)
            {
                var rect = new Rectangle(0, 0, bmp.Width, bmp.Height);
                var data = bmp.LockBits(rect, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
                int bytes = data.Stride * bmp.Height;
                var px = new byte[bytes];
                Marshal.Copy(data.Scan0, px, 0, bytes);
                for (int i = 0; i < bytes; i += 4)
                {
                    double b = px[i] / 255.0, g = px[i + 1] / 255.0, r = px[i + 2] / 255.0, h, s, l;
                    ToHsl(r, g, b, out h, out s, out l);
                    ToRgb(hue, s, l, out r, out g, out b);
                    px[i] = (byte)Math.Round(b * 255); px[i + 1] = (byte)Math.Round(g * 255); px[i + 2] = (byte)Math.Round(r * 255);
                }
                Marshal.Copy(px, 0, data.Scan0, bytes);
                bmp.UnlockBits(data);
            }
            using (var ms = new MemoryStream()) { bmp.Save(ms, ImageFormat.Png); return ms.ToArray(); }
        }
    }

    // logoBase is the logo path without ".png", e.g. "...\Assets\Square44x44Logo".
    // Uses the package's pre-rendered sizes (Square44x44Logo.targetsize-N.png) when present.
    public static void Write(string logoBase, double hue, string icoPath, string pngPath)
    {
        int[] sizes = { 16, 24, 32, 48, 64, 256 };
        var images = new List<KeyValuePair<int, byte[]>>();
        foreach (int s in sizes)
        {
            string p = logoBase + ".targetsize-" + s + ".png";
            if (File.Exists(p)) images.Add(new KeyValuePair<int, byte[]>(s, Recolor(p, hue)));
        }
        if (images.Count == 0)
        {
            string p = logoBase + ".png";
            if (!File.Exists(p)) throw new FileNotFoundException("Claude logo not found", p);
            images.Add(new KeyValuePair<int, byte[]>(256, Recolor(p, hue)));
        }

        using (var fs = File.Create(icoPath))
        using (var w = new BinaryWriter(fs))
        {
            w.Write((ushort)0); w.Write((ushort)1); w.Write((ushort)images.Count);
            int offset = 6 + 16 * images.Count;
            foreach (var img in images)
            {
                byte dim = (byte)(img.Key >= 256 ? 0 : img.Key);
                w.Write(dim); w.Write(dim); w.Write((byte)0); w.Write((byte)0);
                w.Write((ushort)1); w.Write((ushort)32);
                w.Write((uint)img.Value.Length); w.Write((uint)offset);
                offset += img.Value.Length;
            }
            foreach (var img in images) w.Write(img.Value);
        }
        if (pngPath != null) File.WriteAllBytes(pngPath, images[images.Count - 1].Value);
    }
}
