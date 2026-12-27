using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using InterTwin.Core;

namespace InterTwin.App;

/// <summary>
/// Watches the mouse and keyboard of this PC, and keeps them away from Windows while they steer the Mac.
///
/// Windows offers "low-level hooks" for this: it asks InterTwin about each event before anyone else
/// sees it. The mouse is only watched while a Mac is connected, the keyboard only while the
/// pointer is on the Mac.
/// </summary>
internal sealed class LocalInput : IDisposable
{
    private const int KeyboardHook = 13; // WH_KEYBOARD_LL
    private const int MouseHook = 14;    // WH_MOUSE_LL

    private const ushort EscapeCode = 0x01;

    private static readonly TimeSpan ExitLimit = TimeSpan.FromSeconds(3);
    /// <summary>What the program that the files come from needs to notice Escape.</summary>
    private static readonly TimeSpan CancelTime = TimeSpan.FromMilliseconds(100);

    private readonly Action<Frame> send;
    private readonly Action<string[]> offerFiles;
    private readonly FileCatcher catcher = new();
    private readonly Thread thread;
    private readonly LocalPointer pointer;
    private readonly LocalKeys keys;
    // Kept in fields, because Windows holds on to them without .NET knowing.
    private readonly HookCallback onMouse;
    private readonly HookCallback onKeyboard;
    private readonly ManualResetEventSlim isReady = new();
    private HiddenPointer? cover;
    private bool saidFilesAreComing;
    private IntPtr mouse;
    private IntPtr keyboard;

    /// <param name="send">For the Mac.</param>
    /// <param name="offerFiles">Called when the person drags files over to the Mac.</param>
    /// <param name="dropFiles">Called when they let go, on whichever computer. It may be a plain click too.</param>
    public LocalInput(Action<Frame> send, Action<string[]> offerFiles, Action dropFiles)
    {
        this.send = send;
        this.offerFiles = offerFiles;
        pointer = new LocalPointer(send)
        {
            DraggedToEdge = AtEdgeWithSomething,
            LeftReleased = () =>
            {
                if (pointer!.IsCaptured) { dropFiles(); }
                catcher.Forget();
            },
        };
        keys = new LocalKeys(send);
        onMouse = HandleMouse;
        onKeyboard = HandleKeyboard;
        // Windows waits for the hook before it moves the pointer, so nothing else may run on this thread.
        thread = new Thread(Run) { IsBackground = true, Name = "Local input", Priority = ThreadPriority.Highest };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        isReady.Wait();
    }

    /// <summary>Starts watching for the edge. Call it again when the monitors change.</summary>
    public void Watch(IReadOnlyList<ScreenInfo> screens) => OnThread(() =>
    {
        pointer.Screens = screens;
        if (mouse == IntPtr.Zero) { mouse = Hook(MouseHook, onMouse); }
    });

    /// <summary>For when the link ends.</summary>
    public void Stop() => OnThread(() =>
    {
        pointer.IsMacHere = false;
        Free();
        Unhook(ref mouse);
    });

    public void SetMacHere(bool isHere) => OnThread(() => pointer.IsMacHere = isHere);

    public void Capture() => OnThread(() =>
    {
        if (mouse == IntPtr.Zero) { return; }
        string[]? files = catcher.Files;
        bool carriesFiles = pointer.Capture(files != null);
        if (keyboard == IntPtr.Zero) { keyboard = Hook(KeyboardHook, onKeyboard); }
        cover!.ShowAt(Cursor.Position);
        if (carriesFiles)
        {
            offerFiles(files!);
            _ = EndWindowsDragAsync();
        }
        else if (saidFilesAreComing) { send(new Frame(FrameType.Button, 0, 0)); } // let go in the meantime
        saidFilesAreComing = false;
    });

    /// <param name="place">Puts the pointer where it comes back.</param>
    public void EndCapture(Action place) => OnThread(() =>
    {
        Free();
        place();
    });

    /// <summary>Each computer gets its own mouse and keyboard back, for example before the screen locks.</summary>
    public void Separate() => OnThread(() =>
    {
        if (pointer.IsCaptured) { TakeBackNow(); }
        else if (pointer.IsMacHere) { send(new Frame(FrameType.Back)); }
    });

    public void Dispose()
    {
        Stop();
        OnThread(Application.ExitThread);
        thread.Join(ExitLimit); // a window that is still open while the program ends can crash it
        catcher.Dispose(); // last, because the other thread uses it
    }

    /// <summary>The Mac decides whether it's there, but it needs to know that files come along.</summary>
    private void AtEdgeWithSomething(byte[] placeAndPush)
    {
        if (catcher.Files == null)
        {
            catcher.AskAt(Cursor.Position);
            return;
        }
        saidFilesAreComing = true;
        send(new Frame(FrameType.DragEdge, placeAndPush));
    }

    /// <summary>
    /// The drag goes on over there. Escape comes first, because letting go would drop the files on
    /// whatever is at the edge.
    /// </summary>
    private static async Task EndWindowsDragAsync()
    {
        NativeInput.Key(EscapeCode, false, down: true);
        NativeInput.Key(EscapeCode, false, down: false);
        await Task.Delay(CancelTime).ConfigureAwait(false);
        NativeInput.Mouse(NativeInput.LeftUp);
    }

