# InterTwin

Use a Mac and a Windows PC side by side as one computer: push the pointer over the edge of one screen and it goes on
at the other, with keyboard, files and clipboard. Two native apps: one for macOS, one for Windows.

## Requirements

- A Mac with macOS 13 or later, and a PC with Windows 10 or 11.
- Both on the same network. InterTwin doesn't work over the internet.
- Nothing else: the Windows app uses .NET Framework 4.8, which is part of Windows.

## Install

Both computers need InterTwin. [SotaHub](https://github.com/sotadevop/sota-hub) installs and updates it on both.
By hand, take the files from the [latest release](../../releases/latest):

1. **Windows:** open `InterTwin.exe`. The first time, Windows asks whether it may use the network. Allow **private**
   networks only.
2. **Mac:** open `InterTwin.dmg` and drag **InterTwin** into your Applications folder. The app is not notarized by Apple (that
   needs a paid developer account), so macOS blocks the first start. Open **System Settings > Privacy & Security**,
   scroll down and click **Open Anyway**. macOS also asks whether InterTwin may use the local network. Allow it.
3. **Pair them:** click **Pair a Mac** on Windows, enter the address it shows on the Mac, press **Connect**, and compare
   the 6-digit codes on both screens. From then on, the connection is encrypted.
4. **To steer the Mac from Windows,** click **Allow...** in the Mac window and follow the steps. The permission is called
   Accessibility up to macOS 26, Device Control and Data Access from 27.0, and System & App Protection Override
   from 27.3.

## Features

### Pointer and keyboard

- **Both ways:** the Mac's trackpad and keyboard steer Windows, and the mouse and keyboard of the PC steer the Mac.
- **One pointer:** both mice and both keyboards work where the pointer is. The other one is hidden.
- **Screen placement:** drag the screens in the Mac window to where they stand on your desk.
- **Different keyboard layouts** are fine. You get the letter that's on the key you press.
- **Menu bar protection,** if you want it: cross only after a short push at the top edge.

### Files

- **From the Mac to Windows:** drag files or folders over the edge, keep holding, and drop them into any Explorer folder.
  Going back to the Mac cancels.
- **From Windows to the Mac:** the mouse of the PC drags files and folders into Finder.
- **Copied, not moved:** the originals stay where they are. Escape cancels.

### Clipboard

- **Shared clipboard:** copy text or a picture on one computer, paste it on the other.
- **Off at first.** You turn it on in the Mac window. [More below](#the-shared-clipboard).

## Keyboard

| On the Mac              | On Windows                                      |
|-------------------------|-------------------------------------------------|
| Command (left)          | Ctrl, so Command-C still copies                 |
| Command (right)         | Windows key                                     |
| Control                 | Ctrl                                            |
| Option + letter         | types the Mac symbol, such as @                 |
| Option + any other key  | Alt, such as Alt-F4                             |
| Command-Tab             | stays on the Mac and brings the pointer back    |

| On Windows              | On the Mac                                      |
|-------------------------|-------------------------------------------------|
| Ctrl (left)             | Command, so Ctrl-C still copies                 |
| Ctrl (right), Windows   | Control                                         |
| Alt                     | Option                                          |
| AltGr + a key           | types the Windows symbol, such as @             |
| Alt-Tab                 | stays on Windows and brings the pointer back    |

Each computer reads its own keys only while its pointer is on the other one.

While you're on Windows, the Mac pointer is hidden and the Mac ignores clicks and typing.
Command-Tab always brings the pointer back to the Mac. If the connection drops, it comes back
by itself within a few seconds.

## The shared clipboard

- What you copied goes along when the pointer goes to the other computer, not before.
- To paste on Windows what you copied on the Mac, macOS has to let InterTwin read the clipboard: System
  Settings > Privacy & Security > Paste from Other Apps. The other direction works without it.
- What a password manager marks as private stays where it is. **A password you copy from anywhere else,
  such as a note, does go along.** That's why the clipboard is off at first.
- What arrives stays out of the Windows clipboard history, Microsoft's cloud, and Apple's Universal Clipboard.
- Copied files don't go along. Drag them instead.

## Safety

- Nothing is accepted without pairing, and pairing only works for 2 minutes after a click.
- Windows only answers devices on your own network, never addresses from the internet. Whoever hasn't
  shown a valid token after 10 seconds is disconnected, and no device can use up all connections.
- **Lost or sold a Mac?** Click **Forget Macs** on Windows. That disconnects it at once and locks it out.
- Recorded traffic stays secret even if someone steals a key later, because each connection makes new keys.
- The Mac accepts only the certificate it saw during pairing. The PC accepts only the token it gave out.
- Windows encrypts its saved keys for your user account.
- The Mac keeps its token in the login keychain. InterTwin's certificate isn't from Apple, so macOS asks
  for your Mac password at the first connection after each update. Only enter it right after an update.
  Versions before 0.6 kept the token in a file, which may still be in old backups. To make that copy useless,
  press **Forget PC** and pair again.
- The PC can read only files you dropped there, and only until they are copied. It asks by number,
  never by path. Windows checks all names, so a file can't end up outside the folder you chose.
- The same goes for files from Windows. The Mac also never replaces a file, never makes one executable, and
  marks each one as received, so macOS checks programs before their first start.
- Files that the Mac downloaded from the internet count as downloads on Windows too, so Windows warns
  before it starts them. On network drives, that only works for the first file of a drop.
- Whoever controls one of the paired computers controls the other. Pair only your own.
- The apps use no code from other people. The packages for the tests are pinned by checksum, and never run
  on the computer that builds the released program.
- The Mac permission for the way back is powerful: macOS only gives it as a whole. The app is signed
  with a hardened runtime, so other programs can't load code into it to use that permission.

## Where things are stored

| What | Where |
|---|---|
| Settings on the Mac | `~/Library/Application Support/InterTwin/settings.json` |
| Pairing on the Mac | the login keychain, as "InterTwin" |
| Pairing on Windows, encrypted | `%LOCALAPPDATA%\InterTwin\` |

## Known limitations

### Dragging files

- Dragging files from Windows to the Mac doesn't work yet with the trackpad or mouse of the Mac.
- At most 10,000 files and folders at once. Aliases, links and `.DS_Store` files are left out.
- Things that aren't files yet don't work, such as pictures straight from Photos or attachments from Mail.
- Windows programs that run as administrator don't accept the drop. That's a Windows rule.
- From Windows to the Mac, you can't go back to Windows while you hold the files. Press Escape instead.
- From Windows to the Mac, Finder takes the files, and so do apps that can take files which don't exist yet.
  Some apps don't. Drop the files in Finder first, and drag them on from there.

### Steering the Mac from Windows

- While a program that runs as administrator is in front, Windows hides mouse and keyboard from
  InterTwin, so you can't cross over from there.
- After Alt-Tab on Windows, each computer has its own pointer again until you next cross an edge.
- Caps Lock and media keys aren't passed on to the Mac.

## Building from source

**Windows:** you need the .NET 10 SDK. Then run:

```sh
dotnet build windows/App -c Release
```

The output is `windows/App/bin/Release/net48/InterTwin.exe`.

**Mac:** you need Xcode or Apple's command line developer tools. Once per Mac, create a signing certificate, so that macOS
recognises InterTwin after an update. Then build and install it:

```sh
mac/make-identity.sh
mac/make-app.sh --install
```

The app is then in the Applications folder of your account. `mac/make-dmg.sh` packs the built app into `InterTwin.dmg`.
Build it on the same Mac each time: another certificate would make macOS forget the permissions. For a quick try
without installing, `swift run --package-path mac InterTwin` works too, but then Windows can't steer the Mac.

GitHub builds and tests both apps on every push. Both apps take their version number from the file `VERSION`.
A new number there is published by itself once it's on `main` and all tests pass.

| Folder            | What it is                                                    |
|-------------------|---------------------------------------------------------------|
| `protocol/`       | how both apps talk to each other, and shared test values       |
| `mac/`            | the Mac app (Swift, only Apple's own frameworks)              |
| `windows/Core`    | the Windows logic without a window                            |
| `windows/App`     | the Windows app (C#, only what is part of Windows)            |
| `windows/AppTests` | drops files into a real folder, using Explorer's own code      |
| `windows/Loopback`| test helper: lets the Mac tests talk to the real server code  |

## License

[GNU General Public License v3.0](LICENSE). You may use, change and share InterTwin, but any distributed version,
including a modified one, must be released under the GPL-3.0 with its source code.
