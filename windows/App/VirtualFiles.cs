using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;
using InterTwin.Core;
using ComDataObject = System.Runtime.InteropServices.ComTypes.IDataObject;

namespace InterTwin.App;

/// <summary>
/// Files that don't exist on this PC yet. Explorer first reads names and sizes, and after the
/// drop it asks for the contents, which then come from the Mac piece by piece.
/// </summary>
internal sealed class VirtualFiles(FileOffer offer, Action finished) : ComDataObject, IDataObjectAsyncCapability
{
    private const int NotAFormat = unchecked((int)0x80040064);  // DV_E_FORMATETC
    private const int NoSuchItem = unchecked((int)0x80040068);  // DV_E_LINDEX
    private const int NoAdvice = unchecked((int)0x80040003);    // OLE_E_ADVISENOTSUPPORTED
    private const int NotImplemented = unchecked((int)0x80004001);

    private static readonly short DescriptorFormat = (short)RegisterClipboardFormat("FileGroupDescriptorW");
    private static readonly short ContentsFormat = (short)RegisterClipboardFormat("FileContents");
    private static readonly short EffectFormat = (short)RegisterClipboardFormat("Preferred DropEffect");
    private static readonly short ZoneFormat = (short)RegisterClipboardFormat("ZoneIdentifier"); // CFSTR_ZONEIDENTIFIER

    private static readonly FORMATETC[] BasicFormats =
    {
        Format(DescriptorFormat, TYMED.TYMED_HGLOBAL),
        Format(ContentsFormat, TYMED.TYMED_ISTREAM),
        Format(EffectFormat, TYMED.TYMED_HGLOBAL),
    };

    /// <summary>
    /// With the zone, Explorer marks a file as downloaded, but only the first one of a drop.
    /// <see cref="DownloadMarks"/> takes care of the others. This one also works on network drives.
    /// </summary>
    private readonly FORMATETC[] formats = offer.Items.FirstOrDefault()?.IsFromInternet == true
        ? BasicFormats.Append(Format(ZoneFormat, TYMED.TYMED_HGLOBAL)).ToArray()
        : BasicFormats;

    /// <summary>True while Explorer still copies in the background after the drop.</summary>
    public bool IsCopying { get; private set; }

    public void GetData(ref FORMATETC format, out STGMEDIUM medium)
    {
        medium = default;
        int problem = QueryGetData(ref format);
        if (problem != 0) { throw new COMException("Unknown format.", problem); }

        if (format.cfFormat == ContentsFormat)
        {
            int index = format.lindex == -1 && offer.Items.Count == 1 ? 0 : format.lindex;
            if (index < 0 || index >= offer.Items.Count || offer.Items[index].IsFolder)
            {
                throw new COMException("No such file.", NoSuchItem);
            }
            medium.tymed = TYMED.TYMED_ISTREAM;
            medium.unionmember = Marshal.GetComInterfaceForObject(
                new RemoteStream(offer.Open(offer.Items[index])), typeof(IStream));
            return;
        }

        const int copy = 1; // DROPEFFECT_COPY: the original always stays on the Mac
        const int internet = 3; // URLZONE_INTERNET
        byte[] bytes = format.cfFormat == DescriptorFormat ? Describe(offer.Items)
            : BitConverter.GetBytes(format.cfFormat == ZoneFormat ? internet : copy);
        medium.tymed = TYMED.TYMED_HGLOBAL;
        medium.unionmember = Marshal.AllocHGlobal(bytes.Length);
        Marshal.Copy(bytes, 0, medium.unionmember, bytes.Length);
    }

    public int QueryGetData(ref FORMATETC format)
    {
        foreach (FORMATETC known in formats)
        {
            if (known.cfFormat == format.cfFormat && (known.tymed & format.tymed) != 0 && format.dwAspect == DVASPECT.DVASPECT_CONTENT)
            {
                return 0;
            }
        }
        return NotAFormat;
    }

    public IEnumFORMATETC EnumFormatEtc(DATADIR direction)
    {
        if (direction != DATADIR.DATADIR_GET) { throw new COMException("Only reading is possible.", NotImplemented); }
        Marshal.ThrowExceptionForHR(SHCreateStdEnumFmtEtc((uint)formats.Length, formats, out IEnumFORMATETC list));
        return list;
    }

    /// <summary>Builds the FILEGROUPDESCRIPTORW structure that Explorer expects.</summary>
    private static byte[] Describe(IReadOnlyList<OfferedItem> items)
    {
        const uint hasAttributes = 0x4, hasFileSize = 0x40, showsProgress = 0x4000, isUnicode = 0x80000000;
        const uint directory = 0x10, normal = 0x80;
        const int nameBytes = 260 * 2;

        using MemoryStream stream = new();
        using BinaryWriter writer = new(stream);
        writer.Write(items.Count);
        foreach (OfferedItem item in items)
        {
            byte[] name = new byte[nameBytes];
            Encoding.Unicode.GetBytes(item.Path, 0, item.Path.Length, name, 0);
            writer.Write(hasAttributes | showsProgress | isUnicode | (item.IsFolder ? 0 : hasFileSize)); // dwFlags
            writer.Write(new byte[16 + 8 + 8]);                 // clsid, sizel, pointl (unused)
            writer.Write(item.IsFolder ? directory : normal);   // dwFileAttributes
            writer.Write(new byte[3 * 8]);                      // three timestamps (unused)
            writer.Write((uint)(item.Size >> 32));              // nFileSizeHigh
            writer.Write((uint)item.Size);                      // nFileSizeLow
            writer.Write(name);                                 // cFileName
        }
        writer.Flush();
        return stream.ToArray();
    }

