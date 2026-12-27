using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using InterTwin.Core;
using Xunit;

namespace InterTwin.Tests;

public sealed class OutgoingFilesTests : IDisposable
{
    private readonly string folder = Path.Combine(Path.GetTempPath(), "InterTwinTest-" + Guid.NewGuid().ToString("N"));
    private readonly BlockingCollection<Frame> sent = new();
    private readonly OutgoingFiles files;

    public OutgoingFilesTests()
    {
        Directory.CreateDirectory(Path.Combine(folder, "Trip"));
        File.WriteAllText(Path.Combine(folder, "Trip", "a.txt"), "hello");
        File.WriteAllText(Path.Combine(folder, "Trip", "desktop.ini"), "x");
        files = new OutgoingFiles(frame =>
        {
            sent.Add(frame);
            return Task.CompletedTask;
        });
    }

    public void Dispose()
    {
        files.Close();
        Directory.Delete(folder, recursive: true);
    }

    [Fact]
    public void ListsFoldersWithWhatIsInside()
    {
        Assert.Equal(new[] { "Trip", "Trip/a.txt" }, Offer());
    }

    [Fact]
    public void ContentsAreOnlyReadableBetweenDropAndFinish()
    {
        Offer();
        files.Read(Request(1));
        Assert.Equal(FrameType.ReadFailed, Next().Type);

        files.Drop();
        files.Read(Request(1));
        Frame data = Next();
        Assert.Equal(FrameType.Data, data.Type);
        Assert.Equal("ello", Encoding.UTF8.GetString(data.Payload, 4, data.Payload.Length - 4));
        files.Read(Request(0)); // a folder has no contents
        Assert.Equal(FrameType.ReadFailed, Next().Type);
        files.Read(Request(7));
        Assert.Equal(FrameType.ReadFailed, Next().Type);

        files.Finish(1);
        files.Read(Request(1));
        Assert.Equal(FrameType.ReadFailed, Next().Type);
    }

#if NET // .NET Framework has no function to create links
    [Fact]
    public void LeavesLinksOut()
    {
        try { Directory.CreateSymbolicLink(Path.Combine(folder, "Trip", "link"), Path.GetTempPath()); }
        catch (IOException) { return; } // Windows only lets administrators and developers create links
        Assert.Equal(new[] { "Trip", "Trip/a.txt" }, Offer());
    }
#endif

    [Fact]
    public void NothingToOfferIsSaidAtOnce()
    {
        files.Add(new[] { Path.Combine(folder, "gone") }, _ => { });
        Assert.Equal(FrameType.OfferCancel, Next().Type);
    }

    private List<string> Offer()
    {
        files.Add(new[] { Path.Combine(folder, "Trip") }, _ => { });
        List<string> names = new();
        while (true)
        {
            Frame frame = Next();
            if (frame.Type == FrameType.OfferEnd)
            {
                Assert.Equal((uint)names.Count, frame.UInt32At(4));
                return names;
            }
            Assert.Equal(FrameType.OfferItem, frame.Type);
            names.Add(Encoding.UTF8.GetString(frame.Payload, 13, frame.Payload.Length - 13));
        }
    }

    private static Frame Request(uint item) => new(FrameType.Read,
        new uint[] { 9, 1, item, 0, 1, 4 }.SelectMany(Frame.Bytes).ToArray());

    private Frame Next()
    {
        Assert.True(sent.TryTake(out Frame? frame, 5000));
        return frame!;
    }
}
