using System;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography.X509Certificates;
using System.Threading;
using System.Threading.Tasks;

namespace InterTwin.Core;

/// <summary>Remembers which Macs are paired. Only a hash of each token is kept.</summary>
public interface IPairedMacs
{
    byte[]? TokenHash(Guid mac);
    void Save(Guid mac, byte[] tokenHash);
}

/// <summary>What the app does with things that arrive. Calls come from background threads.</summary>
public interface ILinkHandler
{
    /// <summary>Shows the code and waits until the person says whether both codes match.</summary>
    Task<bool> ConfirmCodeAsync(string code, CancellationToken cancelled);
    void Connected();
    void Disconnected();
    void Enter(ushort position);
    /// <summary>Returns the edge position if the pointer goes back to the Mac.</summary>
    ushort? Move(double dx, double dy);
    void Button(int button, bool down);
    void Scroll(int dx, int dy);
    void Leave();
}

/// <summary>Accepts connections from the Mac. At most one paired Mac is in control at a time.</summary>
public sealed class LinkServer : IDisposable
{
    public const int DefaultPort = 47800;
    private const int MaxConnections = 8;

    private readonly X509Certificate2 certificate;
    private readonly IPairedMacs macs;
    private readonly ILinkHandler handler;
    private readonly TcpListener listener;
    private readonly object gate = new();
    private int connections;
    private DateTime pairingOpenUntil = DateTime.MinValue;
    private LinkSession? active;
    private bool stopped;

    public LinkServer(X509Certificate2 certificate, IPairedMacs macs, ILinkHandler handler,
        int port = DefaultPort, IPAddress? address = null)
    {
        this.certificate = certificate;
        this.macs = macs;
        this.handler = handler;
        listener = new TcpListener(address ?? IPAddress.Any, port);
    }

    public int Port => ((IPEndPoint)listener.LocalEndpoint).Port;

    public void Start()
    {
        listener.Start();
        _ = AcceptAsync();
    }

    /// <summary>Strangers can't trigger a pairing request: it only works for a short time after a click.</summary>
    public void OpenPairing(TimeSpan duration)
    {
        lock (gate) { pairingOpenUntil = DateTime.UtcNow + duration; }
    }

    /// <summary>Each click allows one pairing attempt.</summary>
    internal bool TakePairingSlot()
    {
        lock (gate)
        {
            bool open = DateTime.UtcNow < pairingOpenUntil;
            pairingOpenUntil = DateTime.MinValue;
            return open;
        }
    }

    internal void Activate(LinkSession session)
    {
        LinkSession? previous;
        lock (gate)
        {
            previous = active;
            active = session;
        }
        previous?.Close();
        handler.Connected();
    }

    internal bool IsActive(LinkSession session)
    {
        lock (gate) { return ReferenceEquals(active, session); }
    }

    public void Dispose()
    {
        LinkSession? session;
        lock (gate)
        {
            stopped = true;
            session = active;
        }
        listener.Stop();
        session?.Close();
    }

    private async Task AcceptAsync()
    {
        while (true)
        {
            TcpClient client;
            try
            {
                client = await listener.AcceptTcpClientAsync().ConfigureAwait(false);
            }
            catch (Exception) when (IsStopped()) { return; }
            catch (SocketException) { continue; } // one failed connection must not stop the others

            if (Interlocked.Increment(ref connections) > MaxConnections)
            {
                Interlocked.Decrement(ref connections);
                client.Close();
                continue;
            }
            _ = ServeAsync(client);
        }
    }

    private bool IsStopped()
    {
        lock (gate) { return stopped; }
    }

    private async Task ServeAsync(TcpClient client)
    {
        client.NoDelay = true; // small, frequent messages: send each one at once
        using LinkSession session = new(this, client, certificate, macs, handler);
        try
        {
            await session.RunAsync().ConfigureAwait(false);
        }
        catch (Exception problem) when (problem is System.IO.IOException or ObjectDisposedException or AuthenticationException
            or InvalidOperationException or System.IO.InvalidDataException or SocketException)
        {
            // The other side went away, or sent something that isn't our protocol.
        }
        finally
        {
            Interlocked.Decrement(ref connections);
            bool wasActive;
            lock (gate)
            {
                wasActive = ReferenceEquals(active, session);
                if (wasActive) { active = null; }
            }
            if (wasActive) { handler.Disconnected(); }
        }
    }
}
