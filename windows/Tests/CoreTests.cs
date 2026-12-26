using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using InterTwin.Core;
using Xunit;

namespace InterTwin.Tests;

public class CoreTests
{
    private static readonly Dictionary<string, string> Vectors = File
        .ReadAllLines(Path.Combine(AppContext.BaseDirectory, "vectors.txt"))
        .Where(line => line.Contains("="))
        .Select(line => line.Split('='))
        .ToDictionary(parts => parts[0], parts => parts[1]);

    private static byte[] Bytes(string name) => Enumerable.Range(0, Vectors[name].Length / 2)
        .Select(i => Convert.ToByte(Vectors[name].Substring(i * 2, 2), 16)).ToArray();

    [Fact]
    public void PairingMatchesTheSharedVectors()
    {
        Assert.Equal(Bytes("commitment"), Pairing.Commitment(Bytes("pcNonce")));
        Assert.Equal(Vectors["code"], Pairing.Code(Bytes("certificateHash"), Bytes("macNonce"), Bytes("pcNonce")));
    }

    [Fact]
    public async System.Threading.Tasks.Task FramesMatchTheSharedVectors()
    {
        Frame move = await Frame.ReadAsync(new MemoryStream(Bytes("moveFrame")));
        Assert.Equal(FrameType.Move, move.Type);
        Assert.Equal(16, move.Int16At(0));
        Assert.Equal(-24, move.Int16At(2));
        Assert.Equal(Bytes("moveFrame"), move.Encode());
        Assert.Equal(0x8000, (await Frame.ReadAsync(new MemoryStream(Bytes("enterFrame")))).UInt16At(0));
    }

    [Fact]
    public async System.Threading.Tasks.Task OversizedFramesAreRefused()
    {
        await Assert.ThrowsAsync<InvalidDataException>(() => Frame.ReadAsync(new MemoryStream(new byte[] { 21, 0xff, 0xff })));
    }

    // An external monitor (entry) with a laptop screen to its right that hangs lower.
    private static readonly ScreenArea External = new(0, 0, 1920, 1080, 1);
    private static readonly ScreenArea Laptop = new(1920, 400, 4480, 2000, 1.5);
    private static PointerMap Map() => new(new[] { External, Laptop }, External);

    [Fact]
    public void EntersAtTheBottomEdge()
    {
        PointerMap map = Map();
        map.Enter(32768);
        Assert.Equal(1079, map.Y);
        Assert.InRange(map.X, 958, 961);
    }

    [Fact]
    public void ASmallSlipDownStaysButAPushReturns()
    {
        PointerMap map = Map();
        map.Enter(32768);
        Assert.Null(map.Move(0, 10));
        Assert.Null(map.Move(0, -100));
        Assert.Null(map.Move(0, 110));
        ushort? position = map.Move(0, 60);
        Assert.NotNull(position);
        Assert.InRange((int)position!.Value, 32700, 32830);
    }

    [Fact]
    public void CrossesToTheOtherMonitorAndDoesNotReturnFromThere()
    {
        PointerMap map = Map();
        map.Enter(65535);
        Assert.Null(map.Move(0, -200));
        Assert.Null(map.Move(50, 0));
        Assert.True(map.X >= 1920);
        for (int i = 0; i < 100; i++) { Assert.Null(map.Move(0, 100)); }
        Assert.Equal(1999, map.Y);
    }
}
