using System;
using System.Drawing;
using System.IO;

namespace OnkeyDesktopPet
{
    // A look Onkey can wear: a whole sprite shaped like Onkey.png with his eyes, arms and hands in
    // the same places, so the rig, blinking and watching eyes work on every skin. There's his own
    // look and one you add yourself, drawn on Assets/Skins/Template. Mac/Sources/Skin.swift matches.
    public sealed class Skin
    {
        public const string TemplateUrl = "https://github.com/nolpearce/onkey/tree/main/Assets/Skins/Template";

        public string Id, Name, Caption;
        public string File;          // Under Assets, or a full path.
        public bool Mouth;           // Opens a mouth over his lips when he makes his sound.
        // Below his ears, his body ends here at each side and the rig's arms come out from under it.
        public float BodyLeft = 606, BodyRight = 1150;
        public bool MeasureBody;     // Finds those in the picture instead, for a skin you add.
        // Made in the skin builder: where its eyes and mouth are, its colours and arm pictures.
        public SkinExtras Extras;

        public static readonly Skin Classic = new Skin
        {
            Id = "classic", Name = "Classic", Caption = "good old Onkey", File = "Onkey.png", Mouth = true
        };

        // The skin you added. Its face could be anything, so no mouth opens over it unless it was made
        // in the skin builder, which says where the mouth goes.
        public static Skin Custom(string path)
        {
            SkinExtras extras = System.IO.File.Exists(path) ? SkinExtras.Read(path) : null;
            return new Skin
            {
                Id = "custom", Name = extras != null && !string.IsNullOrEmpty(extras.Name) ? extras.Name : "My skin",
                Caption = extras != null ? "built by you" : "one of a kind", File = path, MeasureBody = true,
                Mouth = extras != null && extras.MouthOn, Extras = extras
            };
        }

        // Kept with his settings, outside the app's folder, so updates leave it alone.
        public static string CustomPath
        {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Onkey", "Skins", "custom.png"); }
        }
        public static bool HasCustom { get { return System.IO.File.Exists(CustomPath); } }

        public static Skin Find(string id)
        {
            return id == "custom" && HasCustom ? Custom(CustomPath) : Classic;
        }

        // Checks a picture will work as a skin and keeps a copy of it as yours, replacing the last
        // one. Throws InvalidDataException, with what to fix, if it won't.
        public static void Add(string picture)
        {
            string folder = Path.GetDirectoryName(CustomPath), copy = Path.Combine(folder, "new.png");
            Directory.CreateDirectory(folder);
            System.IO.File.WriteAllBytes(copy, System.IO.File.ReadAllBytes(picture));
            try
            {
                Check(copy);
                System.IO.File.Copy(copy, CustomPath, true);
            }
            finally { System.IO.File.Delete(copy); }
        }

        private static void Check(string path)
        {
            Image opened;
            // GDI+ reports a file it can't read as being out of memory.
            try { opened = Image.FromFile(path); }
            catch (Exception) { throw new InvalidDataException("That file isn't a picture Onkey can open. Save it as a PNG."); }
            using (opened)
            {
                // Bigger is fine if it's the same shape; he's scaled to fit.
                int w = opened.Width, h = opened.Height;
                if (w != h * 2 || w < 1774 || w > 1774 * 4)
                    throw new InvalidDataException("The picture is " + w + " x " + h + ". It needs to be 1774 x 887, the size of the template.");
                using (Bitmap small = new Bitmap(opened, 1774, 887))
                    if (small.GetPixel(10, 10).A >= 100 || small.GetPixel(1763, 10).A >= 100)
                        throw new InvalidDataException("The picture has a solid background. Save it as a PNG with a transparent background, with the template's guides hidden.");
            }
            try { new OnkeyRenderer(path, Custom(path)).Dispose(); }
            catch (InvalidDataException)
            {
                throw new InvalidDataException("Onkey couldn't find both eyes. Each one needs a solid black pupil where the template marks it, "
                    + "with white all the way round and a coloured edge round the white.");
            }
        }
    }
}
