using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;

namespace OnkeyDesktopPet
{
    // A look Onkey can wear: a whole sprite the size of Onkey.png with his eyes, arms and hands in
    // the same places, so the rig, blinking and watching eyes work on every skin. Besides Classic,
    // skins are your own drawings: PNGs added from the Look tab, kept in %APPDATA%\Onkey\Skins.
    // The template for drawing one is in Assets\Skins\Template. Mac/Sources/Skin.swift matches.
    public sealed class Skin
    {
        public string Id, Name, Caption;
        public string File;          // Under Assets, or the full path of one of your own.
        public Rectangle LidSample;  // Sprite pixels whose colour his eyelids take.
        public bool Mouth;           // Opens a mouth over his lips when he makes his sound.
        // Below his ears, his body ends here at each side and the rig's arms come out from under it.
        public float BodyLeft = 606, BodyRight = 1150;
        public bool IsCustom;

        public const int Width = 1774, Height = 887;
        public const string CustomPrefix = "custom:";

        public static readonly Skin Classic = new Skin
        {
            Id = "classic", Name = "Classic", Caption = "good old Onkey", File = "Onkey.png",
            LidSample = new Rectangle(748, 405, 10, 10), Mouth = true
        };

        public static string Folder
        {
            get { return Path.Combine(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Onkey"), "Skins"); }
        }

        // One of your own, drawn on the template: his body may reach the template's green lines,
        // and no mouth opens, since his face is whatever you drew.
        public static Skin Custom(string path)
        {
            return new Skin
            {
                Id = CustomPrefix + Path.GetFileName(path), Name = Path.GetFileNameWithoutExtension(path),
                Caption = "your own drawing", File = path, LidSample = Classic.LidSample, Mouth = false,
                BodyLeft = 470, BodyRight = 1330, IsCustom = true
            };
        }

        // Classic, then your own skins by name. Any PNG put in the folder counts.
        public static Skin[] All
        {
            get
            {
                List<Skin> skins = new List<Skin>();
                skins.Add(Classic);
                try
                {
                    if (Directory.Exists(Folder))
                    {
                        string[] files = Directory.GetFiles(Folder, "*.png");
                        Array.Sort(files, StringComparer.OrdinalIgnoreCase);
                        foreach (string file in files) skins.Add(Custom(file));
                    }
                }
                catch (Exception ex) { Log.Error("Listing your skins", ex); }
                return skins.ToArray();
            }
        }

        public static Skin Find(string id)
        {
            foreach (Skin skin in All) if (skin.Id == id) return skin;
            return Classic;
        }

        // Makes the skins folder, with a copy of the drawing template in it, so the file picker
        // opens somewhere useful.
        public static void PrepareFolder(string assetFolder)
        {
            try
            {
                Directory.CreateDirectory(Folder);
                string template = Path.Combine(Path.Combine(assetFolder, "Skins"), "Template");
                string copy = Path.Combine(Folder, "Template");
                if (Directory.Exists(template) && !Directory.Exists(copy))
                {
                    Directory.CreateDirectory(copy);
                    foreach (string file in Directory.GetFiles(template))
                        System.IO.File.Copy(file, Path.Combine(copy, Path.GetFileName(file)));
                }
            }
            catch (Exception ex) { Log.Error("Making the skins folder", ex); }
        }

        // Copies a picture into the skins folder as a new skin, scaled to the sprite's size, once a
        // renderer has found his eyes in it. Returns null, with a few words on what's wrong in
        // `problem`, if it can't be used.
        public static Skin Add(string source, out string problem)
        {
            problem = null;
            string trial = Path.Combine(Path.GetTempPath(), "onkey-skin-" + Guid.NewGuid().ToString("N") + ".png");
            try
            {
                try
                {
                    using (Image picture = Image.FromFile(source))
                    {
                        double ratio = (double)picture.Width / picture.Height;
                        if (Math.Abs(ratio - (double)Width / Height) >= 0.04) { problem = "needs 1774 x 887, like the template"; return null; }
                        using (Bitmap sized = new Bitmap(Width, Height, PixelFormat.Format32bppArgb))
                        {
                            using (Graphics g = Graphics.FromImage(sized))
                            {
                                g.Clear(Color.Transparent);
                                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                                g.DrawImage(picture, new Rectangle(0, 0, Width, Height));
                            }
                            sized.Save(trial, ImageFormat.Png);
                        }
                    }
                }
                catch (Exception ex) { Log.Error("Opening " + source + " as a skin", ex); problem = "couldn't open that picture"; return null; }

                try { using (new OnkeyRenderer(trial, Custom(trial))) { } }
                catch (Exception ex) { Log.Error("Finding his eyes in " + source, ex); problem = "couldn't find his eyes in it"; return null; }

                string name = Path.GetFileNameWithoutExtension(source);
                foreach (char c in Path.GetInvalidFileNameChars()) name = name.Replace(c.ToString(), "");
                name = name.Trim();
                if (name.Length == 0 || name.Equals("onkey", StringComparison.OrdinalIgnoreCase)) name = "My skin";
                if (name.Length > 24) name = name.Substring(0, 24).Trim();
                try
                {
                    Directory.CreateDirectory(Folder);
                    string dest = Path.Combine(Folder, name + ".png");
                    for (int n = 2; System.IO.File.Exists(dest); n++) dest = Path.Combine(Folder, name + " " + n + ".png");
                    System.IO.File.Copy(trial, dest);
                    return Custom(dest);
                }
                catch (Exception ex) { Log.Error("Saving a new skin", ex); problem = "couldn't save it"; return null; }
            }
            finally
            {
                try { if (System.IO.File.Exists(trial)) System.IO.File.Delete(trial); } catch (Exception) { }
            }
        }

        // Deletes one of your own skins.
        public static void Remove(Skin skin)
        {
            if (!skin.IsCustom) return;
            try { System.IO.File.Delete(skin.File); }
            catch (Exception ex) { Log.Error("Removing the " + skin.Name + " skin", ex); }
        }
    }
}
