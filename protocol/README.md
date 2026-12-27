# InterTwin protocol, version 2

The Windows PC listens on TCP port 47800. The Mac connects to it. Everything travels
inside TLS 1.2 or newer, with a self-signed certificate that the Windows app creates
on its first start.

## Frames

| Field   | Size    | Meaning                                  |
|---------|---------|------------------------------------------|
| type    | 1 byte  | see below                                |
| length  | 2 bytes | payload size, at most 1024               |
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
| 22   | button  | Mac to PC | button (1: 0 = left, 1 = right, 2 = middle), down (1) |
| 23   | scroll  | Mac to PC | dx, dy (2 + 2, signed), in Windows wheel units (120 = one notch) |
| 24   | leave   | Mac to PC | empty: the pointer is back on the Mac, let go of all keys and buttons |
| 25   | key     | Mac to PC | flags (1: 1 = down, 2 = extended key), scan code (2) |
| 26   | text    | Mac to PC | UTF-16: a finished symbol, typed as it is |

The Mac knows how all screens stand on the desk, so it alone decides where the pointer is.

If nothing arrives for 6 seconds, either side closes the link. The Mac then frees its
pointer, and the PC releases every button it was holding.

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
