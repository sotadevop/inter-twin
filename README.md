# InterTwin

Use a Mac and a Windows PC side by side as if they were one computer. Push the pointer
over the edge of a Mac screen and it continues on the Windows screen that stands there.

## What works in version 0.7

- The Mac's trackpad and keyboard steer Windows while the pointer is there.
- **The way back:** the mouse and keyboard of the PC steer the Mac too. Push the Windows pointer
  over an edge where a Mac screen stands. This needs a permission, see below.
- **One pointer:** both mice and both keyboards work where the pointer is. The other one is hidden.
- Both computers may have different keyboard layouts. You get the letter that's on the key you press.
- **Screen placement:** drag the screens in the Mac window to where they stand on your desk.
- An optional protection for the menu bar: cross only after a short push at the top edge.
- **Files:** drag files or folders over the edge, keep holding, and drop them into any Explorer
  folder. They are copied, so the originals stay on the Mac. Escape or going back cancels.
- **Files, the other way:** the mouse of the PC drags files and folders from Windows into Finder. Escape cancels.
- **Shared clipboard:** copy text or a picture on one computer, paste it on the other. It's off until
  you turn it on in the Mac window, see below.
- Pairing with a 6-digit code, then an encrypted connection.

Not there yet: dragging files from Windows to the Mac with the trackpad or mouse of the Mac.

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

## Start it

**Windows:** open `InterTwin.exe`. The first time, Windows asks whether it may use the
network. Allow **private** networks only.

**Mac:** install `InterTwin.dmg` from the latest release, best with SotaHub, which also updates it.
Apple hasn't checked the app. If you install it by hand, macOS blocks the first start until you
click **Open Anyway** in System Settings > Privacy & Security.

To build it yourself you need Xcode or Apple's command line developer tools. Once per Mac, create a
signing certificate, so that macOS recognises InterTwin after an update. Then build and install it:

    mac/make-identity.sh
    mac/make-app.sh --install

The app is then in the Applications folder of your account. `mac/make-dmg.sh` packs the
built app into `InterTwin.dmg`. Build it on the same Mac each time: another certificate would make
macOS forget the permissions. For a quick try without installing,
`swift run --package-path mac InterTwin` works too, but then Windows can't steer the Mac.

macOS asks whether InterTwin may use the local network. To steer the Mac from Windows, click
**Allow...** in the window and follow the steps. The permission is called Accessibility up to macOS 26,
Device Control and Data Access from 27.0, and System & App Protection Override from 27.3.

To pair, click **Pair a Mac** on Windows, enter the address it shows on the Mac, press
**Connect**, and compare the codes on both screens.

## Layout

| Folder            | What it is                                                    |
|-------------------|---------------------------------------------------------------|
| `protocol/`       | how both apps talk to each other, and shared test values       |
| `mac/`            | the Mac app (Swift, only Apple's own frameworks)              |
| `windows/Core`    | the Windows logic without a window                            |
| `windows/App`     | the Windows app (C#, only what is part of Windows)            |
| `windows/AppTests` | drops files into a real folder, using Explorer's own code      |
| `windows/Loopback`| test helper: lets the Mac tests talk to the real server code  |

The Windows app uses .NET Framework 4.8 because it's part of Windows 10 and 11, so there
is nothing to install.

## Limits of dragging files

- At most 10,000 files and folders at once. Aliases, links and `.DS_Store` files are left out.
- Things that aren't files yet don't work, such as pictures straight from Photos or attachments from Mail.
- Windows programs that run as administrator don't accept the drop. That's a Windows rule.
- From Windows to the Mac, you can't go back to Windows while you hold the files. Press Escape instead.
- From Windows to the Mac, Finder takes the files, and so do apps that can take files which don't exist yet.
  Some apps don't. Drop the files in Finder first, and drag them on from there.

## Limits of the way back

- While a program that runs as administrator is in front, Windows hides mouse and keyboard from
  InterTwin, so you can't cross over from there.
- After Alt-Tab on Windows, each computer has its own pointer again until you next cross an edge.
- Caps Lock and media keys aren't passed on to the Mac.

## The shared clipboard

- What you copied goes along when the pointer goes to the other computer, not before.
- To paste on Windows what you copied on the Mac, macOS has to let InterTwin read the clipboard: System
  Settings > Privacy & Security > Paste from Other Apps. The other direction works without it.
- What a password manager marks as private stays where it is. **A password you copy from anywhere else,
  such as a note, does go along.** That's why the clipboard is off at first.
- What arrives stays out of the Windows clipboard history, Microsoft's cloud, and Apple's Universal Clipboard.
- Copied files don't go along. Drag them instead.

## Security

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

While you're on Windows, the Mac pointer is hidden and the Mac ignores clicks and typing.
Command-Tab always brings the pointer back to the Mac. If the connection drops, it comes back
by itself within a few seconds.
