# herdr-stray

Pops one pane out of Herdr into its own small macOS window that floats above every app, so an agent can sit on top of a browser on a small screen. The pane's spot in Herdr keeps its exact size and shows "this pane is out grazing — press Y to put it back". From the floating window, ⌃⌥←/→ switches which pane of that space is out and ⌃⌥↑/↓ moves to another space, while the main window stays where it is.

![herdr-stray](preview.png)

## What you see

- **In Herdr, after ⌘⇧O on a pane:** the pane is replaced, at the same size and place, by a placeholder pane named like the pane it replaces: the pane header's own name, two spaces and its folder (`~`-shortened), e.g. "t13  /private/tmp/herdr-stray-site". A mod pane's header shows only its name, so there is no program icon and the folder isn't dimmed.
  - Its card background is `canvas`. Centered on it, first the art (`mods/stray/pasture.svg`, drawn at 156×97 and tinted `muted`): on the left a fence as tall as the lamb, three outlined posts with pointed tops and two outlined planks, drawn in broken one-pixel strokes like text-art lines; on the right a Japanese text-art lamb, traced from the original so every stroke sits where the original font put it; grass marks run under both. Once the terminal ended, `fence.svg` shows the fence and grass alone. Then "this pane is out grazing" (lowercase on purpose; 15px, semibold, `foreground`), then "`<program> · <terminal>`" (13px, `muted`), then a 30px-tall `raised` button with a bordered "Y" key cap and "put back" (12px).
  - Below the button, while the placeholder doesn't have the keyboard: "click here first, then press Y" (11px, `dim`).
  - If the terminal ended: "this pane is done grazing" and "clear this spot".
- **The floating window (Herdr Stray.app):** default 520×360 at the bottom-right of the main screen, then wherever the person leaves it; at least 240×120. When narrow, the title bar gives way in order: the hint, the n/m count, the label, the space name.
  - **Title bar (30px, `chrome`):** sits beside the macOS window buttons, starting 74px from the left. It holds "‹", a 7px status dot (`working` / `blocked` / `done` / `idle` colour, else `dim`), the title button "`<space> : <label>`" with a `chevron.down` SF Symbol after it (12px; the space and chevron `muted`, the label `foreground`) and "`n/m`" (11px, `dim`). A label is the program, " · ", then the terminal's title when it says something (an agent's session: not empty, not the address or program, not a path, no "@"; leading status glyph dropped), else its folder's name. On the right: "›" and a "put back" button (`raised`, 64×20).
  - **Bottom border:** 1px, `border`, or `accent` while the bar has the keyboard (then also an `accent` "← → panes  ↑ ↓ spaces" hint).
  - **Terminal:** below the bar, in the Herdr theme's background, foreground and 16 ANSI colours. It uses the layout's terminal font if installed system-wide, else SF Mono.

## How it behaves

