param(
    [string]$Source = 'D:\workspace\cangjie\vibe_images\keywave-icon_1796178422646_cabda443.png',
    [string]$OutDir = (Join-Path $PSScriptRoot '..\assets')
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

public static class KwIconBuilder {
    public static void Build(string srcPath, string outPng, string outIco) {
        Bitmap src = new Bitmap(srcPath);
        int w = src.Width, h = src.Height, n = w * h;
        byte[] px = new byte[n * 4];
        BitmapData bd = src.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        Marshal.Copy(bd.Scan0, px, 0, px.Length);
        src.UnlockBits(bd);

        bool[] bg = new bool[n];
        for (int i = 0; i < n; i++) {
            int b = px[i * 4], g = px[i * 4 + 1], r = px[i * 4 + 2];
            int max = Math.Max(r, Math.Max(g, b));
            int min = Math.Min(r, Math.Min(g, b));
            int lum = (r + g + b) / 3;
            bg[i] = (max - min <= 30 && lum >= 190);
        }

        bool[] reached = new bool[n];
        int[] queue = new int[n];
        int head = 0, tail = 0;
        for (int x = 0; x < w; x++) {
            Seed(x, bg, reached, queue, ref tail);
            Seed((h - 1) * w + x, bg, reached, queue, ref tail);
        }
        for (int y = 0; y < h; y++) {
            Seed(y * w, bg, reached, queue, ref tail);
            Seed(y * w + w - 1, bg, reached, queue, ref tail);
        }
        while (head < tail) {
            int i = queue[head++];
            int x = i % w, y = i / w;
            if (x > 0) Seed(i - 1, bg, reached, queue, ref tail);
            if (x < w - 1) Seed(i + 1, bg, reached, queue, ref tail);
            if (y > 0) Seed(i - w, bg, reached, queue, ref tail);
            if (y < h - 1) Seed(i + w, bg, reached, queue, ref tail);
        }

        int[] labels = new int[n];
        for (int i = 0; i < n; i++) labels[i] = -1;
        int bestLabel = -1, bestArea = 0, label = 0;
        int[] stack = new int[n];
        for (int s = 0; s < n; s++) {
            if (reached[s] || labels[s] >= 0) continue;
            int sp = 0;
            stack[sp++] = s;
            labels[s] = label;
            int area = 0;
            while (sp > 0) {
                int i = stack[--sp];
                area++;
                int x = i % w, y = i / w;
                if (x > 0) TryPush(i - 1, label, labels, reached, stack, ref sp);
                if (x < w - 1) TryPush(i + 1, label, labels, reached, stack, ref sp);
                if (y > 0) TryPush(i - w, label, labels, reached, stack, ref sp);
                if (y < h - 1) TryPush(i + w, label, labels, reached, stack, ref sp);
            }
            if (area > bestArea) { bestArea = area; bestLabel = label; }
            label++;
        }
        if (bestLabel < 0) throw new Exception("no opaque subject found");

        bool[] keep = new bool[n];
        for (int i = 0; i < n; i++) keep[i] = (labels[i] == bestLabel);

        // Peel neutral gray fringe/shadow from the outside; enclosed white cursor is untouched.
        for (int pass = 0; pass < 12; pass++) {
            bool changed = false;
            bool[] next = (bool[])keep.Clone();
            for (int y = 0; y < h; y++) {
                for (int x = 0; x < w; x++) {
                    int i = y * w + x;
                    if (!keep[i]) continue;
                    bool edge = (x == 0 || y == 0 || x == w - 1 || y == h - 1) ||
                                !keep[i - 1] || !keep[i + 1] || !keep[i - w] || !keep[i + w];
                    if (!edge) continue;
                    int b = px[i * 4], g = px[i * 4 + 1], r = px[i * 4 + 2];
                    int max = Math.Max(r, Math.Max(g, b));
                    int min = Math.Min(r, Math.Min(g, b));
                    int lum = (r + g + b) / 3;
                    if (max - min <= 22 && lum >= 120) { next[i] = false; changed = true; }
                }
            }
            keep = next;
            if (!changed) break;
        }

        int minX = w, minY = h, maxX = -1, maxY = -1;
        for (int i = 0; i < n; i++) {
            if (!keep[i]) continue;
            int x = i % w, y = i / w;
            if (x < minX) minX = x;
            if (x > maxX) maxX = x;
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
        }
        if (maxX < minX) throw new Exception("no subject pixels left");

        int cw = maxX - minX + 1, ch = maxY - minY + 1;
        Bitmap cropped = new Bitmap(cw, ch, PixelFormat.Format32bppArgb);
        BitmapData cd = cropped.LockBits(new Rectangle(0, 0, cw, ch), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
        byte[] outPx = new byte[cw * ch * 4];
        for (int y = 0; y < ch; y++) {
            for (int x = 0; x < cw; x++) {
                int si = (y + minY) * w + (x + minX);
                int di = (y * cw + x) * 4;
                if (keep[si]) {
                    outPx[di] = px[si * 4];
                    outPx[di + 1] = px[si * 4 + 1];
                    outPx[di + 2] = px[si * 4 + 2];
                    outPx[di + 3] = 255;
                }
            }
        }
        Marshal.Copy(outPx, 0, cd.Scan0, outPx.Length);
        cropped.UnlockBits(cd);

        int side = Math.Max(cw, ch);
        int pad = Math.Max(1, (int)Math.Round(side * 0.015));
        int masterSide = side + pad * 2;
        Bitmap master = new Bitmap(masterSide, masterSide, PixelFormat.Format32bppArgb);
        using (Graphics g = Graphics.FromImage(master)) {
            g.Clear(Color.Transparent);
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.CompositingQuality = CompositingQuality.HighQuality;
            g.DrawImage(cropped, (masterSide - cw) / 2, (masterSide - ch) / 2, cw, ch);
        }

        Bitmap master1024 = new Bitmap(1024, 1024, PixelFormat.Format32bppArgb);
        using (Graphics g = Graphics.FromImage(master1024)) {
            g.Clear(Color.Transparent);
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.CompositingQuality = CompositingQuality.HighQuality;
            g.DrawImage(master, 0, 0, 1024, 1024);
        }
        master1024.Save(outPng, ImageFormat.Png);

        int[] sizes = new int[] { 16, 20, 24, 32, 40, 48, 64, 128, 256 };
        byte[][] pngs = new byte[sizes.Length][];
        for (int i = 0; i < sizes.Length; i++) {
            using (Bitmap bmp = new Bitmap(sizes[i], sizes[i], PixelFormat.Format32bppArgb)) {
                using (Graphics g = Graphics.FromImage(bmp)) {
                    g.Clear(Color.Transparent);
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    g.CompositingQuality = CompositingQuality.HighQuality;
                    g.DrawImage(master1024, 0, 0, sizes[i], sizes[i]);
                }
                using (MemoryStream ms = new MemoryStream()) {
                    bmp.Save(ms, ImageFormat.Png);
                    pngs[i] = ms.ToArray();
                }
            }
        }

        using (FileStream fs = new FileStream(outIco, FileMode.Create, FileAccess.Write)) {
            using (BinaryWriter bw = new BinaryWriter(fs)) {
                bw.Write((ushort)0); bw.Write((ushort)1); bw.Write((ushort)sizes.Length);
                int offset = 6 + 16 * sizes.Length;
                for (int i = 0; i < sizes.Length; i++) {
                    int s = sizes[i];
                    byte dim = (byte)(s >= 256 ? 0 : s);
                    bw.Write(dim); bw.Write(dim);
                    bw.Write((byte)0); bw.Write((byte)0);
                    bw.Write((ushort)1); bw.Write((ushort)32);
                    bw.Write((uint)pngs[i].Length); bw.Write((uint)offset);
                    offset += pngs[i].Length;
                }
                for (int i = 0; i < sizes.Length; i++) bw.Write(pngs[i]);
            }
        }

        Console.WriteLine("subject bbox {0}x{1}, master {2}x{3}", cw, ch, master1024.Width, master1024.Height);
        src.Dispose();
        cropped.Dispose();
        master.Dispose();
        master1024.Dispose();
    }

    static void Seed(int i, bool[] bg, bool[] reached, int[] queue, ref int tail) {
        if (!reached[i] && bg[i]) {
            reached[i] = true;
            queue[tail++] = i;
        }
    }

    static void TryPush(int i, int label, int[] labels, bool[] reached, int[] stack, ref int sp) {
        if (!reached[i] && labels[i] < 0) {
            labels[i] = label;
            stack[sp++] = i;
        }
    }
}
"@

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$png = Join-Path $OutDir 'keywave.png'
$ico = Join-Path $OutDir 'keywave.ico'
[KwIconBuilder]::Build($Source, $png, $ico)
Write-Output "wrote $png"
Write-Output "wrote $ico"
