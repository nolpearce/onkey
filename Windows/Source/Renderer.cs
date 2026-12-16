using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.Media;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

namespace OnkeyDesktopPet
{
    // A shape lifted from the sprite: the drawn pupils (as black ink with their soft
    // edges) and the inside of each eye outline (as a mask for the eyelids).
    public sealed class Cutout
    {
        public Rectangle Rect;          // Sprite pixels.
        public PointF Center;           // Ink-weighted centre, sprite pixels.
        public byte[] Alpha;            // Rect.Width * Rect.Height.
        public Bitmap Image;            // Black ink with Alpha, for the pupils.

        public Cutout(List<int> xs, List<int> ys, List<byte> alphas)
        {
            int minX = int.MaxValue, minY = int.MaxValue, maxX = int.MinValue, maxY = int.MinValue;
            for (int i = 0; i < xs.Count; i++)
            {
                minX = Math.Min(minX, xs[i]); maxX = Math.Max(maxX, xs[i]);
                minY = Math.Min(minY, ys[i]); maxY = Math.Max(maxY, ys[i]);
            }
            Rect = new Rectangle(minX, minY, maxX - minX + 1, maxY - minY + 1);
            Alpha = new byte[Rect.Width * Rect.Height];
            double sx = 0, sy = 0, weight = 0;
            for (int i = 0; i < xs.Count; i++)
            {
                Alpha[(ys[i] - minY) * Rect.Width + (xs[i] - minX)] = alphas[i];
                sx += xs[i] * (double)alphas[i]; sy += ys[i] * (double)alphas[i]; weight += alphas[i];
            }
            Center = weight > 0 ? new PointF((float)(sx / weight), (float)(sy / weight))
                                : new PointF(minX + Rect.Width / 2f, minY + Rect.Height / 2f);
            Image = new Bitmap(Rect.Width, Rect.Height, PixelFormat.Format32bppPArgb);
            byte[] pixels = new byte[Rect.Width * Rect.Height * 4];
            for (int i = 0; i < Alpha.Length; i++) pixels[i * 4 + 3] = Alpha[i];
            Pixels.Write(Image, pixels);
        }
    }

    internal static class Pixels
    {
        // 32bpp premultiplied pixels, B G R A, rows packed without padding.
        public static byte[] Read(Bitmap bitmap)
        {
            BitmapData data = bitmap.LockBits(new Rectangle(0, 0, bitmap.Width, bitmap.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppPArgb);
            try
            {
                byte[] buffer = new byte[bitmap.Width * bitmap.Height * 4];
                for (int row = 0; row < bitmap.Height; row++)
                    Marshal.Copy(IntPtr.Add(data.Scan0, row * data.Stride), buffer, row * bitmap.Width * 4, bitmap.Width * 4);
                return buffer;
            }
            finally { bitmap.UnlockBits(data); }
        }

        public static void Write(Bitmap bitmap, byte[] buffer)
        {
            BitmapData data = bitmap.LockBits(new Rectangle(0, 0, bitmap.Width, bitmap.Height), ImageLockMode.WriteOnly, PixelFormat.Format32bppPArgb);
            try
            {
                for (int row = 0; row < bitmap.Height; row++)
                    Marshal.Copy(buffer, row * bitmap.Width * 4, IntPtr.Add(data.Scan0, row * data.Stride), bitmap.Width * 4);
            }
            finally { bitmap.UnlockBits(data); }
        }
    }

    // Draws Onkey from Onkey.png. Arm masks separate the arms from the ears and head
    // so each arm can swing about its shoulder. Rendering from the full-size sprite
    // keeps him sharp at every size.
    public sealed class OnkeyRenderer : IDisposable
    {
        public const int CanvasWidth = 180;
        // Tall enough below him for his arms to hang straight down when he's carried.
        public const int CanvasHeight = 148;
        public const float SourceWidth = 1774f;
        public const float SourceHeight = 887f;
        public const float PetWidth = 140f;
        public const float SpriteScale = PetWidth / SourceWidth;
        // The moving pupils are the drawn pupils shrunk slightly to leave room to look around.
        public const float PupilScale = 0.86f;
        public const float PupilTravel = 13f;

