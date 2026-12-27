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
        Frame scroll = await Frame.ReadAsync(new MemoryStream(Bytes("scrollFrame")));
        Assert.Equal(FrameType.Scroll, scroll.Type);
        Assert.Equal(16, scroll.Int16At(0));
        Assert.Equal(-24, scroll.Int16At(2));
        Assert.Equal(Bytes("scrollFrame"), scroll.Encode());
    }

    [Fact]
    public async System.Threading.Tasks.Task OversizedFramesAreRefused()
    {
        await Assert.ThrowsAsync<InvalidDataException>(() => Frame.ReadAsync(new MemoryStream(new byte[] { 21, 0xff, 0xff })));
    }

    [Fact]
    public void PositionsReachTheCornersOfAScreen()
    {
        ScreenInfo screen = new("a", "A", -1920, 100, 1920, 1080, 1);
        Assert.Equal((-1920, 100), screen.PixelAt(0, 0));
        Assert.Equal((-1, 1179), screen.PixelAt(65535, 65535));
    }

    [Fact]
    public void TheScreenListMatchesTheSharedVector()
    {
        ScreenInfo[] screens = { new("a1", "Main", 0, 0, 2560, 1600, 1.5), new("b2", "Side", -1920, 100, 1920, 1080, 1) };
        Assert.Equal(Bytes("screensFrame"), ScreenInfo.Encode(screens).Encode());
    }
}
