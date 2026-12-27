# InterTwin

Use a Mac and a Windows PC side by side as if they were one computer. Push the pointer
over the edge of a Mac screen and it continues on the Windows screen that stands there.

## What works in version 0.2

- The Mac's trackpad and keyboard steer Windows while the pointer is there.
- **Screen placement:** drag the screens in the Mac window to where they stand on your desk.
- An optional protection for the menu bar: cross only after a short push at the top edge.
- Pairing with a 6-digit code, then an encrypted connection.

Not there yet: dragging files, and steering the Mac from Windows.

## Keyboard

| On the Mac              | On Windows                                      |
|-------------------------|-------------------------------------------------|
| Command (left)          | Ctrl, so Command-C still copies                 |
| Command (right)         | Windows key                                     |
| Control                 | Ctrl                                            |
| Option + letter         | types the Mac symbol, such as @                 |
| Option + any other key  | Alt, such as Alt-F4                             |
| Command-Tab             | stays on the Mac and brings the pointer back    |

InterTwin reads keys only while the pointer is on Windows.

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
