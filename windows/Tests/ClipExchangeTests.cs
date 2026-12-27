using System.Collections.Generic;
using System.IO;
using System.Linq;
using InterTwin.Core;
using Xunit;

namespace InterTwin.Tests;

public class ClipExchangeTests
{
    private readonly Queue<Frame> toMac = new(), toPc = new();
    private readonly List<Clip> onMac = new();
    private readonly ClipExchange pc, mac;

    public ClipExchangeTests()
    {
        pc = new ClipExchange(toMac.Enqueue, _ => { });
        mac = new ClipExchange(toPc.Enqueue, onMac.Add);
    }

    [Fact]
    public void LargePicturesArriveInPieces()
    {
        byte[] picture = Enumerable.Range(0, 200_001).Select(value => (byte)(value * 7)).ToArray();
        pc.Offer(new Clip(ClipKind.Png, picture));
        Run();
        Clip clip = Assert.Single(onMac);
        Assert.Equal(ClipKind.Png, clip.Kind);
        Assert.Equal(picture, clip.Contents);
    }

    [Fact]
    public void ANewerCopyReplacesAnUnfinishedOne()
    {
        pc.Offer(new Clip(ClipKind.Text, new byte[150_000]));
        mac.Handle(toMac.Dequeue(), isSharing: true);
        pc.Offer(new Clip(ClipKind.Text, new byte[] { 65 }));
        Run();
        Assert.Equal(new byte[] { 65 }, Assert.Single(onMac).Contents);
    }

    [Fact]
    public void NothingMovesWhileSharingIsOff()
    {
        pc.Offer(new Clip(ClipKind.Text, new byte[] { 65 }));
        mac.Handle(toMac.Dequeue(), isSharing: false);
        Assert.Empty(toPc);

        pc.Stop();
        pc.Handle(new Frame(FrameType.ClipRead, 0, 0, 0, 1, 0, 0, 0, 0), isSharing: false);
        Assert.Empty(toMac);
    }

    [Fact]
    public void RefusesTooMuch()
    {
        Assert.Throws<InvalidDataException>(() => mac.Handle(new Frame(FrameType.ClipOffer, 0, 0, 0, 1, 0, 0x7F, 0, 0, 0), true));
        Assert.Throws<InvalidDataException>(() => mac.Handle(new Frame(FrameType.ClipOffer, 0, 0, 0, 1, 9, 0, 0, 0, 1), true));
        mac.Handle(new Frame(FrameType.ClipOffer, 0, 0, 0, 1, 0, 0, 0, 0, 1), true);
        Assert.Throws<InvalidDataException>(() => mac.Handle(new Frame(FrameType.ClipData, 0, 0, 0, 1, 65, 66), true));
        pc.Offer(new Clip(ClipKind.Text, new byte[Clip.Limit(ClipKind.Text) + 1]));
        Assert.Empty(toMac);
    }

    private void Run()
    {
        while (toMac.Count + toPc.Count > 0)
        {
            if (toMac.Count > 0) { mac.Handle(toMac.Dequeue(), isSharing: true); }
            if (toPc.Count > 0) { pc.Handle(toPc.Dequeue(), isSharing: true); }
        }
    }
}
