using System.Collections.Generic;
using System.Linq;
using InterTwin.Core;
using Xunit;

namespace InterTwin.Tests;

/// <summary>The way back: mouse and keyboard of the PC steer the Mac.</summary>
public class LocalInputTests
{
    private readonly List<Frame> sent = new();
    private readonly LocalPointer pointer;
    private readonly LocalKeys keys;

    public LocalInputTests()
    {
        pointer = new LocalPointer(sent.Add)
        {
            Screens = new[] { new ScreenInfo("a", "A", 0, 0, 3000, 2000, 2), new ScreenInfo("b", "B", -1000, 0, 1000, 1000, 1) },
        };
        keys = new LocalKeys(sent.Add);
    }

    [Fact]
    public void OnlyLeavingAllScreensAsksTheMac()
    {
        Assert.False(pointer.Moved(-5, 10, 5, 10)); // to the other monitor
        Assert.Empty(sent);
        Assert.False(pointer.Moved(1500, 2004, 1500, 1999));
        Frame edge = Assert.Single(sent);
        Assert.Equal(FrameType.Edge, edge.Type);
        Assert.Equal(0, edge.Payload[0]);
        Assert.Equal(65535, edge.UInt16At(3));
        Assert.Equal(0, edge.Int16At(5));
        Assert.Equal(40, edge.Int16At(7)); // 5 pixels at 200% are 2.5 points, in sixteenths
    }

    [Fact]
    public void DraggingAgainstTheEdgeStaysOnWindows()
    {
        Assert.False(pointer.Button(0, down: true));
        pointer.Moved(1500, 2004, 1500, 1999);
        Assert.Empty(sent);
        pointer.Button(0, down: false);
        pointer.Moved(1500, 2004, 1500, 1999);
        Assert.Single(sent);
    }

    [Fact]
    public void FilesComeAlongUntilTheyAreLetGo()
    {
        int dragged = 0, released = 0;
        pointer.DraggedToEdge = _ => dragged++;
        pointer.LeftReleased = () => released++;
        pointer.Button(0, down: true);
        pointer.Moved(1500, 2004, 1500, 1999);
        Assert.Equal(1, dragged);

        Assert.True(pointer.Capture(withFiles: true));
        Assert.True(pointer.Button(0, down: false));
        Assert.Equal(1, released);
        Assert.Equal(new byte[] { 0, 0 }, Assert.Single(sent).Payload);
        pointer.EndCapture();
        Assert.False(pointer.Capture(withFiles: true)); // the button is up now
    }

    [Fact]
    public void CapturedInputGoesToTheMacOnly()
    {
        pointer.Capture();
        Assert.True(pointer.Moved(101, 100, 100, 100));
        Assert.Equal(8, Assert.Single(sent).Int16At(0));
        Assert.True(pointer.Button(1, down: true));
        Assert.True(pointer.Button(1, down: false));
        Assert.True(pointer.Wheel(0, -120));
        Assert.Equal(-120, sent.Last().Int16At(2));
        pointer.EndCapture();
        Assert.False(pointer.Wheel(0, -120));
    }

    [Fact]
    public void AButtonFromBeforeTheCaptureIsLetGoOnWindows()
    {
        pointer.Button(0, down: true);
        pointer.Capture();
        Assert.False(pointer.Button(0, down: false));
        Assert.Empty(sent);
    }

    [Fact]
    public void KeysGoBackToWhereTheyWentDown()
    {
        Assert.Equal(LocalKeys.Answer.Pass, Press(0x2A, down: true, captured: false));
        Assert.Equal(LocalKeys.Answer.Pass, Press(0x2A, down: false, captured: true)); // Windows saw it go down
        Assert.Equal(LocalKeys.Answer.Swallow, Press(0x1E, down: true, captured: true));
        Assert.True(keys.HoldsKeys);
        Assert.Equal(LocalKeys.Answer.Swallow, Press(0x1E, down: false, captured: false)); // Windows didn't
        Assert.False(keys.HoldsKeys);
        Assert.Single(sent);
    }

    [Fact]
    public void AltGrTypesTheSymbol()
    {
        Press(0x21D, down: true, captured: true);
        Press(0x38, down: true, captured: true, extended: true);
        Press(0x10, down: true, captured: true, symbol: "@");
        Press(0x10, down: false, captured: true);
        Press(0x21D, down: false, captured: true);
        Press(0x38, down: false, captured: true, extended: true);
        Frame text = Assert.Single(sent);
        Assert.Equal(FrameType.Text, text.Type);
        Assert.Equal(new byte[] { 0, 0x40 }, text.Payload);
        Assert.False(keys.HoldsKeys);
    }

    [Fact]
    public void AKeySaysWhatItTypes()
    {
        Press(0x2A, down: true, captured: true);
        Press(0x15, down: true, captured: true);
        Assert.Equal(new byte[] { 1, 0, 0x15, 0, (byte)'z', 0, (byte)'Z' }, sent.Last().Payload);
        Press(0x2A, down: false, captured: true);
        Press(0x1D, down: true, captured: true);
        Press(0x15, down: true, captured: true); // a shortcut: which letter it is, but nothing is typed
        Assert.Equal(new byte[] { 1, 0, 0x15, 0, (byte)'z', 0, 0 }, sent.Last().Payload);
    }

    [Fact]
    public void AltTabReturnsToWindows()
    {
        Press(0x38, down: true, captured: true);
        Assert.Equal(LocalKeys.Answer.BackToWindows, Press(0x0F, down: true, captured: true));
        Assert.Equal(LocalKeys.Answer.Pass, Press(0x0F, down: false, captured: false));
        Assert.Equal(LocalKeys.Answer.Pass, Press(0x38, down: false, captured: false));
    }

    private LocalKeys.Answer Press(int code, bool down, bool captured, bool extended = false, string symbol = "") =>
        keys.Key(code, extended, down, captured, new FakeLayout { AltGr = symbol });
}
