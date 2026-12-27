# InterTwin

Use a Mac and a Windows PC side by side as if they were one computer. Push the pointer
over the top edge of the Mac screen and it continues on the Windows monitor above it.

## What works in version 0.1

- The Mac's trackpad moves the Windows pointer, clicks and scrolls.
- Pairing with a 6-digit code, then an encrypted connection.

- An optional protection for the menu bar: cross only after a short push at the edge.

Not there yet: keyboard, dragging files, and crossing at the right edge.

## Start it

**Windows:** open `InterTwin.exe`. The first time, Windows asks whether it may use the
network. Allow **private** networks only.

**Mac:** needs Xcode or Apple's command line developer tools.

    swift run --package-path mac InterTwin

To pair, click **Pair a Mac** on Windows, enter the address it shows on the Mac, press
**Connect**, and compare the codes on both screens.

## Layout

| Folder            | What it is                                                    |
|-------------------|---------------------------------------------------------------|
| `protocol/`       | how both apps talk to each other, and shared test values       |
| `mac/`            | the Mac app (Swift, only Apple's own frameworks)              |
| `windows/Core`    | the Windows logic without a window                            |
| `windows/App`     | the Windows app (C#, only what is part of Windows)            |
| `windows/Loopback`| test helper: lets the Mac tests talk to the real server code  |

The Windows app uses .NET Framework 4.8 because it's part of Windows 10 and 11, so there
is nothing to install.

## Security

- Nothing is accepted without pairing, and pairing only works for 2 minutes after a click.
- The Mac accepts only the certificate it saw during pairing. The PC accepts only the token it gave out.
- Windows encrypts its saved keys for your user account.
- **Known limit:** the Mac keeps its token in a file that only your account can read, not in
  the keychain. The keychain needs a signed app, which comes with a later version.
- Whoever controls the paired Mac controls the PC. Pair only your own computers.

While you're on Windows, the Mac pointer is hidden and the Mac ignores clicks and typing.
Command-Tab always brings the pointer back to the Mac. If the connection drops, it comes back
by itself within a few seconds.
