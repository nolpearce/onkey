using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace OnkeyDesktopPet
{
    // Where Onkey can walk on a screen. Windows' own "work area" isn't enough: it can still
    // leave room for the taskbar after the taskbar has been set to hide itself, and it's often
    // out of date for a while after signing in (Onkey starts before the taskbar settles). So
    // this looks at the taskbars themselves each time: one that's showing is stood on, one
    // that's hidden (auto-hide, a full-screen app in front, or simply not there) isn't.
    internal static class ScreenArea
    {
        public static Rectangle At(Point point, bool aboveTaskbar)
        {
            return For(Screen.FromPoint(point), aboveTaskbar);
        }

        public static Rectangle For(Screen screen, bool aboveTaskbar)
        {
            Rectangle bounds = screen.Bounds;
            try
            {
                if (!aboveTaskbar || FullScreenWindowOn(bounds, IntPtr.Zero)) return bounds;
                Rectangle area = LiveWorkArea(bounds, screen.WorkingArea);
                bool autoHide = (AutoHideState() & AbsAutoHide) != 0;
                foreach (IntPtr bar in Taskbars())
                {
                    Rect r;
                    if (!GetWindowRect(bar, out r)) continue;
                    Rectangle rect = Rectangle.FromLTRB(r.Left, r.Top, r.Right, r.Bottom);
                    Rectangle seen = Rectangle.Intersect(rect, bounds);
                    if (seen.Width <= 0 || seen.Height <= 0) continue;   // On another screen.
                    bool across = rect.Width >= rect.Height;
                    bool low = rect.Top + rect.Height / 2 > bounds.Top + bounds.Height / 2;
                    bool right = rect.Left + rect.Width / 2 > bounds.Left + bounds.Width / 2;
                    // A hidden auto-hide taskbar leaves a sliver of a few pixels on screen.
                    bool hidden = autoHide || !IsWindowVisible(bar) || (across ? seen.Height : seen.Width) < 8;
                    if (across && low) area = Rectangle.FromLTRB(area.Left, area.Top, area.Right, hidden ? bounds.Bottom : Math.Min(area.Bottom, seen.Top));
                    else if (across) area = Rectangle.FromLTRB(area.Left, hidden ? bounds.Top : Math.Max(area.Top, seen.Bottom), area.Right, area.Bottom);
                    else if (right) area = Rectangle.FromLTRB(area.Left, area.Top, hidden ? bounds.Right : Math.Min(area.Right, seen.Left), area.Bottom);
                    else area = Rectangle.FromLTRB(hidden ? bounds.Left : Math.Max(area.Left, seen.Right), area.Top, area.Right, area.Bottom);
                }
                area = Rectangle.Intersect(area, bounds);
                // Anything odd (a taskbar filling half the screen?) falls back to what Windows says.
                if (area.Width < bounds.Width / 2 || area.Height < bounds.Height / 2) return screen.WorkingArea;
                return area;
            }
            catch (Exception ex)
            {
                Log.Error("Finding where the taskbar is", ex);
                return screen.WorkingArea;
            }
        }

        // Whether the window in front (other than the given one) covers this whole screen, as
        // full-screen videos, games and slideshows do. The desktop itself doesn't count.
        public static bool FullScreenWindowOn(Rectangle bounds, IntPtr except)
        {
            IntPtr front = Native.GetForegroundWindow();
            if (front == IntPtr.Zero || front == except) return false;
            System.Text.StringBuilder name = new System.Text.StringBuilder(32);
            Native.GetClassName(front, name, name.Capacity);
            string kind = name.ToString();
            if (kind == "Progman" || kind == "WorkerW" || kind == "Shell_TrayWnd" || kind == "Shell_SecondaryTrayWnd") return false;
            Native.Rect r;
            if (!Native.GetWindowRect(front, out r)) return false;
            return r.Left <= bounds.Left && r.Top <= bounds.Top && r.Right >= bounds.Right && r.Bottom >= bounds.Bottom;
        }

        // The work area as Windows has it right now (WinForms keeps its own copy, which can lag).
        private static Rectangle LiveWorkArea(Rectangle bounds, Rectangle fallback)
        {
            IntPtr monitor = MonitorFromPoint(new Native.Point(bounds.Left + bounds.Width / 2, bounds.Top + bounds.Height / 2), 2);
            MonitorInfo info = new MonitorInfo();
            info.Size = Marshal.SizeOf(typeof(MonitorInfo));
            if (monitor == IntPtr.Zero || !GetMonitorInfo(monitor, ref info)) return fallback;
            return Rectangle.FromLTRB(info.Work.Left, info.Work.Top, info.Work.Right, info.Work.Bottom);
        }

        private static uint AutoHideState()
        {
            AppBarData data = new AppBarData();
            data.Size = Marshal.SizeOf(typeof(AppBarData));
            return (uint)SHAppBarMessage(AbmGetState, ref data).ToInt64();
        }

        // The main taskbar and the ones on other screens.
        private static List<IntPtr> Taskbars()
        {
            List<IntPtr> bars = new List<IntPtr>();
            IntPtr main = FindWindow("Shell_TrayWnd", null);
            if (main != IntPtr.Zero) bars.Add(main);
            IntPtr other = IntPtr.Zero;
            while (bars.Count < 16 && (other = FindWindowEx(IntPtr.Zero, other, "Shell_SecondaryTrayWnd", null)) != IntPtr.Zero)
                bars.Add(other);
            return bars;
        }

        private const uint AbmGetState = 4, AbsAutoHide = 1;

        [StructLayout(LayoutKind.Sequential)] private struct Rect { public int Left, Top, Right, Bottom; }
        [StructLayout(LayoutKind.Sequential)] private struct MonitorInfo { public int Size; public Rect Monitor, Work; public uint Flags; }
        [StructLayout(LayoutKind.Sequential)] private struct AppBarData
        {
            public int Size; public IntPtr Window; public uint CallbackMessage, Edge; public Rect Rect; public IntPtr Param;
        }

        [DllImport("shell32.dll")] private static extern IntPtr SHAppBarMessage(uint message, ref AppBarData data);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr FindWindow(string className, string title);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string className, string title);
        [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out Rect rect);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
        [DllImport("user32.dll")] private static extern IntPtr MonitorFromPoint(Native.Point point, uint flags);
        [DllImport("user32.dll")] private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);
    }
}
