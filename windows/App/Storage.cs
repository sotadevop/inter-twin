using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using InterTwin.Core;

namespace InterTwin.App;

/// <summary>
/// Keeps the certificate and the paired Macs in %LOCALAPPDATA%\InterTwin. Windows encrypts both
/// files for the signed-in user (DPAPI), so other accounts can't read them.
/// </summary>
internal sealed class Storage : IPairedMacs
{
    private readonly string folder = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "InterTwin");
    private readonly object gate = new();
    private readonly Dictionary<Guid, byte[]> macs = new();

    public Storage()
    {
        Directory.CreateDirectory(folder);
        byte[]? saved = Read("macs.bin");
        if (saved == null) { return; }

        using BinaryReader reader = new(new MemoryStream(saved));
        int count = reader.ReadInt32();
        for (int i = 0; i < count; i++) { macs[new Guid(reader.ReadBytes(16))] = reader.ReadBytes(32); }
    }

    public byte[]? TokenHash(Guid mac)
    {
        lock (gate) { return macs.TryGetValue(mac, out byte[]? hash) ? hash : null; }
    }

    public void Save(Guid mac, byte[] tokenHash)
    {
        lock (gate)
        {
            macs[mac] = tokenHash;
            SaveMacs();
        }
    }

    private void SaveMacs()
    {
        using MemoryStream stream = new();
        using BinaryWriter writer = new(stream);
        writer.Write(macs.Count);
        foreach (KeyValuePair<Guid, byte[]> entry in macs)
        {
            writer.Write(entry.Key.ToByteArray());
            writer.Write(entry.Value);
        }
        writer.Flush();
        Write("macs.bin", stream.ToArray());
    }

    public void Clear()
    {
        lock (gate)
        {
            macs.Clear();
            SaveMacs();
        }
    }

    public X509Certificate2 LoadOrCreateCertificate()
    {
        byte[]? pfx = Read("identity.bin");
        if (pfx == null)
        {
            pfx = Certificates.CreatePfx();
            Write("identity.bin", pfx);
        }
        return Certificates.Load(pfx);
    }

    private byte[]? Read(string name)
    {
        string path = Path.Combine(folder, name);
        return File.Exists(path)
            ? ProtectedData.Unprotect(File.ReadAllBytes(path), null, DataProtectionScope.CurrentUser)
            : null;
    }

    private void Write(string name, byte[] contents)
    {
        // Write next to the old file first, so a crash can't leave half a file behind.
        string path = Path.Combine(folder, name);
        string temporary = path + ".new";
        File.WriteAllBytes(temporary, ProtectedData.Protect(contents, null, DataProtectionScope.CurrentUser));
        if (File.Exists(path)) { File.Replace(temporary, path, null); } else { File.Move(temporary, path); }
    }
}
