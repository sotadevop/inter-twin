using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;
using InterTwin.Core;

namespace InterTwin.App;

internal sealed class MainWindow : Form, ILinkHandler
{
    private static readonly TimeSpan PairingTime = TimeSpan.FromMinutes(2);

    private readonly InputController input = new();
    private readonly FileDragger dragger;
    private readonly LocalInput local;
    private readonly SharedClipboard clipboard;
    private readonly Label address = new();
    private readonly Label status = new();
    private readonly Label code = new();
    private readonly Button pair = new();
    private readonly Button forget = new();
    private readonly Button match = new();
    private readonly Button reject = new();
    private LinkServer? server;
    private TaskCompletionSource<bool>? answer;

    public MainWindow()
    {
        dragger = new FileDragger(input, text => OnWindow(() => status.Text = text));
        local = new LocalInput(
            frame => server?.SendInput(frame),
            files => server?.OfferFiles(files, text => OnWindow(() => status.Text = text)),
            () => server?.DropFiles());
        clipboard = new SharedClipboard(clip => server?.OfferClip(clip));
        Text = "InterTwin";
        Icon = new Icon(typeof(MainWindow), "app.ico");
        AutoScaleMode = AutoScaleMode.Dpi;
        AutoScaleDimensions = new SizeF(96, 96);
        ClientSize = new Size(480, 280);
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Color.FromArgb(28, 28, 28);
        ForeColor = Color.FromArgb(235, 235, 235);
        Font = new Font("Segoe UI", 10f);

        address.SetBounds(24, 20, 432, 50);
        address.Text = "Address for the Mac: " + LocalAddresses();

        status.SetBounds(24, 74, 432, 50);
        status.Text = "Not connected.";
        code.SetBounds(24, 128, 432, 60);
        code.Font = new Font("Segoe UI", 26f, FontStyle.Bold);

        Style(pair, "Pair a Mac", 24);
        pair.Click += (_, _) =>
        {
            server?.OpenPairing(PairingTime);
            status.Text = "Ready to pair for 2 minutes. Now press Connect on the Mac.";
        };
        Style(forget, "Forget Macs", 180);
        forget.Click += (_, _) => ForgetMacs();
        Style(match, "Codes match", 24);
        match.Click += (_, _) => answer?.TrySetResult(true);
        Style(reject, "They differ", 180);
        reject.Click += (_, _) => answer?.TrySetResult(false);
        ShowQuestion(false);

        SystemEvents.DisplaySettingsChanged += OnDisplaysChanged;
        SystemEvents.SessionSwitch += OnSessionSwitch;
        Controls.AddRange(new Control[] { address, status, code, pair, forget, match, reject });
    }

    public void Use(LinkServer linkServer) => server = linkServer;

    public async Task<bool> ConfirmCodeAsync(string pairingCode, CancellationToken cancelled)
    {
        TaskCompletionSource<bool> mine = new(TaskCreationOptions.RunContinuationsAsynchronously);
        using CancellationTokenRegistration registration = cancelled.Register(() => mine.TrySetCanceled());
        OnWindow(() =>
        {
            answer = mine;
            code.Text = pairingCode.Insert(3, " ");
            status.Text = "Does the Mac show the same code?";
            ShowQuestion(true);
            Activate();
        });
        try
        {
            bool isSame = await mine.Task.ConfigureAwait(false);
            OnWindow(() => status.Text = isSame ? "Confirmed here. Now confirm on the Mac too." : "Pairing cancelled.");
            return isSame;
        }
        catch (OperationCanceledException)
        {
            OnWindow(() => status.Text = "The Mac stopped pairing.");
            throw;
        }
        finally
        {
            OnWindow(() => ShowQuestion(false));
        }
    }

    public void Connected() => OnWindow(() => status.Text = "Connected. Arrange the screens in the Mac window.");

    public void Disconnected()
    {
        local.Stop(); // first of all, give the mouse back
        dragger.CancelAny();
        input.Release();
        clipboard.Turn(false);
        OnWindow(() => status.Text = "Not connected.");
    }

    /// <summary>Runs right after the link is ready, and again whenever a monitor changes.</summary>
    IReadOnlyList<ScreenInfo> ILinkHandler.Screens()
    {
        IReadOnlyList<ScreenInfo> screens = input.RefreshScreens();
        local.Watch(screens);
        return screens;
    }

