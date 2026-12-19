using System;
using System.Collections;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.Text;
using System.Web.Script.Serialization;

namespace OnkeyDesktopPet
{
    // A skin made in the skin builder is one PNG: the whole picture, shaped like Onkey.png, plus a
    // text chunk called "onkey-skin" holding JSON: where its eyes and mouth are, its eyelid and arm
    // colours, pictures for its arms, and the builder's pieces. Mac/Sources/SkinFile.swift writes
    // and reads the same thing; Assets/SkinBuilder/FORMAT.md describes it.
    public sealed class SkinExtras
    {
        public const string Keyword = "onkey-skin";

        public string Name;
        public PointF[] Eyes;                // Where each pupil is looked for, [left, right].
        public int[] EyeRadius;
        public Color? LidColor;
        public bool MouthOn;
        // The classic mouth (top middle at 900, 696) moved here, scaled and turned (radians).
        public float MouthX = 900, MouthY = 696, MouthScale = 1, MouthAngle;
        public ArmLook Arms = new ArmLook();

        public static SkinExtras Read(string path)
        {
            try
            {
                string text = PngText.Read(File.ReadAllBytes(path), Keyword);
                return text == null ? null : Parse(text);
            }
            catch (Exception ex)
            {
                Log.Error("Reading the skin builder's notes in " + path, ex);
                return null;
            }
        }

        public static SkinExtras Parse(string json)
        {
            JavaScriptSerializer serializer = new JavaScriptSerializer();
            serializer.MaxJsonLength = int.MaxValue;
            IDictionary<string, object> d = serializer.DeserializeObject(json) as IDictionary<string, object>;
            if (d == null) return null;
            SkinExtras e = new SkinExtras();
            e.Name = Str(d, "name");
            IList eyes = Get(d, "eyes") as IList;
            if (eyes != null && eyes.Count == 2)
            {
                e.Eyes = new PointF[2]; e.EyeRadius = new int[2];
                for (int i = 0; i < 2; i++)
                {
                    IDictionary<string, object> eye = eyes[i] as IDictionary<string, object>;
                    if (eye == null) { e.Eyes = null; e.EyeRadius = null; break; }
                    e.Eyes[i] = new PointF((float)Num(eye, "x", 0), (float)Num(eye, "y", 0));
                    e.EyeRadius[i] = (int)Math.Round(Num(eye, "radius", 75));
                }
            }
            e.LidColor = Hex(Str(d, "lidColor"));
            IDictionary<string, object> mouth = Get(d, "mouth") as IDictionary<string, object>;
            if (mouth != null)
            {
                object on;
                e.MouthOn = mouth.TryGetValue("on", out on) && on is bool && (bool)on;
                e.MouthX = (float)Num(mouth, "x", 900); e.MouthY = (float)Num(mouth, "y", 696);
                e.MouthScale = (float)(Num(mouth, "width", 120) / 120); e.MouthAngle = (float)Num(mouth, "angle", 0);
            }
            IDictionary<string, object> arms = Get(d, "arms") as IDictionary<string, object>;
            if (arms != null)
            {
                e.Arms.Fill = Hex(Str(arms, "fill")) ?? e.Arms.Fill;
                e.Arms.Ink = Hex(Str(arms, "ink")) ?? e.Arms.Ink;
                e.Arms.Mark = Hex(Str(arms, "mark")) ?? e.Arms.Mark;
                IList pictures = Get(arms, "pictures") as IList, thickness = Get(arms, "thickness") as IList;
                for (int i = 0; i < 2; i++)
                {
                    if (pictures != null && i < pictures.Count) e.Arms.Pictures[i] = Picture(pictures[i] as string);
                    if (thickness != null && i < thickness.Count && thickness[i] != null)
                    {
                        float t = (float)Convert.ToDouble(thickness[i], CultureInfo.InvariantCulture);
                        if (t > 4) e.Arms.Thickness[i] = t;
                    }
                }
            }
            return e;
        }

        private static object Get(IDictionary<string, object> d, string key)
        {
            object v;
            return d.TryGetValue(key, out v) ? v : null;
        }

        private static string Str(IDictionary<string, object> d, string key) { return Get(d, key) as string; }

        private static double Num(IDictionary<string, object> d, string key, double fallback)
        {
            object v = Get(d, key);
            if (v == null) return fallback;
            try { return Convert.ToDouble(v, CultureInfo.InvariantCulture); }
            catch (Exception) { return fallback; }
        }