        private readonly Bitmap head, blankEyedHead, leftArm, rightArm;
        // His body without his arms (which the rig draws), with and without drawn pupils, and
        // his two hands from the drawing: [left, right], as ArmSpec.Both.
        private readonly Bitmap body, blankEyedBody;
        private readonly Bitmap[] hands = new Bitmap[2];
        private Bitmap scaledHead, scaledBlank, scaledLeft, scaledRight, scaledBody, scaledBlankBody;
        private readonly Bitmap[] scaledHands = new Bitmap[2];
        private float preparedScale = -1, preparedK = 1;
        public readonly Cutout[] Pupils = new Cutout[2];
        public readonly Cutout[] EyeInteriors = new Cutout[2];
        public Color LidColor = Color.FromArgb(160, 84, 51);
        // Where each pupil is looked for and how far out; a skin from the builder says where its eyes are.
        private readonly Point[] EyeSeeds = { new Point(753, 525), new Point(1056, 512) };
        private readonly int[] EyeRadius = { 75, 75 };
        // How his arms look: drawn in colours, or (for a skin from the builder) pictures bent along them.
        public readonly ArmLook Arms;
        // Where his mouth opens: the classic mouth moved, scaled and turned (see SkinExtras).
        public readonly float MouthX = 900, MouthY = 696, MouthScale = 1, MouthAngle;

        // The skin says where his arms come out. Throws if its eyes can't be found.
        public OnkeyRenderer(string spritePath, Skin skin)
        {
            float bodyLeft = skin.BodyLeft, bodyRight = skin.BodyRight;
            SkinExtras extras = skin.Extras;
            Arms = extras != null ? extras.Arms : new ArmLook();
            if (extras != null)
            {
                if (extras.Eyes != null)
                    for (int e = 0; e < 2; e++)
                    {
                        EyeSeeds[e] = new Point((int)Math.Round(extras.Eyes[e].X), (int)Math.Round(extras.Eyes[e].Y));
                        EyeRadius[e] = Math.Max(10, extras.EyeRadius[e]);
                    }
                MouthX = extras.MouthX; MouthY = extras.MouthY; MouthScale = extras.MouthScale; MouthAngle = extras.MouthAngle;
            }
            using (Image original = Image.FromFile(spritePath))
            using (Bitmap source = new Bitmap((int)SourceWidth, (int)SourceHeight, PixelFormat.Format32bppPArgb))
            using (Graphics g = Graphics.FromImage(source))
            using (GraphicsPath left = new GraphicsPath())
            using (GraphicsPath right = new GraphicsPath())
            {
                g.Clear(Color.Transparent);
                g.DrawImage(original, 0, 0, source.Width, source.Height);
                if (skin.MeasureBody) MeasureBody(source, out bodyLeft, out bodyRight);
                left.AddPolygon(new PointF[] {
                    new PointF(0, 600), new PointF(330, 600),
                    new PointF(410, 722), new PointF(565, 722),
                    new PointF(620, 752), new PointF(643, 778),
                    new PointF(643, 887), new PointF(0, 887) });
                right.AddPolygon(new PointF[] {
                    new PointF(1137, 762), new PointF(1200, 748),
                    new PointF(1340, 730), new PointF(1440, 620),
                    new PointF(1774, 620), new PointF(1774, 887),
                    new PointF(1137, 887) });
                leftArm = Cut(source, left);
                rightArm = Cut(source, right);
                head = new Bitmap(source.Width, source.Height, PixelFormat.Format32bppPArgb);
                using (Graphics h = Graphics.FromImage(head))
                using (Region headRegion = new Region(new Rectangle(0, 0, source.Width, source.Height)))
                {
                    h.Clear(Color.Transparent);
                    headRegion.Exclude(left);
                    headRegion.Exclude(right);
                    h.SetClip(headRegion, CombineMode.Replace);
                    h.DrawImageUnscaled(source, 0, 0);
                }
            }
            blankEyedHead = ErasePupils(head);
            if (extras != null && extras.LidColor.HasValue) LidColor = extras.LidColor.Value;
            // The body is the drawing minus each arm from just outside his sides.
            using (GraphicsPath armsPath = new GraphicsPath())
            using (Bitmap whole = new Bitmap((int)SourceWidth, (int)SourceHeight, PixelFormat.Format32bppPArgb))
            using (Bitmap wholeBlank = new Bitmap((int)SourceWidth, (int)SourceHeight, PixelFormat.Format32bppPArgb))
            {
                armsPath.AddPolygon(ArmSpec.LeftCut(bodyLeft));
                armsPath.AddPolygon(ArmSpec.RightCut(bodyRight));
                using (Graphics g = Graphics.FromImage(whole))
                {
                    g.Clear(Color.Transparent);
                    g.DrawImageUnscaled(leftArm, 0, 0); g.DrawImageUnscaled(rightArm, 0, 0); g.DrawImageUnscaled(head, 0, 0);
                }
                using (Graphics g = Graphics.FromImage(wholeBlank))
                {
                    g.Clear(Color.Transparent);
                    g.DrawImageUnscaled(leftArm, 0, 0); g.DrawImageUnscaled(rightArm, 0, 0); g.DrawImageUnscaled(blankEyedHead, 0, 0);
                }
                body = CutAway(whole, armsPath);
                blankEyedBody = CutAway(wholeBlank, armsPath);
                for (int i = 0; i < 2; i++)
                {
                    // Only what's past the wrist; the rig draws the rest of the arm.
                    ArmSpec spec = ArmSpec.Both[i];
                    Rectangle box = spec.HandBox;
                    int wrist = (int)spec.Wrist.X;
                    Rectangle keep = spec.Out < 0 ? Rectangle.FromLTRB(box.Left, box.Top, wrist, box.Bottom)
                        : Rectangle.FromLTRB(wrist, box.Top, box.Right, box.Bottom);
                    hands[i] = new Bitmap(box.Width, box.Height, PixelFormat.Format32bppPArgb);
                    using (Graphics g = Graphics.FromImage(hands[i]))
                    {
                        g.Clear(Color.Transparent);
                        g.DrawImage(whole, new Rectangle(keep.X - box.X, keep.Y - box.Y, keep.Width, keep.Height), keep, GraphicsUnit.Pixel);
                    }
                }
            }
        }

