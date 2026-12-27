using System;
using System.Linq;
using System.Runtime.InteropServices;

namespace InterTwin.App;

/// <summary>The Windows function that simulates mouse and keyboard.</summary>
internal static class NativeInput
{
    public const uint Move = 0x0001;
    public const uint LeftDown = 0x0002;
    public const uint LeftUp = 0x0004;
    public const uint RightDown = 0x0008;
    public const uint RightUp = 0x0010;
    public const uint MiddleDown = 0x0020;
    public const uint MiddleUp = 0x0040;
    public const uint Wheel = 0x0800;
    public const uint HorizontalWheel = 0x1000;
    public const uint AllScreens = 0x4000;
    public const uint Absolute = 0x8000;

    /// <summary>Marks InterTwin's own events ("ITwn"), so it doesn't mistake them for the person's.</summary>
    public static readonly IntPtr Signature = (IntPtr)0x4954776E;

    private const uint MouseType = 0;
    private const uint KeyboardType = 1;
    private const uint ExtendedKey = 0x1;
    private const uint KeyUp = 0x2;
    private const uint Unicode = 0x4;
    private const uint ScanCode = 0x8;

    public static void Mouse(uint flags, int x = 0, int y = 0, int data = 0) =>
        Send(new Input { Type = MouseType, Data = { Mouse = new MouseInput { X = x, Y = y, Data = data, Flags = flags, ExtraInfo = Signature } } });

    public static void Key(ushort code, bool isExtended, bool down) =>
        Send(Keyboard(code, ScanCode | (isExtended ? ExtendedKey : 0) | (down ? 0 : KeyUp)));

    public static void Text(string text) =>
        Send(text.SelectMany(unit => new[] { Keyboard(unit, Unicode), Keyboard(unit, Unicode | KeyUp) }).ToArray());

    private static Input Keyboard(ushort code, uint flags) =>
        new() { Type = KeyboardType, Data = { Keyboard = new KeyboardInput { Code = code, Flags = flags, ExtraInfo = Signature } } };

    private static void Send(params Input[] inputs) => SendInput((uint)inputs.Length, inputs, Marshal.SizeOf(typeof(Input)));

    [StructLayout(LayoutKind.Sequential)]
    private struct Input
    {
        public uint Type;
        public InputData Data;
    }

    [StructLayout(LayoutKind.Explicit)]
    private struct InputData
    {
        [FieldOffset(0)] public MouseInput Mouse;
        [FieldOffset(0)] public KeyboardInput Keyboard;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MouseInput
    {
        public int X;
        public int Y;
        public int Data;
        public uint Flags;
        public uint Time;
        public IntPtr ExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct KeyboardInput
    {
        public ushort VirtualKey;
        public ushort Code;
        public uint Flags;
        public uint Time;
        public IntPtr ExtraInfo;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern uint SendInput(uint count, Input[] inputs, int size);
}