    private void Run()
    {
        using (cover = new HiddenPointer())
        {
            _ = cover.Handle; // creates the window, so that BeginInvoke works
            isReady.Set();
            Application.Run();
        }
    }

    private void OnThread(Action action) => cover!.BeginInvoke(action);

    private void TakeBackNow()
    {
        if (!pointer.IsCaptured) { return; }
        Free();
        send(new Frame(FrameType.Back));
    }

    private void Free()
    {
        pointer.EndCapture();
        cover!.Hide();
        UnhookKeyboardIfDone();
    }

    /// <summary>If you still hold a key, Windows must not see it go up, because it never saw it go down.</summary>
    private void UnhookKeyboardIfDone()
    {
        if (!pointer.IsCaptured && !keys.HoldsKeys) { Unhook(ref keyboard); }
    }

    private IntPtr HandleMouse(int code, IntPtr message, IntPtr data)
    {
        if (code >= 0)
        {
            MouseEvent e = (MouseEvent)Marshal.PtrToStructure(data, typeof(MouseEvent));
            if (e.ExtraInfo != NativeInput.Signature && HandleMouse((int)message, e)) { return (IntPtr)1; }
        }
        return CallNextHookEx(IntPtr.Zero, code, message, data);
    }

    private bool HandleMouse(int message, MouseEvent e)
    {
        short high = (short)(e.Data >> 16);
        switch (message)
        {
            case 0x200: // WM_MOUSEMOVE
                Point now = Cursor.Position;
                return pointer.Moved(e.X, e.Y, now.X, now.Y);
            case 0x201: return pointer.Button(0, down: true);
            case 0x202: return pointer.Button(0, down: false);
            case 0x204: return pointer.Button(1, down: true);
            case 0x205: return pointer.Button(1, down: false);
            case 0x207: return pointer.Button(2, down: true);
            case 0x208: return pointer.Button(2, down: false);
            case 0x20A: return pointer.Wheel(0, high);
            case 0x20E: return pointer.Wheel(high, 0);
            default: return pointer.IsCaptured; // extra buttons do nothing on the Mac
        }
    }

    private IntPtr HandleKeyboard(int code, IntPtr message, IntPtr data)
    {
        if (code >= 0)
        {
            KeyboardEvent e = (KeyboardEvent)Marshal.PtrToStructure(data, typeof(KeyboardEvent));
            if (e.ExtraInfo != NativeInput.Signature)
            {
                bool isExtended = (e.Flags & 0x01) != 0, down = (e.Flags & 0x80) == 0;
                switch (keys.Key((int)e.Code, isExtended, down, pointer.IsCaptured, KeyboardLayout.OfWindowInFront()))
                {
                    case LocalKeys.Answer.BackToWindows:
                        TakeBackNow();
                        NativeInput.Key(0x38, false, down: true); // Windows hasn't seen Alt yet
                        NativeInput.Key((ushort)e.Code, false, down: true);
                        return (IntPtr)1;
                    case LocalKeys.Answer.Swallow:
                        if (!down) { UnhookKeyboardIfDone(); }
                        return (IntPtr)1;
                }
            }
        }
        return CallNextHookEx(IntPtr.Zero, code, message, data);
    }

    private static IntPtr Hook(int kind, HookCallback callback)
    {
        IntPtr hook = SetWindowsHookEx(kind, callback, GetModuleHandle(null), 0);
        return hook != IntPtr.Zero ? hook : throw new Win32Exception();
    }

    private static void Unhook(ref IntPtr hook)
    {
        if (hook != IntPtr.Zero) { UnhookWindowsHookEx(hook); }
        hook = IntPtr.Zero;
    }

    /// <summary>
    /// A tiny, nearly invisible window under the resting pointer. A program can only hide the pointer
    /// over its own windows, so without it the arrow would stay visible at the edge.
    /// </summary>
    private sealed class HiddenPointer : OverlayWindow
    {
        public HiddenPointer()
        {
            using Bitmap empty = new(32, 32);
            Cursor = new Cursor(empty.GetHicon());
        }

        public override void ShowAt(Point center)
        {
            base.ShowAt(center);
            // Windows only changes the pointer's look when it moves.
            NativeInput.Mouse(NativeInput.Move, 1);
            NativeInput.Mouse(NativeInput.Move, -1);
        }
    }

    private delegate IntPtr HookCallback(int code, IntPtr message, IntPtr data);

    [StructLayout(LayoutKind.Sequential)]
    private struct MouseEvent
    {
        public int X;
        public int Y;
        public int Data;
        public uint Flags;
        public uint Time;
        public IntPtr ExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct KeyboardEvent
    {
        public uint Key;
        public uint Code;
        public uint Flags;
        public uint Time;
        public IntPtr ExtraInfo;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr SetWindowsHookEx(int kind, HookCallback callback, IntPtr module, uint thread);

    [DllImport("user32.dll")]
    private static extern bool UnhookWindowsHookEx(IntPtr hook);

    [DllImport("user32.dll")]
    private static extern IntPtr CallNextHookEx(IntPtr hook, int code, IntPtr message, IntPtr data);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr GetModuleHandle(string? name);
}