    private static FORMATETC Format(short id, TYMED medium) =>
        new() { cfFormat = id, dwAspect = DVASPECT.DVASPECT_CONTENT, lindex = -1, tymed = medium };

    // Lets Explorer copy in the background, so its window doesn't freeze during large files.
    void IDataObjectAsyncCapability.SetAsyncMode(bool isAsync) { }
    void IDataObjectAsyncCapability.GetAsyncMode(out bool isAsync) => isAsync = true;
    void IDataObjectAsyncCapability.StartOperation(IBindCtx? context) => IsCopying = true;
    void IDataObjectAsyncCapability.InOperation(out bool isCopying) => isCopying = IsCopying;
    void IDataObjectAsyncCapability.EndOperation(int result, IBindCtx? context, uint effects)
    {
        IsCopying = false;
        finished();
    }

    // Explorer also offers to store extras such as a drag image. They aren't needed.
    public void SetData(ref FORMATETC format, ref STGMEDIUM medium, bool release) => throw new NotImplementedException();
    public void GetDataHere(ref FORMATETC format, ref STGMEDIUM medium) => throw new NotImplementedException();
    public int GetCanonicalFormatEtc(ref FORMATETC format, out FORMATETC result)
    {
        result = default;
        return NotImplemented;
    }
    public int DAdvise(ref FORMATETC format, ADVF flags, IAdviseSink sink, out int connection)
    {
        connection = 0;
        return NoAdvice;
    }
    public void DUnadvise(int connection) => throw new COMException("No advice.", NoAdvice);
    public int EnumDAdvise(out IEnumSTATDATA? list)
    {
        list = null;
        return NoAdvice;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint RegisterClipboardFormat(string name);

    [DllImport("shell32.dll")]
    private static extern int SHCreateStdEnumFmtEtc(uint count, FORMATETC[] formats, out IEnumFORMATETC list);
}

[ComImport, Guid("3D8B0590-F691-11d2-8EA9-006097DF5BD4"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IDataObjectAsyncCapability
{
    void SetAsyncMode([MarshalAs(UnmanagedType.Bool)] bool isAsync);
    void GetAsyncMode([MarshalAs(UnmanagedType.Bool)] out bool isAsync);
    void StartOperation(IBindCtx? context);
    void InOperation([MarshalAs(UnmanagedType.Bool)] out bool isCopying);
    void EndOperation(int result, IBindCtx? context, uint effects);
}

/// <summary>Lets Explorer read one file from the Mac as if it were a normal stream.</summary>
internal sealed class RemoteStream(RemoteFileReader reader) : IStream
{
    private const int ReadFault = unchecked((int)0x8003001E);    // STG_E_READFAULT: Explorer shows an error
    private const int AccessDenied = unchecked((int)0x80030005); // STG_E_ACCESSDENIED

    public void Read(byte[] buffer, int count, IntPtr readCount)
    {
        int read;
        try
        {
            read = reader.Read(buffer, count);
        }
        catch (IOException problem)
        {
            throw new COMException(problem.Message, ReadFault);
        }
        if (readCount != IntPtr.Zero) { Marshal.WriteInt32(readCount, read); }
    }

    public void Seek(long move, int origin, IntPtr newPosition)
    {
        long start = origin switch { 0 => 0, 1 => reader.Position, _ => reader.Length };
        try
        {
            reader.Seek(start + move);
        }
        catch (IOException problem)
        {
            throw new COMException(problem.Message, ReadFault);
        }
        if (newPosition != IntPtr.Zero) { Marshal.WriteInt64(newPosition, reader.Position); }
    }

    public void Stat(out System.Runtime.InteropServices.ComTypes.STATSTG result, int flags)
    {
        const int isStream = 2; // STGTY_STREAM
        result = new System.Runtime.InteropServices.ComTypes.STATSTG { cbSize = reader.Length, type = isStream };
    }

    public void Commit(int flags) { }
    public void Write(byte[] buffer, int count, IntPtr written) => throw new COMException("Read only.", AccessDenied);
    public void SetSize(long size) => throw new COMException("Read only.", AccessDenied);
    public void CopyTo(IStream target, long count, IntPtr read, IntPtr written) => throw new NotImplementedException();
    public void Revert() => throw new NotImplementedException();
    public void LockRegion(long offset, long count, int type) => throw new NotImplementedException();
    public void UnlockRegion(long offset, long count, int type) => throw new NotImplementedException();
    public void Clone(out IStream copy) => throw new NotImplementedException();
}
