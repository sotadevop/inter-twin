using System;
using System.IO;
using System.Net.Sockets;
using System.Threading;
using System.Windows.Forms;
using InterTwin.Core;

namespace InterTwin.App;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        using Mutex single = new(true, @"Local\InterTwin", out bool isFirst);
        if (!isFirst)
        {
            MessageBox.Show("InterTwin is already running.", "InterTwin");
            return;
        }

        Application.EnableVisualStyles();
        try
        {
            Storage storage = new();
            using MainWindow window = new();
            using LinkServer server = new(storage.LoadOrCreateCertificate(), storage, window);
            window.Use(server);
            server.Start();
            Application.Run(window);
        }
        catch (SocketException)
        {
            MessageBox.Show($"Another program is already using port {LinkServer.DefaultPort}.", "InterTwin");
        }
        catch (Exception problem) when (problem is IOException or UnauthorizedAccessException
            or System.Security.Cryptography.CryptographicException)
        {
            MessageBox.Show("InterTwin can't open its saved data: " + problem.Message, "InterTwin");
        }
    }
}