- **⌘⇧O** (`mod.open:stray`), or **Go stray** in the command palette (`mod.json` `palette` entry, same command), on a terminal pane pops it out. On the placeholder, or with nothing popped out and no terminal focused, it puts the pane back. One pane at a time: popping out another puts the first back.
- **Y** on the placeholder (after clicking it) or its button puts it back. The terminal returns to exactly the placeholder's spot and size, and gets the keyboard.
- **In the floating window:**
  - ⌃⌥←/→ or ⌘⌥←/→ switch to the previous/next terminal pane of the placeholder's space: its tabs in order, each in layout order, wrapping. The old one goes back; the new one's spot becomes the placeholder.
  - ⌃⌥↑/↓ or ⌘⌥↑/↓ (or clicking the space name) move to the previous/next space that has a terminal, showing the first terminal of that space's shown tab.
  - Clicking the title bar gives it the keyboard; then plain ←/→ and ↑/↓ switch repeatedly and the bar keeps the keyboard across switches. Enter/Esc return the keyboard to the terminal.
  - The main window never moves: putting a terminal back has to focus its placeholder (which shows that space), so each switch notes the shown space, tab and focused pane first and selects them again after.
  - Clicking the title opens the pane picker: a borderless panel just under the title (a child window, level `popUpMenu`), 240–440px wide and up to 460px tall (then it scrolls), `popover` background, 1px `border`, 8px corners, system shadow. Content: a "Starred" group first if any (each row "`<space> : <label>`"), then per space on this computer a heading (11px semibold `dim`) and its terminal panes tab by tab, indented 8px; 1px `border` dividers between groups. A row is 26px: a 6px status dot, the label (12px `foreground`, semibold for the pane shown, which also gets a 2px `accent` bar at the left), and on the right a star (SF Symbol `star` / `star.fill`, `dim` / `ansi3`), visible on hover or when starred; clicking it (un)stars without closing. Hover or ↑/↓ highlight a row (`hover`, 5px corners), click or Enter shows that pane like the arrows do, Esc, a click elsewhere or the title again closes it. Stars are terminal addresses kept in the app's UserDefaults (`starred`).
  - Dragging the bar moves the window.
  - ⌘⇧O, "put back", the close or minimise button (minimising would only hide it in the Dock), Ctrl+\ (detach) or the program ending all put it back.
- **Agent status:** the dot and label follow it within 1.5s. The theme follows Herdr's theme too.
- **Window frame:** the window is always on top (`NSWindow.Level.floating`) and on every Space. Its frame is saved on every move/resize and restored on the next pop-out, if it's still on a screen.
- **Other panes are never resized:** the window attaches to the one terminal only.

## Built from

- **Mod** `mods/stray/` (`main.js`, `mod.json`: `place: none`, `focusable: true`, `overlay: popup 1×1 frame none`). One view class with four roles, chosen by `props.role`:
  - `trigger` (no role): opened by `mod.open:stray` as an invisible popup. It does the work, then closes itself.
  - `slot`: the placeholder pane.
  - `ctl`: an invisible 2×2px `kind: "window"` overlay (key `stray-window`, `keep: true`) that takes the app's commands while a pane is out.
  - `bar`: only when the app isn't installed; an in-app window fallback with the same title bar.
- **Pop out** (each layout step waits until `panes()` shows the last one, polling every 16ms):
  1. Write `.float/state.json` first, so the window attaches while Herdr is still rearranging (attaching to a terminal Herdr still shows is fine). Run `open -g -a "~/Applications/Herdr Stray.app" --args <.float dir>` only when the app's heartbeat (`.float/alive`, epoch ms, rewritten every second) is older than 2.5s, and don't wait for it.
  2. `pane.split {pane, direction: "right", mod: "stray", props: {role: "slot", terminal}}`.
  3. `pane.swap {pane: slot, target: pane}`, so the slot comes first.
  4. `terminal.park {terminal}`, then `pane.rename` to the replaced pane's header text (name, two spaces, folder), resent until it sticks.
  5. Save the shared state, write `state.json` again with the slot, open `ctl`, then `hc keep <t>` (park turns keep off).
- **Put back:**
  1. Write `{"terminal": null}`: the app hides and lets go of the terminal but keeps running, so the next pop-out shows at once. It quits after 30 minutes hidden; ⌘Q puts the pane back, then quits.
  2. `pane.focus {slot}`, then `terminal.keep {terminal, place: "right"}`; wait for the pane in `panes()`.
  3. `pane.swap {pane: back, target: slot}`, then `pane.close {slot}`, then `pane.focus {back}`.
