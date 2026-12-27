# InterTwin protocol, version 7

The Windows PC listens on TCP port 47800. The Mac connects to it. Everything travels
inside TLS 1.2 or newer, with a self-signed certificate that the Windows app creates
on its first start. The Mac only accepts cipher suites with forward secrecy (ECDHE).

## Frames

| Field   | Size    | Meaning                                  |
|---------|---------|------------------------------------------|
| type    | 1 byte  | see below                                |
| length  | 2 bytes | payload size, at most 65535              |
| payload | n bytes | depends on the type                      |

All numbers are big-endian.

| Type | Name    | Direction | Payload |
|------|---------|-----------|---------|
| 1    | hello   | Mac to PC | version (1), kind (1: 0 = pair, 1 = known), Mac id (16), token (32, only if known) |
| 2    | commit  | PC to Mac | SHA-256 commitment (32) |
| 3    | nonce   | Mac to PC | Mac nonce (32) |
| 4    | reveal  | PC to Mac | PC nonce (32) |
| 5    | confirm | Mac to PC | empty: the person confirmed the code on the Mac |
| 6    | token   | PC to Mac | new token (32) |
| 7    | welcome | PC to Mac | empty: the link is ready |
| 8    | reject  | PC to Mac | reason (1): 1 = version, 2 = unknown Mac, 3 = pairing is closed, 4 = declined |
| 9    | ping    | both      | empty: the Mac sends one every 2 seconds, the PC echoes it |
| 19   | screens | PC to Mac | count (1), then for each: x, y (4 + 4, signed), width, height (2 + 2) in pixels, scaling in percent (2), id and label (each: length (1), UTF-8). Sent after welcome and after every change |
| 20   | enter   | Mac to PC | empty: the pointer comes over |
| 21   | point   | Mac to PC | place in the screen list (1), x, y (2 + 2), 0 to 65535 along each side |
| 22   | button  | both      | button (1: 0 = left, 1 = right, 2 = middle), down (1) |
| 23   | scroll  | both      | dx, dy (2 + 2, signed), in Windows wheel units (120 = one notch) |
| 24   | leave   | Mac to PC | empty: the pointer is back on the Mac, let go of all keys and buttons |
| 25   | key     | both      | flags (1: 1 = down, 2 = extended key), scan code (2), plain (2), typed (2): what the key types on the sending side without modifiers, and what the person typed. UTF-16, 0 if nothing or on the way up |
| 26   | text    | both      | UTF-16: a finished symbol, typed as it is |
| 30   | offer item   | both      | offer (4), flags (1: 1 = folder, 2 = downloaded from the internet, only from the Mac), size (8), path (UTF-8, "/" between folders) |
| 31   | offer end    | both      | offer (4), number of items (4): the person holds these files over the other computer |
| 32   | drop         | Mac to PC | offer (4): the person let go |
| 33   | offer cancel | both      | offer (4): the person went back to the Mac or pressed Escape, or the PC has nothing to offer after all |
| 34   | offer done   | both      | offer (4): nothing more will be read |
| 35   | read         | both      | request (4), offer (4), item (4: its place in the list, from 0), offset (8), length (4, at most 60000) |
| 36   | data         | both      | request (4), contents |
| 37   | read failed  | both      | request (4) |
| 40   | edge         | PC to Mac | screen (1), x, y (2 + 2) as in point, dx, dy (2 + 2, signed): the PC's own mouse pushes against the outer edge |
| 41   | moved        | PC to Mac | screen (1), x, y (2 + 2): the PC's own mouse moved the pointer that the Mac is steering |
| 42   | move         | PC to Mac | dx, dy (2 + 2, signed) |
| 43   | back         | PC to Mac | empty: each side gets its own mouse and keyboard back, for example because the PC locks its screen |
| 44   | capture      | Mac to PC | empty: the PC's mouse and keyboard steer the Mac now, so Windows ignores them |
| 45   | release      | Mac to PC | screen (1), x, y (2 + 2): they belong to Windows again, and its pointer continues there |
| 46   | drag edge    | PC to Mac | same as edge, but the person drags files against it |
| 50   | clip sharing | Mac to PC    | on (1): off until the Mac says otherwise |
| 51   | clip offer   | both         | clip (4), kind (1: 0 = text, 1 = PNG picture), size (4) |
| 52   | clip read    | both         | clip (4), offset (4) |
| 53   | clip data    | both         | clip (4), contents (1 to 60000) |

dx and dy count sixteenths of a point: a pixel divided by the display scaling, times 16.

The Mac knows how all screens stand on the desk, so it alone decides where the pointer is.

The PC only accepts private IPv4 addresses. It closes a connection that isn't trusted after 10 seconds, or
3 minutes while pairing, and allows 4 such connections per address.

If nothing arrives for 6 seconds, either side closes the link. The Mac then frees its
pointer, and the PC releases every button it was holding.

## The way back

1. The PC's own mouse pushes against an outer edge, and the PC reports it (edge).
2. If a Mac screen stands there, the Mac answers with capture. Otherwise nothing happens.
3. The PC now sends move, button, scroll, key and text instead of using them itself.
4. When the pointer leaves the Mac towards a Windows screen, the Mac sends release.

There's only one pointer on the desk, whichever mouse moves it: after release the Mac also sends
enter, and after leave it sends capture (if macOS allows it to be steered). So both mice and
both keyboards always work where the pointer is.

## Keys

The two computers can have different keyboard layouts. The receiving side presses the key that has
the symbol `plain` there, or the one at the same position if there's none. If that wouldn't type
`typed`, it types the symbol directly. That way Y stays Y, and shortcuts work too.

If the link ends, the PC gets its mouse and keyboard back at once.

## Files

The Mac first sends only names and sizes, at most 10,000 items. Contents travel after the
drop, when Windows asks for them. The Mac answers only for items of a dropped offer, and only
by number, so the PC can't ask for any other file. The PC treats names as untrusted: it refuses
paths such as `../x` and replaces characters that Windows doesn't allow.

From Windows to the Mac, the same messages travel the other way. Each side counts its own offers and requests.

1. The person drags files against an edge (drag edge). If a Mac screen stands there, the Mac answers with capture.
2. The PC ends its own drag with Escape and sends the list. If the person has let go already, it sends button up instead.
3. The Mac starts a drag of its own. The person lets go (button up, there's no drop message), and
   from then on the PC answers questions about these files, until offer done.

## Clipboard

Each side offers what was copied there when the pointer leaves it, and only if it's new. The other
side then asks for one piece after another, so a large picture doesn't hold up the pointer. A newer
offer replaces an older one. Text (UTF-8, line breaks as `\n`) may have 4 MiB and a picture 32 MiB,
and the receiving side checks that too. Copied files and what password managers mark as private are
never offered.

## Pairing

The certificate is self-signed, so the first connection can't be trusted by itself.
Both computers show a 6-digit code, and a person checks that the codes are the same.

1. The PC picks a random nonce and sends only `SHA-256("InterTwin commit v1" + PC nonce)`.
2. The Mac sends its own random nonce.
3. The PC reveals its nonce, and the Mac checks it against step 1.
4. Both compute `SHA-256("InterTwin code v1" + certificate SHA-256 + Mac nonce + PC nonce)`.
   The first 4 bytes, modulo 1,000,000, are the code.

Someone in the middle has to use a different certificate, which changes the code.
Because of step 1 they can't try many nonces until the codes match, so they get one
guess in a million.

After both people confirm, the PC sends a random token. From then on the Mac accepts
only that certificate, and the PC accepts only that token.
