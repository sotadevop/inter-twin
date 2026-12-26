using System;
using System.Drawing;
using System.Linq;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using InterTwin.Core;

namespace InterTwin.App;

internal sealed class MainWindow : Form, ILinkHandler
{
    private static readonly TimeSpan PairingTime = TimeSpan.FromMinutes(2);

    private readonly PointerController pointer = new();
    private readonly Label address = new();
    private readonly Label status = new();
    private readonly Label code = new();
    private readonly ComboBox screens = new();
    private readonly Button pair = new();
    private readonly Button match = new();
    private readonly Button reject = new();
    private LinkServer? server;
    private TaskCompletionSource<bool>? answer;

    public MainWindow()
    {
        Text = "InterTwin";
        AutoScaleMode = AutoScaleMode.Dpi;
        AutoScaleDimensions = new SizeF(96, 96);
        ClientSize = new Size(480, 330);
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Color.FromArgb(28, 28, 28);
        ForeColor = Color.FromArgb(235, 235, 235);
        Font = new Font("Segoe UI", 10f);

        address.SetBounds(24, 20, 432, 50);
        address.Text = "Address for the Mac: " + LocalAddresses();

        Label screensLabel = new() { Text = "Screen above the Mac:" };
        screensLabel.SetBounds(24, 82, 160, 26);
        screens.SetBounds(190, 78, 266, 28);
        screens.DropDownStyle = ComboBoxStyle.DropDownList;
        screens.FlatStyle = FlatStyle.Flat;
        screens.BackColor = Color.FromArgb(50, 50, 50);
        screens.ForeColor = ForeColor;
        screens.SelectedIndexChanged += (_, _) => pointer.EntryScreen = (screens.SelectedItem as ScreenChoice)?.DeviceName;
        FillScreens();

        status.SetBounds(24, 122, 432, 50);
        status.Text = "Not connected.";
        code.SetBounds(24, 172, 432, 60);
        code.Font = new Font("Segoe UI", 26f, FontStyle.Bold);

        Style(pair, "Pair a Mac", 24);
        pair.Click += (_, _) =>
        {
            server?.OpenPairing(PairingTime);
            status.Text = "Ready to pair for 2 minutes. Now press Connect on the Mac.";
        };
        Style(match, "Codes match", 24);
        match.Click += (_, _) => answer?.TrySetResult(true);
        Style(reject, "They differ", 180);
        reject.Click += (_, _) => answer?.TrySetResult(false);
        ShowQuestion(false);

        Controls.AddRange(new Control[] { address, screensLabel, screens, status, code, pair, match, reject });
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

    public void Connected() => OnWindow(() => status.Text = "Connected. Push the Mac pointer against the top edge.");

    public void Disconnected()
    {
        pointer.Release();
        OnWindow(() => status.Text = "Not connected.");
    }

    void ILinkHandler.Enter(ushort position) => pointer.Enter(position);
    ushort? ILinkHandler.Move(double dx, double dy) => pointer.Move(dx, dy);
    void ILinkHandler.Button(int button, bool down) => pointer.Button(button, down);
    void ILinkHandler.Scroll(int dx, int dy) => pointer.Scroll(dx, dy);
    void ILinkHandler.Leave() => pointer.Release();

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        const int darkTitleBar = 20; // DWMWA_USE_IMMERSIVE_DARK_MODE
        int enabled = 1;
        DwmSetWindowAttribute(Handle, darkTitleBar, ref enabled, sizeof(int));
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        pointer.Release();
        base.OnFormClosing(e);
    }

    private void Style(Button button, string text, int left)
    {
        button.Text = text;
        button.SetBounds(left, 260, 140, 42);
        button.FlatStyle = FlatStyle.Flat;
        button.BackColor = Color.FromArgb(60, 60, 60);
    }

    private void ShowQuestion(bool asking)
    {
        code.Visible = asking;
        match.Visible = asking;
        reject.Visible = asking;
        pair.Visible = !asking;
    }

    private void FillScreens()
    {
        foreach (Screen screen in Screen.AllScreens)
        {
            screens.Items.Add(new ScreenChoice(screen, screens.Items.Count + 1));
        }
        // A laptop's own screen is usually the main one, so the other one is the likelier choice.
        int external = Array.FindIndex(Screen.AllScreens, screen => !screen.Primary);
        screens.SelectedIndex = Math.Max(external, 0);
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

    private sealed class ScreenChoice(Screen screen, int number)
    {
        public string DeviceName { get; } = screen.DeviceName;

        public override string ToString() =>
            $"Screen {number}: {screen.Bounds.Width} x {screen.Bounds.Height}{(screen.Primary ? " (main)" : "")}";
    }
}