        // How wide an added skin's body is just above his arms, where it's clear of both them and his
        // ears. Kept between the classic body's sides and the green lines on the template.
        private static void MeasureBody(Bitmap source, out float left, out float right)
        {
            byte[] px = Pixels.Read(source);
            int w = source.Width, furthestLeft = 880, furthestRight = 880;
            for (int y = 724; y <= 740; y += 4)
            {
                int l = 880, r = 880;
                while (l > 470 && px[(y * w + l) * 4 + 3] > 100) l--;
                while (r < 1330 && px[(y * w + r) * 4 + 3] > 100) r++;
                furthestLeft = Math.Min(furthestLeft, l);
                furthestRight = Math.Max(furthestRight, r);
            }
            left = Math.Min(606, Math.Max(470, furthestLeft - 6));
            right = Math.Max(1150, Math.Min(1330, furthestRight + 6));
        }

        private static Bitmap CutAway(Bitmap source, GraphicsPath path)
        {
            Bitmap part = new Bitmap(source.Width, source.Height, PixelFormat.Format32bppPArgb);
            using (Graphics g = Graphics.FromImage(part))
            using (Region keep = new Region(new Rectangle(0, 0, source.Width, source.Height)))
            {
                g.Clear(Color.Transparent);
                keep.Exclude(path);
                g.SetClip(keep, CombineMode.Replace);
                g.DrawImageUnscaled(source, 0, 0);
            }
            return part;
        }

        private static Bitmap Cut(Bitmap source, GraphicsPath path)
        {
            Bitmap part = new Bitmap(source.Width, source.Height, PixelFormat.Format32bppPArgb);
            using (Graphics g = Graphics.FromImage(part))
            {
                g.Clear(Color.Transparent);
                g.SetClip(path);
                g.DrawImageUnscaled(source, 0, 0);
            }
            return part;
        }

