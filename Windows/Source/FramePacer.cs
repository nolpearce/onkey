using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

namespace OnkeyDesktopPet
{
    // Runs Onkey's frames at the chosen rate. A WinForms Timer can't do this: its ticks only
    // arrive when nothing else is waiting, so while he's dragged the stream of mouse moves
    // starved them and he slowed right down. Instead a background thread keeps time and posts
    // each frame to the UI thread, and posted messages are handled before mouse input. It also
    // keeps much better time than the 15.6 ms steps a Timer is stuck with, so 60 fps is 60.
    internal sealed class FramePacer : IDisposable
    {
        private readonly Control owner;
        private readonly Action frame;
        private readonly MethodInvoker run;
        private readonly Thread thread;
        private volatile bool running = true;
        private long periodTicks;           // Stopwatch ticks per frame.
        private int queued;                 // 1 while a frame is posted and not yet finished.
        private IntPtr waitable;            // A high-resolution waitable timer, where Windows has them.
        private bool raisedResolution;      // Otherwise, timeBeginPeriod(1) so Sleep is accurate.

        public FramePacer(Action frame, double fps)
        {
            this.frame = frame;
            run = Run;
            // A hidden control on the UI thread to post frames through.
            owner = new Control();
            owner.CreateControl();
            IntPtr unused = owner.Handle;
            Fps = fps;
            thread = new Thread(Loop);
            thread.IsBackground = true;
            thread.Name = "Onkey frames";
            thread.Priority = ThreadPriority.AboveNormal;
            thread.Start();
        }

        public double Fps
        {
            set { Interlocked.Exchange(ref periodTicks, (long)(Stopwatch.Frequency / Math.Max(5, Math.Min(240, value)))); }
        }

        private void Run()
        {
            try { if (running) frame(); }
            finally { Interlocked.Exchange(ref queued, 0); }
        }

        private void Loop()
        {
            try
            {
                // CREATE_WAITABLE_TIMER_HIGH_RESOLUTION (Windows 10 1803 and later), TIMER_ALL_ACCESS.
                try { waitable = CreateWaitableTimerExW(IntPtr.Zero, null, 0x2, 0x1F0003); }
                catch (Exception) { waitable = IntPtr.Zero; }
                if (waitable == IntPtr.Zero)
                {
                    try { raisedResolution = timeBeginPeriod(1) == 0; }
                    catch (Exception) { }
                }
                Log.Info("Frames paced by " + (waitable != IntPtr.Zero ? "a high-resolution timer" : raisedResolution ? "Sleep at 1 ms" : "Sleep"));
                Stopwatch watch = Stopwatch.StartNew();
                long next = watch.ElapsedTicks;
                while (running)
                {
                    long period = Interlocked.Read(ref periodTicks);
                    next += period;
                    long now = watch.ElapsedTicks;
                    // Fell well behind (a slow frame, or the PC asleep): start counting afresh
                    // instead of rushing to catch up.
                    if (next < now - period) next = now + period;
                    Wait((next - now) * 1000.0 / Stopwatch.Frequency);
                    if (!running) break;
                    // Skip this frame if the last one hasn't finished, so a slow frame can't
                    // pile up a queue and leave no time for the mouse.
                    if (Interlocked.CompareExchange(ref queued, 1, 0) != 0) continue;
                    try { owner.BeginInvoke(run); }
                    catch (Exception)
                    {
                        // The UI thread is gone: Onkey is exiting.
                        Interlocked.Exchange(ref queued, 0);
                        if (owner.IsDisposed || !owner.IsHandleCreated) break;
                    }
                }
            }
            catch (Exception ex) { Log.Error("Pacing frames", ex); }
            finally
            {
                if (waitable != IntPtr.Zero) { CloseHandle(waitable); waitable = IntPtr.Zero; }
                if (raisedResolution) { timeEndPeriod(1); raisedResolution = false; }
            }
        }

        private void Wait(double ms)
        {
            if (ms <= 0) return;
            if (waitable != IntPtr.Zero)
            {
                long due = -(long)(ms * 10000);   // Relative, in 100 ns units.
                if (SetWaitableTimer(waitable, ref due, 0, IntPtr.Zero, IntPtr.Zero, false))
                {
                    WaitForSingleObject(waitable, 1000);
                    return;
                }
            }
            Thread.Sleep(Math.Max(1, (int)Math.Round(ms)));
        }

        public void Dispose()
        {
            running = false;
            try { if (thread != null) thread.Join(500); }
            catch (Exception) { }
            owner.Dispose();
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateWaitableTimerExW(IntPtr attributes, string name, uint flags, uint access);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetWaitableTimer(IntPtr timer, ref long dueTime, int period, IntPtr completion, IntPtr argument, bool resume);
        [DllImport("kernel32.dll")]
        private static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);
        [DllImport("kernel32.dll")]
        private static extern bool CloseHandle(IntPtr handle);
        [DllImport("winmm.dll")]
        private static extern uint timeBeginPeriod(uint period);
        [DllImport("winmm.dll")]
        private static extern uint timeEndPeriod(uint period);
    }
}