- **State:** `shared("stray")` holds `{terminal, slot, tab, overlay, float}`.
- **Mod → app:** `.float/state.json` holds `{terminal, title, space, places: [{space, panes: [{terminal, label, status}]}], pos, count, status, theme: theme(), font, font_size, hc}`. `hc` is from `command -v hc`.
- **App → mod:** `.float/cmd.json` holds `{cmd: next|prev|space-next|space-prev|show|in, id, terminal?}` (`show` carries the terminal to show), read by `ctl` through `watchFolder`. Commands run one at a time. Presses that arrive during a switch wait: repeated ←/→ (or ↑/↓) add up into one move, and any other command replaces what's waiting.
- **Switch:** write `state.json` with the next terminal first (the window shows it straight away), then put the old one back and pop the new one out. The view restore runs in the background, so the next switch can start at once (it stops the restore). A switch that starts while another is settling aims for the view from before the first one, not wherever the last switch left the window.
- **App** `mods/stray/app/` (Swift, SwiftPM, SwiftTerm `LocalProcessTerminalView`):
  - an `LSUIElement` app; it watches the `.float` folder and polls once a second as a backstop
  - one terminal view per terminal running `hc attach <t>`
  - frame kept in UserDefaults (`windowFrame`)
  - built by `app/build.sh` into `~/Applications/Herdr Stray.app`, ad-hoc signed.

## Watch out

- **Herdr's in-app windows can't float above other apps:** they're drawn inside Herdr's own window. A second herdr-app process (another `HERDR_APP_HOME`) does get its own window, but it attaches every terminal at a default 120×40 and fights the main window over sizes, garbling every pane. Only `hc attach`, which attaches to just one terminal, is safe.
- **Overlay sizes up to 1 are a share of the window.** A `width: 1, height: 1` invisible window covers all of Herdr and swallows every click; use 2.
- **Overlapping layout edits don't merge; the newest wins.** Sending `pane.swap`, `pane.rename` and `pane.close` back to back loses some of them (a placeholder kept its default name, or never closed). After each change, wait until `panes()` shows it before sending the next; resend renames and closes (safe to repeat) if they didn't stick. Any `stray` pane that isn't the current placeholder is an orphan: the controller closes those every 1.5s, and so do pop-out and put-back when they finish, but never while one is under way (a new placeholder isn't in the shared state yet).
- **Ordering:**
  - A closing pane's space goes to the pane before it, so always swap the placeholder to sit directly after the pane that should inherit its space.
  - Closing a mod copy cancels its pending tasks, so close the copy that's running the work last. A copy replaced through the same overlay key ends too, so pass the existing `ctl` along when switching instead of reopening it.
  - Save state before opening `ctl` (a fresh `ctl`/`bar` closes itself when there's no matching state).
- **SwiftTerm's view wants 80×25:** give it near-zero hugging and compression priorities, or it resizes the window on every attach.
- **`terminal.keep {place: "right"}` goes beside the focused pane**, and focusing a pane shows its space. Herdr picks the spot when the command arrives, so send `pane.focus` (placeholder), `terminal.keep` and the main window's own `space.select` / `tab.select` / `pane.focus` together, with no await between them: the window never visibly leaves. Then keep watching for a moment and select it again if a late focus moved it. Split, swap, park, rename and close never change the shown space.
- **Keys:** ⌃←/→ belongs to macOS Spaces, and plain ⌥←/→ is word-jump in terminals; hence ⌃⌥←/→.
- **Launch race:** a second `hc attach` started while a previous viewer is still letting go can exit at once. The app retries once within 2s before sending the pane home.
- macOS only; local machine terminals only.

## Done when

- ⌘⇧O on a pane: a floating window shows that terminal above other apps (window layer 3). The placeholder fills exactly the pane's old spot and size, and no other pane changes size or garbles.
- Y on the placeholder: the terminal returns to the same spot and width, and the floating window disappears at once.
- ⌃⌥→ in the window shows the next pane of the space ("3/4"); the previous one is back in its own spot. ⌃⌥↓ shows a pane of the next space. While doing either from another space, the main window's shown space and focused pane don't change.
- Resize the window, put it back, pop it out again: same size and position.
- Force-quitting the app and reopening it keeps the pane popped out and re-attached.
- `herdr-app check mods/stray` passes.