        // Flood-fills each pupil (and its grey anti-aliased rim) with white, stopping at
        // the white ring inside the eye outline, and keeps what was removed as ink so the
        // moving pupils keep their hand-drawn edges. Then finds the inside of each eye.
        private Bitmap ErasePupils(Bitmap source)
        {
            int w = source.Width, h = source.Height;
            byte[] px = Pixels.Read(source);
            for (int e = 0; e < 2; e++)
            {
                List<int> xs = new List<int>(), ys = new List<int>();
                List<byte> alphas = new List<byte>();
                Flood(w, h, EyeSeeds[e], EyeRadius[e], delegate(int i)
                {
                    int a = px[i + 3], m = Math.Max(px[i], Math.Max(px[i + 1], px[i + 2]));
                    if (a <= 100 || m >= 200) return false;
                    int lightness = Math.Min(255, m * 255 / a);
                    alphas.Add((byte)((255 - lightness) * a / 255));
                    px[i] = px[i + 1] = px[i + 2] = (byte)a;   // Premultiplied white.
                    return true;
                }, xs, ys);
                if (xs.Count < 1000) throw new InvalidDataException("Could not find Onkey's pupils in his picture.");
                // One that reaches the edge of the search isn't ringed by white, so it's run into his face.
                for (int i = 0; i < xs.Count; i++)
                {
                    int dx = xs[i] - EyeSeeds[e].X, dy = ys[i] - EyeSeeds[e].Y;
                    if (dx * dx + dy * dy >= (EyeRadius[e] - 2) * (EyeRadius[e] - 2)) throw new InvalidDataException("Onkey's pupils aren't ringed by white in his picture.");
                }
                Pupils[e] = new Cutout(xs, ys, alphas);
            }
            // With the pupils gone, each eye's inside is one light patch bounded by the dark
            // outline (and by the muzzle's outline where the muzzle overlaps the eye).
            for (int e = 0; e < 2; e++)
            {
                List<int> xs = new List<int>(), ys = new List<int>();
                List<byte> alphas = new List<byte>();
                Flood(w, h, EyeSeeds[e], EyeRadius[e] + 10, delegate(int i)
                {
                    int a = px[i + 3];
                    if (a <= 100) return false;
                    int max = Math.Max(px[i], Math.Max(px[i + 1], px[i + 2]));
                    int min = Math.Min(px[i], Math.Min(px[i + 1], px[i + 2]));
                    int lightness = max * 255 / a, greyness = (max - min) * 255 / a;
                    if (lightness < 60 || greyness >= 60) return false;
                    // Fully cover everything but the darkest edge pixels, so no pale ring shows.
                    alphas.Add((byte)Math.Min(255, (lightness - 60) * 255 / 50));
                    return true;
                }, xs, ys);
                if (xs.Count < 1000) throw new InvalidDataException("Could not find Onkey's eyes in his picture.");
                EyeInteriors[e] = new Cutout(xs, ys, alphas);
            }
            // Average colour of a patch of forehead above the left eye.
            Rectangle lidSample = Rectangle.Intersect(new Rectangle(EyeSeeds[0].X - 5, EyeSeeds[0].Y - 120, 10, 10), new Rectangle(0, 0, w, h));
            int r = 0, gr = 0, b = 0, n = 0;
            for (int y = lidSample.Top; y < lidSample.Bottom; y++)
                for (int x = lidSample.Left; x < lidSample.Right; x++)
                {
                    int i = (y * w + x) * 4;
                    if (px[i + 3] <= 250) continue;
                    b += px[i]; gr += px[i + 1]; r += px[i + 2]; n++;
                }
            if (n > 0) LidColor = Color.FromArgb(r / n, gr / n, b / n);
            Bitmap result = new Bitmap(w, h, PixelFormat.Format32bppPArgb);
            Pixels.Write(result, px);
            return result;
        }

        private delegate bool PixelTest(int byteIndex);

        private static void Flood(int w, int h, Point seed, int radius, PixelTest accept, List<int> xs, List<int> ys)
        {
            bool[] visited = new bool[w * h];
            Stack<Point> stack = new Stack<Point>();
            stack.Push(seed);
            while (stack.Count > 0)
            {
                Point p = stack.Pop();
                int dx = p.X - seed.X, dy = p.Y - seed.Y;
                if (p.X < 0 || p.Y < 0 || p.X >= w || p.Y >= h || dx * dx + dy * dy >= radius * radius) continue;
                int index = p.Y * w + p.X;
                if (visited[index]) continue;
                visited[index] = true;
                if (!accept(index * 4)) continue;
                xs.Add(p.X); ys.Add(p.Y);
                stack.Push(new Point(p.X + 1, p.Y)); stack.Push(new Point(p.X - 1, p.Y));
                stack.Push(new Point(p.X, p.Y + 1)); stack.Push(new Point(p.X, p.Y - 1));
            }
        }

        // Shrinks the layers once per size so each frame is drawn at close to 1:1.
        private void Prepare(float s)
        {
            if (Math.Abs(s - preparedScale) < 0.0001f) return;
            DisposeScaled();
            float k = SpriteScale * s;
            scaledHead = Shrink(head, k); scaledBlank = Shrink(blankEyedHead, k);
            scaledLeft = Shrink(leftArm, k); scaledRight = Shrink(rightArm, k);
            scaledBody = Shrink(body, k); scaledBlankBody = Shrink(blankEyedBody, k);
            for (int i = 0; i < 2; i++) scaledHands[i] = Shrink(hands[i], k);
            preparedScale = s; preparedK = k;
        }