    void ILinkHandler.Enter()
    {
        input.Enter();
        local.SetMacHere(true);
    }

    void ILinkHandler.Leave()
    {
        local.SetMacHere(false);
        input.Release();
        clipboard.Share();
    }

    void ILinkHandler.Capture()
    {
        local.Capture();
        clipboard.Share();
    }

    void ILinkHandler.ShareClipboard(bool isOn) => clipboard.Turn(isOn);
    void ILinkHandler.ClipReceived(Clip clip) => clipboard.Put(clip);
    void ILinkHandler.EndCapture(int screen, ushort x, ushort y) => local.EndCapture(() => input.Place(screen, x, y));
    void ILinkHandler.Point(int screen, ushort x, ushort y) => input.Point(screen, x, y);
    void ILinkHandler.Button(int button, bool down) => input.Button(button, down);
    void ILinkHandler.Scroll(int dx, int dy) => input.Scroll(dx, dy);
    void ILinkHandler.Key(ushort code, bool isExtended, bool down, char plain, char typed) => input.Key(code, isExtended, down, plain, typed);
    void ILinkHandler.Text(string text) => input.Text(text);
    void ILinkHandler.BeginFileDrag(FileOffer offer) => dragger.Begin(offer);
    void ILinkHandler.DropFiles(uint offer) => dragger.Drop(offer);
    void ILinkHandler.CancelFileDrag(uint offer) => dragger.Cancel(offer);

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        const int darkTitleBar = 20; // DWMWA_USE_IMMERSIVE_DARK_MODE
        int enabled = 1;
        DwmSetWindowAttribute(Handle, darkTitleBar, ref enabled, sizeof(int));
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        SystemEvents.DisplaySettingsChanged -= OnDisplaysChanged;
        SystemEvents.SessionSwitch -= OnSessionSwitch;
        local.Dispose();
        dragger.Dispose();
        clipboard.Dispose();
        input.Release();
        base.OnFormClosing(e);
    }

    private void OnDisplaysChanged(object sender, EventArgs e) => server?.ScreensChanged();

    /// <summary>On the lock screen, the mouse and keyboard have to work here, and those of the Mac over there.</summary>
    private void OnSessionSwitch(object sender, SessionSwitchEventArgs e) => local.Separate();

    private void ForgetMacs()
    {
        const string question = "Forget all paired Macs? They can't connect any more until you pair them again.";
        if (MessageBox.Show(this, question, Text, MessageBoxButtons.OKCancel, MessageBoxIcon.Question) != DialogResult.OK) { return; }
        server?.ForgetMacs();
        status.Text = "All Macs are forgotten. Click \"Pair a Mac\" to connect one again.";
    }

    private void Style(Button button, string text, int left)
    {
        button.Text = text;
        button.SetBounds(left, 212, 140, 42);
        button.FlatStyle = FlatStyle.Flat;
        button.BackColor = Color.FromArgb(60, 60, 60);
    }

    private void ShowQuestion(bool asking)
    {
        code.Visible = asking;
        match.Visible = asking;
        reject.Visible = asking;
        pair.Visible = !asking;
        forget.Visible = !asking;
    }

    /// <summary>Calls from the link arrive on other threads, but only the window's own thread may touch it.</summary>
    private void OnWindow(Action action)
    {
        try
        {
            if (IsHandleCreated) { BeginInvoke(action); }
        }
        catch (InvalidOperationException) { } // the window is closing
    }

    private static string LocalAddresses()
    {
        string[] found = NetworkInterface.GetAllNetworkInterfaces()
            .Where(network => network.OperationalStatus == OperationalStatus.Up
                && network.NetworkInterfaceType != NetworkInterfaceType.Loopback
                && network.GetIPProperties().GatewayAddresses.Count > 0)
            .SelectMany(network => network.GetIPProperties().UnicastAddresses)
            .Where(entry => entry.Address.AddressFamily == AddressFamily.InterNetwork)
            .Select(entry => entry.Address.ToString())
            .ToArray();
        return found.Length > 0 ? string.Join(" or ", found) : "no network found";
    }

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);
}
