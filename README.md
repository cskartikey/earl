# Earl

Menu bar control for Sennheiser MOMENTUM 4 on macOS.

<p align="center"><img src="docs/icon.png" width="128" alt="Earl"></p>

<p align="center"><img src="docs/demo.gif" width="540" alt="Earl's menu bar panel switching between noise cancelling, transparency and off"></p>

- Noise cancelling, transparency or off
- Transparency without pausing your music
- Adaptive, ambient level, wind reduction
- Battery and on-head status
- Smart double-tap (experimental): double-tap without the pause

## Install

1. Download the zip from [Releases](../../releases), unzip, move Earl.app to Applications.
2. Right-click Earl.app → Open (it isn't notarized).
3. Allow Bluetooth.

macOS 13+. Tested on one MOMENTUM 4.

## Build

```sh
Support/make-app.sh   # dist/Earl.app + zip
Support/test.sh       # tests
```

Command-line tools are enough; full Xcode isn't needed.

## Layout

| Path | |
|---|---|
| `Sources/GAIA` | Protocol and MOMENTUM 4 model |
| `Sources/Earl` | Menu bar app |
| `Sources/momentum-probe` | CLI for poking at the headphones |
| `Tools/probe-ui` | Probe Lab, a web UI for mapping commands |

Protocol: [PROTOCOL.md](PROTOCOL.md). Don't send unknown command IDs; some reset the headphones.

Builds on [Oein/sennheiser-desktop-client](https://github.com/Oein/sennheiser-desktop-client) and
[galen/momentumctl](https://codeberg.org/galen/momentumctl). Not affiliated with Sennheiser.

MIT, see [LICENSE](LICENSE).