        private static Bitmap Shrink(Bitmap image, float k)
        {
            Bitmap small = new Bitmap(Math.Max(1, (int)Math.Ceiling(image.Width * k)), Math.Max(1, (int)Math.Ceiling(image.Height * k)), PixelFormat.Format32bppPArgb);
            using (Graphics g = Graphics.FromImage(small))
            {
                g.Clear(Color.Transparent);
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.DrawImage(image, new RectangleF(0, 0, image.Width * k, image.Height * k));
            }
            return small;
        }

        // Canvas (points, y-down) transform: scale s, then sprite pixels with the head's bounce.
        public static void ToSprite(Graphics g, float s, float bounce)
        {
            g.ScaleTransform(s, s);
            g.TranslateTransform((CanvasWidth - PetWidth) / 2f, 26f - bounce);
            g.ScaleTransform(SpriteScale, SpriteScale);
        }

        // Canvas (pixels at scale s) transform tipping his body by lean radians and stretching it
        // about ArmRig.Pivot, with the head's bounce.
        public static void Lean(Graphics g, float s, float bounce, double lean, double stretch)
        {
            if (lean == 0 && stretch == 1) return;
            PointF p = CanvasPoint(ArmRig.Pivot, bounce);
            g.TranslateTransform(p.X * s, p.Y * s);
            g.RotateTransform((float)(lean * 180 / Math.PI));
            g.ScaleTransform((float)(2 - stretch), (float)stretch);
            g.TranslateTransform(-p.X * s, -p.Y * s);
        }

        public static PointF CanvasPoint(PointF sprite, float bounce)
        {
            return new PointF((CanvasWidth - PetWidth) / 2f + sprite.X * SpriteScale, 26f - bounce + sprite.Y * SpriteScale);
        }

        // Onkey as drawn, arms and all, for icons and for measuring how much room he takes.
        public Bitmap Render(float s, bool blankEyes)
        {
            Prepare(s);
            return Draw(s, scaledLeft, scaledRight, blankEyes ? scaledBlank : scaledHead);
        }

        // Just his body: on screen the rig draws his arms around it.
        public Bitmap RenderBody(float s, bool blankEyes)
        {
            Prepare(s);
            return Draw(s, blankEyes ? scaledBlankBody : scaledBody);
        }

        private Bitmap Draw(float s, params Bitmap[] layers)
        {
            Bitmap result = new Bitmap((int)Math.Round(CanvasWidth * s), (int)Math.Round(CanvasHeight * s), PixelFormat.Format32bppPArgb);
            using (Graphics g = Graphics.FromImage(result))
            {
                g.Clear(Color.Transparent);
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.InterpolationMode = InterpolationMode.HighQualityBilinear;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                ToSprite(g, s, 0);
                foreach (Bitmap layer in layers) DrawLayer(g, layer, preparedK);
            }
            return result;
        }

        public const int StripCount = 24;

        // Draws the rig's arms, in sprite pixels (g already set up with ToSprite at scale s).
        // centerlines is only needed for arms drawn from pictures.
        public void DrawArms(Graphics g, float s, ArmShape[] shapes, ArmPose[] poses) { DrawArms(g, s, shapes, null, poses); }

        public void DrawArms(Graphics g, float s, ArmShape[] shapes, PointF[][] centerlines, ArmPose[] poses)
        {
            Prepare(s);
            using (Brush fill = new SolidBrush(Arms.Fill))
            using (Brush ink = new SolidBrush(Arms.Ink))
            using (Pen mark = new Pen(Arms.Mark, 7))
            {
                mark.StartCap = LineCap.Round; mark.EndCap = LineCap.Round;
                for (int i = 0; i < shapes.Length; i++)
                {
                    if (Arms.Pictures[i] != null && centerlines != null)
                        LayStrips(g, Arms.Pictures[i], centerlines[i], ArmSpec.Both[i].Out, Arms.Thickness[i]);
                    else
                    {
                        g.FillPolygon(fill, shapes[i].Fill);
                        foreach (PointF[] line in shapes[i].Ink) g.FillPolygon(ink, line);
                        g.DrawLine(mark, shapes[i].MarkFrom, shapes[i].MarkTo);
                    }
                    // The hand turns about the wrist, from how it lies in the drawing.
                    ArmSpec spec = ArmSpec.Both[i];
                    GraphicsState state = g.Save();
                    g.TranslateTransform((float)poses[i].X, (float)poses[i].Y);
                    g.RotateTransform((float)((poses[i].Angle - spec.RestAngle) * 180 / Math.PI));
                    g.TranslateTransform(spec.HandBox.X - spec.Wrist.X, spec.HandBox.Y - spec.Wrist.Y);
                    DrawLayer(g, scaledHands[i], preparedK);
                    g.Restore(state);
                }
            }
        }

