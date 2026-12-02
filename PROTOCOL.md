# MOMENTUM 4 protocol

Qualcomm GAIA v3 over RFCOMM. SDP service class `a2129ff3-081b-4c45-8afe-469d9c4842ec`, channel 2 here. Name `GAIA` on older firmware, empty now. Don't use channel 14 (iAP2).

Frame: `FF 03 LL LL VV VV CC CC payload`, length = payload only. Vendor `0495` (Sennheiser) unless noted.
Response = `cmd | 0100`, notification = `cmd | 0080`, error = `cmd | 0180`.

## Setup

Register notifications with `0495:0007 [feature]`. Registering on `001D:0007` is accepted but sends nothing.
Registering pushes current state.

| Feature | ID |
|---|---|
| Wear | 2 |
| Battery | 3 |
| Audio | 4 |
| EQ | 8 |
| Transparency | 12 |
| ANC | 13 |

## Commands

| Setting | Set | Get | Notification |
|---|---|---|---|
| Battery | | `0603` | `0683 [pct]` |
| Wear | | | `0482`: `02` off, `03` on |
| ANC | `1A04 [0/1]` | `1A05` | `1A85` |
| Transparency switch | `1804 [0/1]` | `1805` | `1885` |
| Transparency level | `1A02 [0–100]` | `1A03` | `1A83` |
| Noise control | `1A00 [mode, state]` | `1A01` | `1A81` (3 pairs) |

Noise control modes: `01` anti-wind (`00` off, `02` auto), `03` adaptive (`00`/`01`). Mode `02` always reads `00`.

Also pushed: `0880` codec (`FF` idle), `089A` sample rate (u32), `0884`, `0898`, `10xx` EQ (not decoded).

## Quirks

- Transparency switch on pauses music after ~2.5 s. Raising the level with the switch off doesn't.
- Adaptive on: `1A02` is acknowledged but the level stays 0. Turn adaptive off first.
- `1804 00` sends no `1885 00`.
- Double-tap toggles the transparency switch. Single tap and swipes are AVRCP.
- Changes from the phone app are pushed to the Mac too.
