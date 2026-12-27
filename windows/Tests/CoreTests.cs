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

    [Theory]
    [InlineData("Holiday/beach.jpg", "Holiday\\beach.jpg")]
    [InlineData("a:b?.txt", "a_b_.txt")]
    [InlineData("C:\\Windows\\x.dll", "C__Windows_x.dll")]
    [InlineData("con.txt", "_con.txt")]
    [InlineData("COM\u00b9.txt", "_COM\u00b9.txt")]
    [InlineData("photo\u202Egpj.exe", "photo_gpj.exe")]
    [InlineData("name. ", "name")]
    [InlineData("../../Startup/evil.exe", null)]
    [InlineData("/etc/passwd", null)]
    [InlineData("a//b", null)]
    public void NamesFromTheMacCannotLeaveTheChosenFolder(string mac, string? windows) =>
        Assert.Equal(windows, SafePath.FromMac(mac));

    [Theory]
    [InlineData("192.168.1.20", true)]
    [InlineData("10.0.0.5", true)]
    [InlineData("172.31.0.1", true)]
    [InlineData("169.254.3.4", true)]
    [InlineData("127.0.0.1", true)]
    [InlineData("172.32.0.1", false)]
    [InlineData("192.169.1.1", false)]
    [InlineData("8.8.8.8", false)]
    [InlineData("::1", false)]
    public void OnlyTheLocalNetworkMayConnect(string address, bool isAllowed) =>
        Assert.Equal(isAllowed, LocalNetwork.Contains(System.Net.IPAddress.Parse(address)));

    [Fact]
    public void TooLongNamesAreSkipped() => Assert.Null(SafePath.FromMac(new string('x', 260)));

    [Fact]
    public void ReadsAFileInPiecesAndAfterSeeking()
    {
        byte[] contents = Enumerable.Range(0, 200_001).Select(i => (byte)(i * 7)).ToArray();
        RemoteFileReader reader = new(new FakeFiles(contents), 1, new OfferedItem(0, "a", false, contents.Length));
        byte[] all = new byte[contents.Length + 10];
        Assert.Equal(contents.Length, reader.Read(all, all.Length));
        Assert.Equal(contents, all.Take(contents.Length));
        Assert.Equal(0, reader.Read(all, 1));

        reader.Seek(150_000);
        byte[] part = new byte[5];
        Assert.Equal(5, reader.Read(part, 5));
        Assert.Equal(contents.Skip(150_000).Take(5), part);
    }

    private sealed class FakeFiles(byte[] contents) : IRemoteFiles
    {
        public System.Threading.Tasks.Task<byte[]> ReadAsync(uint offer, int item, long offset, int length) =>
            System.Threading.Tasks.Task.FromResult(contents.Skip((int)offset).Take(length).ToArray());
        public void Finish(uint offer) { }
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
