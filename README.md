# herdr-stray

Pops a [Herdr](https://herdr.dev) pane out into its own little window that floats on top of everything. I use it to keep an agent in the corner while I look at the site it's changing.

Its spot in Herdr waits for it until you put it back.

<!-- ![herdr-stray](preview.png) -->

## Install

You need macOS 13+, the Herdr app and the Xcode command line tools.

```sh
git clone https://github.com/la-flaneur/herdr-stray.git
cd herdr-stray
./install.sh
```

This copies the mod into Herdr, binds ⌘⇧O if it's free and builds `~/Applications/Herdr Stray.app`. The first build takes about a minute.

## Keys

- ⌘⇧O pops out the pane you're on (or "Go stray" in the command palette). Press it again to put it back.
- ⌃⌥← / → switches to the previous or next pane.
- ⌃⌥↑ / ↓ switches space.
- Click the window's title to pick any pane. Star the ones you use most.

## How it works

Herdr mods can't open real macOS windows, so a small Swift app runs `hc attach` on just that one terminal. The mod parks the terminal and leaves a placeholder where it was. Nothing else in Herdr gets resized. [RECIPE.md](RECIPE.md) has the details.

## Uninstall

```sh
./uninstall.sh
```

MIT. The terminal is drawn by [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm). Not affiliated with Herdr.