        // Lays an arm's picture along its middle line: the picture is cut into equal strips from shoulder
        // to wrist, and each strip sits on its stretch of the line, turned to follow it, so the picture
        // bends with the arm. It runs on a little under the hand so no gap opens at the wrist. The left
        // arm's picture is mirrored, so both pictures are drawn the same way round.
        private static void LayStrips(Graphics g, Bitmap picture, PointF[] p, double outward, float thickness)
        {
            if (p == null || p.Length < 2) return;
            float[] s = new float[p.Length];
            for (int i = 1; i < p.Length; i++)
                s[i] = s[i - 1] + (float)Math.Sqrt((p[i].X - p[i - 1].X) * (p[i].X - p[i - 1].X) + (p[i].Y - p[i - 1].Y) * (p[i].Y - p[i - 1].Y));
            float total = s[p.Length - 1], length = total + 12;
            if (total <= 0) return;
            float slice = (float)picture.Width / StripCount;
            for (int j = 0; j < StripCount; j++)
            {
                float from = length * j / StripCount, to = length * (j + 1) / StripCount, d = (from + to) / 2;
                int k = 1;
                while (k < p.Length - 1 && s[k] < d) k++;
                PointF a = p[k - 1], b = p[k];
                float seg = Math.Max(1e-6f, s[k] - s[k - 1]), u = (d - s[k - 1]) / seg;   // Past the wrist this carries on straight.
                GraphicsState state = g.Save();
                g.TranslateTransform(a.X + (b.X - a.X) * u, a.Y + (b.Y - a.Y) * u);
                g.RotateTransform((float)(Math.Atan2(b.Y - a.Y, b.X - a.X) * 180 / Math.PI));
                if (outward < 0) g.ScaleTransform(1, -1);
                // A hair wider than its stretch, so no seams show between strips. Each strip's edges
                // blend with the next slice of the same picture, so they join up.
                float w = to - from + 1.5f;
                g.DrawImage(picture, new RectangleF(-w / 2, -thickness / 2, w, thickness),
                            new RectangleF(slice * j, 0, slice, picture.Height), GraphicsUnit.Pixel);
                g.Restore(state);
            }
        }

        // Draws a layer shrunk by k back at sprite-pixel coordinates (so at about 1:1 on screen).
        private static void DrawLayer(Graphics g, Bitmap layer, float k)
        {
            g.DrawImage(layer, new RectangleF(0, 0, layer.Width / k, layer.Height / k));
        }

        // Opaque area of a frame, in canvas points.
        public static RectangleF OpaqueBounds(Bitmap frame, float s)
        {
            byte[] px = Pixels.Read(frame);
            int w = frame.Width, h = frame.Height, minX = w, minY = h, maxX = -1, maxY = -1;
            for (int y = 0; y < h; y++)
                for (int x = 0; x < w; x++)
                    if (px[(y * w + x) * 4 + 3] > 8)
                    {
                        if (x < minX) minX = x;
                        if (x > maxX) maxX = x;
                        if (y < minY) minY = y;
                        maxY = y;
                    }
            if (maxX < 0) return new RectangleF(0, 0, CanvasWidth, CanvasHeight);
            return new RectangleF(minX / s, minY / s, (maxX - minX + 1) / s, (maxY - minY + 1) / s);
        }

        private void DisposeScaled()
        {
            foreach (Bitmap b in new Bitmap[] { scaledHead, scaledBlank, scaledLeft, scaledRight, scaledBody, scaledBlankBody, scaledHands[0], scaledHands[1] })
                if (b != null) b.Dispose();
            scaledHead = scaledBlank = scaledLeft = scaledRight = scaledBody = scaledBlankBody = null;
            scaledHands[0] = scaledHands[1] = null;
            preparedScale = -1;
        }

        public void Dispose()
        {
            DisposeScaled();
            head.Dispose(); blankEyedHead.Dispose(); leftArm.Dispose(); rightArm.Dispose();
            body.Dispose(); blankEyedBody.Dispose(); hands[0].Dispose(); hands[1].Dispose();
            foreach (Cutout c in Pupils) if (c != null) c.Image.Dispose();
            foreach (Cutout c in EyeInteriors) if (c != null) c.Image.Dispose();
        }
    }
}