        public static Color? Hex(string hex)
        {
            if (string.IsNullOrEmpty(hex)) return null;
            string s = hex.Trim().TrimStart('#');
            int v;
            if (s.Length != 6 || !int.TryParse(s, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out v)) return null;
            return Color.FromArgb((v >> 16) & 255, (v >> 8) & 255, v & 255);
        }

        public static string Hex(Color c) { return string.Format("#{0:x2}{1:x2}{2:x2}", c.R, c.G, c.B); }

        // A base64 PNG (or data: URL) as a bitmap.
        public static Bitmap Picture(string base64)
        {
            if (string.IsNullOrEmpty(base64)) return null;
            int comma = base64.IndexOf(',');
            if (base64.StartsWith("data:") && comma > 0) base64 = base64.Substring(comma + 1);
            try
            {
                using (MemoryStream m = new MemoryStream(Convert.FromBase64String(base64)))
                using (Image image = Image.FromStream(m))
                {
                    Bitmap copy = new Bitmap(image.Width, image.Height, PixelFormat.Format32bppPArgb);
                    using (Graphics g = Graphics.FromImage(copy)) g.DrawImage(image, 0, 0, image.Width, image.Height);
                    return copy;
                }
            }
            catch (Exception) { return null; }
        }
    }

    // How a skin's arms look. Drawn arms use the three colours; an arm with a picture has it laid
    // along the arm in strips, so it bends as he walks, climbs and dangles.
    public sealed class ArmLook
    {
        public Color Fill = Color.FromArgb(164, 85, 49);
        public Color Ink = Color.FromArgb(24, 9, 4);
        public Color Mark = Color.FromArgb(115, 40, 5);
        // [left, right]: drawn straight, shoulder on the left, top up. The left one is shown mirrored.
        public Bitmap[] Pictures = new Bitmap[2];
        public float[] Thickness = { 90, 90 };   // Sprite pixels.
    }

    // Reads and writes a tEXt chunk in a PNG (Latin-1 text, which JSON with base64 inside always is).
    public static class PngText
    {
        public static string Read(byte[] b, string keyword)
        {
            int p = 8;
            while (p + 12 <= b.Length)
            {
                int length = b[p] << 24 | b[p + 1] << 16 | b[p + 2] << 8 | b[p + 3];
                string type = Encoding.ASCII.GetString(b, p + 4, 4);
                if (length < 0 || p + 12 + length > b.Length) return null;
                if (type == "tEXt")
                {
                    int zero = Array.IndexOf(b, (byte)0, p + 8, length);
                    if (zero > 0 && Encoding.GetEncoding(28591).GetString(b, p + 8, zero - p - 8) == keyword)
                        return Encoding.GetEncoding(28591).GetString(b, zero + 1, p + 8 + length - zero - 1);
                }
                if (type == "IEND") break;
                p += 12 + length;
            }
            return null;
        }

        // The PNG with the text added just before its end.
        public static byte[] Add(byte[] png, string keyword, string text)
        {
            Encoding latin = Encoding.GetEncoding(28591);
            byte[] body = latin.GetBytes(keyword + "\0" + text);
            byte[] chunk = new byte[12 + body.Length];
            WriteInt(chunk, 0, (uint)body.Length);
            Encoding.ASCII.GetBytes("tEXt").CopyTo(chunk, 4);
            body.CopyTo(chunk, 8);
            WriteInt(chunk, 8 + body.Length, Crc(chunk, 4, 4 + body.Length));
            int end = Math.Max(8, png.Length - 12);   // IEND is the last 12 bytes.
            byte[] result = new byte[png.Length + chunk.Length];
            Array.Copy(png, 0, result, 0, end);
            chunk.CopyTo(result, end);
            Array.Copy(png, end, result, end + chunk.Length, png.Length - end);
            return result;
        }

        private static void WriteInt(byte[] b, int at, uint v)
        {
            b[at] = (byte)(v >> 24); b[at + 1] = (byte)(v >> 16); b[at + 2] = (byte)(v >> 8); b[at + 3] = (byte)v;
        }

        private static uint[] table;

        private static uint Crc(byte[] b, int start, int count)
        {
            if (table == null)
            {
                uint[] t = new uint[256];
                for (uint n = 0; n < 256; n++)
                {
                    uint c = n;
                    for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
                    t[n] = c;
                }
                table = t;
            }
            uint crc = 0xFFFFFFFF;
            for (int i = start; i < start + count; i++) crc = table[(crc ^ b[i]) & 255] ^ (crc >> 8);
            return crc ^ 0xFFFFFFFF;
        }
    }
}
