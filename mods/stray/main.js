// herdr-stray: pop a pane out into its own always-on-top window, and back.
//
// One mod, three roles (props.role):
//   (none)  opened by ⌘⇧O (keys.json "mod.open:stray"): pops the focused pane
//           out, or pops it back in when pressed on the placeholder.
//   "slot"  the placeholder pane left where the terminal was, same size:
//           "this pane is out grazing — press Y to put it back".
//   "ctl"   invisible: while a pane is out in the Herdr Stray app (its own
//           always-on-top macOS window, ~/Applications/Herdr Stray.app), takes
//           that app's commands (next / prev / space-next / space-prev / show / in) from .float/cmd.json and
//           keeps .float/state.json (which terminal, its label, the theme) current.
//   "bar"   only without Herdr Stray: the title bar of an in-app window instead.
//           Click it, then ← / → switch panes of that space, ↑ / ↓ switch spaces.
//
// State is shared("stray"): { terminal, slot, tab, overlay, float }. One pane at a time.

import { View, div, svg } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import * as fs from "fs/promises";
import {
  appHome, checking, closeOverlay, exec, focused, home, nextCommand, notify, openOverlay, panes,
  props, readTextFile, run, settings, setShared, shared, spaces, terminals, theme, watchFolder,
} from "herdr";

const KEY = "stray";
const WINDOW = "stray-window";

const FLOAT_DIR = () => `${appHome()}/mods/stray/.float`;
const FLOAT_APP = () => `${home()}/Applications/Herdr Stray.app`;
let lastFloatJson = null;
let hcPath = null;

/** Where `hc` (herdr-core's CLI) is on this machine, for the window app's `hc attach`. */
async function findHc() {
  if (hcPath) return hcPath;
  try {
    const r = await exec("/bin/sh", ["-c", "command -v hc || command -v herdr-core"]);
    hcPath = r.stdout.trim().split("\n").pop() || null;
  } catch (_e) {}
  return hcPath;
}

const state = () => shared(KEY) ?? null;
const termInfo = (address) => terminals().find((t) => t.address === address);

async function waitFor(cx, pred, ms = 4000) {
  for (let waited = 0; waited < ms; waited += 16) {
    const v = pred();
    if (v) return v;
    await cx.sleep(16);  // about a frame: each layout step shows within one or two
  }
  return pred();
}

// Overlapping layout edits don't merge (the newest wins), so each change waits until
// Herdr shows it before the next one goes out; renames and closes, which are safe to
// repeat, are sent again if they didn't stick.

/** Where a pane sits among its tab's panes (layout order), or -1. */
function order(pane) {
  const p = panes().find((x) => x.pane === pane);
  return p ? panes().filter((x) => x.tab === p.tab).findIndex((x) => x.pane === pane) : -1;
}

async function closePane(cx, pane) {
  for (let i = 0; i < 5 && panes().some((p) => p.pane === pane); i++) {
    run("pane.close", { pane });
    if (await waitFor(cx, () => !panes().some((p) => p.pane === pane), 800)) return;
  }
}

/** Pop-outs and put-backs in progress (shared by every copy of the mod). */
let working = 0;

/** Closes placeholders that belong to no pop-out (there is only ever one), unless
 *  a pop-out or put-back is under way and a new placeholder may not be in the state yet. */
async function closeOrphans(cx) {
  if (working) return;
  const slot = state()?.slot;
  for (const p of panes().filter((p) => p.mod === KEY && p.pane !== slot)) {
    if (working) return;
    await closePane(cx, p.pane);
  }
}

function openWindow(terminal) {
  return openOverlay({
    kind: "window",
    key: WINDOW,
    keep: true,
    width: 0.46,
    height: 0.56,
    layout: {
      type: "column",
      children: [
        { type: "block", size: { px: 30 }, content: { mod: "stray", props: { role: "bar", terminal } } },
        { type: "block", content: { terminal } },
      ],
    },
  });
}

let floatKnown = null;
async function floatInstalled() {
  if (floatKnown === null) floatKnown = (await readTextFile(`${FLOAT_APP()}/Contents/Info.plist`)) !== null;
  return floatKnown;
}

/** A terminal's label in the stray window: its program, then what it's about: the
 *  title it set when that says something (an agent's session, "Fix login"), as
 *  Herdr's agents list shows it, else its folder ("bash · herdr-stray"). */
function titleOf(terminal) {
  const info = termInfo(terminal);
  const prog = info?.program?.name ?? terminal;
  const raw = info?.title ?? "";
  const live = raw.replace(/^[^\p{L}\p{N}~/]+/u, "").trim();  // drop a leading status glyph
  const telling = live && live !== terminal && live !== prog && !/^[~/]/.test(live) && !live.includes("@") &&
    live.toLowerCase() !== info?.program?.key;
  if (telling) return `${prog} · ${live}`;
  const folder = (info?.cwd ?? "").split("/").filter(Boolean).pop() ?? "";
  return `${prog}${folder ? ` · ${folder}` : ""}`;
}

/** Every space on this computer with its terminal panes, for the window's pane menu
 *  (the placeholder stands for the stray). Other machines' terminals can't be attached. */
function places(s) {
  const all = panes();
  return spaces()
    .filter((sp) => !sp.machine)
    .map((sp) => ({
      space: sp.name,
      panes: (sp.tabs ?? []).flatMap((tab) =>
        all
          .filter((p) => p.tab === tab.id)
          .map((p) => (p.pane === s.slot ? s.terminal : p.terminal))
          .filter(Boolean)
          .map((t) => ({ terminal: t, label: titleOf(t), status: termInfo(t)?.status ?? null }))),
    }))
    .filter((pl) => pl.panes.length);
}

/** What Herdr Stray shows: the terminal, its label, where it can switch to and the theme. */
function floatState(s) {
  if (!s?.terminal) return { terminal: null };
  const info = termInfo(s.terminal);
  const list = cycleList(s);
  const set = settings() ?? {};
  return {
    terminal: s.terminal,
    title: titleOf(s.terminal),
    places: places(s),
    space: spaceOf(s.tab)?.name ?? null,
    pos: list.indexOf(s.terminal) + 1,
    count: list.length,
    status: info?.status ?? null,
    theme: theme(),
    font: set.font ?? null,
    font_size: set.font_size ?? 13,
    hc: hcPath,
  };
}

/** Tells Herdr Stray to show `s.terminal` now, starting the app if it isn't running
 *  (it stays running, hidden, between pop-outs). */
async function showInWindow(s) {
  await findHc();
  await writeFloat(floatState(s));
  // Started only when it isn't running (it leaves a heartbeat every second). The app
  // is told where these files are (Herdr's home may be HERDR_APP_HOME). Not awaited.
  const beat = Number((await readTextFile(`${FLOAT_DIR()}/alive`)) ?? 0);
  if (!(Date.now() - beat < 2500)) exec("open", ["-g", "-a", FLOAT_APP(), "--args", FLOAT_DIR()]).catch(() => {});
}

async function writeFloat(obj) {
  const json = JSON.stringify(obj);
  if (json === lastFloatJson) return;
  await fs.mkdir(FLOAT_DIR(), { recursive: true });
  await fs.writeFile(`${FLOAT_DIR()}/state.json`, json);
  lastFloatJson = json;
}

// Bump when openCtl's window changes: an open controller from an older version replaces itself.
const CTL_VERSION = 2;

function openCtl() {
  // 2 px, not 1: Herdr reads sizes up to 1 as a share of the window (1 = all of it),
  // and an invisible window over everything swallows every click.
  return openOverlay({
    kind: "window", key: WINDOW, keep: true, frame: "none", width: 2, height: 2, at: { x: 0, y: 0 },
    mod: "stray", props: { role: "ctl", v: CTL_VERSION },
  });
}

/** The text Herdr's pane header shows for a terminal pane: its name, then its folder. */
function headerText(p) {
  const name = p.name || ((p.program?.agent || p.program?.shell) && p.program.name) || p.title || p.program?.name || "shell";
  const h = home();
  const cwd = p.cwd ?? "";
  const folder = cwd === h ? "~" : cwd.startsWith(h + "/") ? "~" + cwd.slice(h.length) : cwd;
  return folder ? `${name}  ${folder}` : name;
}

/** Moves `terminal`'s pane out (Herdr Stray, else an in-app window); a placeholder keeps its spot.
 *  `reuse`: the controller window already open (when switching panes). */
async function popOut(cx, terminal, reuse = null) {
  working++;
  try { await popOutSteps(cx, terminal, reuse); } finally { working--; }
  await closeOrphans(cx);
}

async function popOutSteps(cx, terminal, reuse) {
  const pane = panes().find((p) => p.terminal === terminal);
  if (!pane) throw new Error(`${terminal} has no pane`);
  viewGen++;  // a view restore still running from an earlier switch stops here
  // The window shows the terminal straight away; the layout catches up behind it.
  const float = await floatInstalled();
  if (float) await showInWindow({ terminal, slot: null, tab: pane.tab });
  const before = new Set(panes().map((p) => p.pane));
  run("pane.split", { pane: pane.pane, direction: "right", mod: "stray", props: { role: "slot", terminal } });
  const slot = await waitFor(cx, () => panes().find((p) => p.mod === "stray" && !before.has(p.pane)));
  if (!slot) throw new Error("the placeholder pane didn't appear");
  // A closing pane's space goes to the pane before it, so put the placeholder
  // first: [slot | pane]. When the pane goes, the slot gets exactly its spot.
  run("pane.swap", { pane: slot.pane, target: pane.pane });
  await waitFor(cx, () => order(slot.pane) >= 0 && order(slot.pane) < order(pane.pane), 2000);
  run("terminal.park", { terminal });
  await waitFor(cx, () => !panes().some((p) => p.terminal === terminal));
  // Name the placeholder like the pane it stands in for (a mod pane's header shows
  // only its name: no program icon or dimmed folder). Only now: layout edits that
  // overlap don't merge (the newest wins), so a rename sent together with the swap
  // and park can be lost. Check that it stuck, and send it again if not.
  const name = headerText(pane);
  for (let i = 0; i < 5; i++) {
    run("pane.rename", { pane: slot.pane, name });
    if (await waitFor(cx, () => panes().find((p) => p.pane === slot.pane)?.name === name, 800)) break;
  }
  // State first: the window's bar checks it when it starts.
  const base = { terminal, slot: slot.pane, tab: pane.tab };
  setShared(KEY, base);
  if (float) await writeFloat(floatState(base));
  // Opened last: when this runs inside the window being replaced, it ends here.
  const overlay = float ? reuse ?? openCtl() : openWindow(terminal);
  setShared(KEY, { ...state(), overlay, float });
  // Parking turns off core recovery; a popped-out agent should still survive a crash.
  exec("hc", ["keep", terminal]).catch(() => {});
}

/** Returns the popped-out terminal into its placeholder's spot. */
async function popIn(cx, opts = {}) {
  working++;
  let s;
  try { s = await popInSteps(cx, opts); } finally { working--; }
  if (opts.keepWindow || !s) return s;
  await closeOrphans(cx);
  // Last: when the popout's own window is doing this, closing it ends this task.
  if (s.overlay && props()?.overlay === s.overlay) closeOverlay(s.overlay);
  return s;
}

/** `view`: where the main window should stay (watched until it settles).
 *  `stay`: the same, for a switch, which watches it itself once the next pane is out. */
async function popInSteps(cx, { keepWindow = false, view = null, stay = null } = {}) {
  const home = view ?? stay;
  viewGen++;
  const s = state();
  if (!s) return null;
  // Herdr Stray lets go of the terminal first, so Herdr's pane is its only viewer.
  if (!keepWindow && s.float) await writeFloat({ terminal: null });
  const alive = !!termInfo(s.terminal) && termInfo(s.terminal).state !== "finished";
  const slotPane = panes().find((p) => p.pane === s.slot);
  if (alive && !panes().some((p) => p.terminal === s.terminal)) {
    // keep places the terminal beside the focused pane, and focusing the placeholder
    // shows its space. Herdr decides the spot when the command arrives, so the main
    // window goes straight back in the same breath, before a frame is drawn.
    if (slotPane) run("pane.focus", { pane: s.slot });
    run("terminal.keep", { terminal: s.terminal, place: slotPane ? "right" : "tab" });
    if (home) showView(home);
    const back = await waitFor(cx, () => panes().find((p) => p.terminal === s.terminal));
    if (!back) throw new Error(`${s.terminal} didn't come back`);
    // [slot | back] -> [back | slot], so closing the slot hands its whole spot back.
    if (slotPane) {
      run("pane.swap", { pane: back.pane, target: s.slot });
      await waitFor(cx, () => order(back.pane) >= 0 && order(back.pane) < order(s.slot), 2000);
    }
    finish(s, keepWindow);
    if (slotPane) await closePane(cx, s.slot);
    // Put back from the main window: the terminal gets the keyboard there.
    if (!home) run("pane.focus", { pane: back.pane });
  } else {
    finish(s, keepWindow);
    if (slotPane) await closePane(cx, s.slot);
  }
  if (view) await restoreView(cx, view, ++viewGen);
  return s;
}

/** Clears the state and closes the popout's window, unless that window is the
 *  caller (then popIn closes it at the very end). Runs before the placeholder
 *  closes, since pressing Y there runs this from inside the placeholder. */
function finish(s, keepWindow) {
  setShared(KEY, null);
  if (!keepWindow && s.overlay && props()?.overlay !== s.overlay) closeOverlay(s.overlay);
}

/** The space a tab belongs to. */
function spaceOf(tab) {
  return spaces().find((sp) => (sp.tabs ?? []).some((t) => t.id === tab));
}

/** The terminals the stray window can switch between: every terminal pane of the
 *  placeholder's space, tab by tab, in layout order (the placeholder stands for the stray). */
function cycleList(s) {
  const tabs = spaceOf(s.tab)?.tabs.map((t) => t.id) ?? [s.tab];
  const all = panes();
  return tabs.flatMap((tab) =>
    all.filter((p) => p.tab === tab).map((p) => (p.pane === s.slot ? s.terminal : p.terminal)).filter(Boolean));
}

/** What the main window shows, so switching from the stray window can put it back.
 *  (Bringing a terminal home needs its placeholder focused, which shows that space.) */
function captureView() {
  const sp = spaces().find((x) => x.active);
  const s = state();
  // The placeholder is about to close (and Herdr's pane list lags a close), so it
  // is never the pane to come back to; neither is the stray's own pane.
  const f = focused();
  const pane = f?.pane && f.pane !== s?.slot && f.terminal !== s?.terminal ? f.pane : null;
  return { space: sp?.id, tab: sp?.tabs.find((t) => t.active)?.id, pane };
}

/** Bumped by every pop-out, put-back and switch: a view restore from an earlier
 *  one stops, so it can't move focus while the next one places a pane. */
let viewGen = 0;

/** Where the main window was before a switch moved it, until a restore has put it
 *  back and seen it stay. A switch that starts while the last one is still settling
 *  aims for this, not for wherever the last switch left the window. */
let homeView = null;
const viewToRestore = () => homeView ?? captureView();

/** Shows space, tab and pane `v` in the main window. */
function showView(v) {
  run("space.select", { id: v.space });
  if (v.tab && spaces().some((x) => x.tabs.some((t) => t.id === v.tab))) run("tab.select", { id: v.tab });
  if (v.pane && panes().some((p) => p.pane === v.pane)) run("pane.focus", { pane: v.pane });
}

/** Puts the main window back on `v`. Herdr can apply a focus from the switch a
 *  moment later, so it keeps watching (up to a second, stopping once it has stayed
 *  put for a third of one) and selects `v` again if moved. */
async function restoreView(cx, v, gen) {
  if (!v?.space) return;
  let calm = 0;
  for (let i = 0; i < 20 && calm < 6 && gen === viewGen; i++) {
    const shown = spaces().find((x) => x.active);
    const moved = shown?.id !== v.space || (v.tab && shown?.tabs.find((t) => t.active)?.id !== v.tab);
    if (moved || i === 0) {
      calm = 0;
      showView(v);
    } else calm++;
    await cx.sleep(50);
  }
  if (gen === viewGen && homeView === v) homeView = null;  // settled
}

async function switchTo(cx, s, next) {
  working++;
  try { await switchSteps(cx, s, next); } finally { working--; }
}

async function switchSteps(cx, s, next) {
  const view = (homeView = viewToRestore());
  // The window shows the next terminal at once; Herdr's layout follows.
  const tab = panes().find((p) => p.terminal === next)?.tab;
  if (s.float && tab) await showInWindow({ terminal: next, slot: null, tab });
  await popIn(cx, { keepWindow: true, stay: view });
  await popOut(cx, next, s.float ? s.overlay : null);
  // In the background: the next switch can start at once (and stops this).
  const gen = ++viewGen;
  cx.spawn(async (cx) => restoreView(cx, view, gen));
}

/** Shows the previous/next terminal of the placeholder's space in the stray window. */
async function cycle(cx, step) {
  const s = state();
  if (!s) return;
  const list = cycleList(s);
  if (list.length < 2) return;
  const n = list.length;
  if (step % n === 0) return;  // → then ← (or a full lap): nothing to do
  await switchTo(cx, s, list[(((list.indexOf(s.terminal) + step) % n) + n) % n]);
}

/** Shows exactly `terminal` in the stray window (picked from its pane menu). */
async function show(cx, terminal) {
  const s = state();
  if (!s || terminal === s.terminal || !panes().some((p) => p.terminal === terminal)) return;
  await switchTo(cx, s, terminal);
}

/** Moves the stray window to the previous/next space that has a terminal: the one
 *  focused in that space's shown tab if it can tell, else that tab's first. */
async function switchSpace(cx, step) {
  const s = state();
  if (!s) return;
  const all = panes();
  const firstIn = (sp) => {
    const tabs = [...sp.tabs.filter((t) => t.active), ...sp.tabs.filter((t) => !t.active)];
    for (const t of tabs) {
      const p = all.find((p) => p.tab === t.id && p.terminal);
      if (p) return p.terminal;
    }
    return null;
  };
  const here = spaceOf(s.tab)?.id;
  const list = spaces().filter((sp) => sp.id === here || firstIn(sp));
  if (list.length < 2) return;
  const n = list.length;
  if (step % n === 0) return;
  const sp = list[(((list.findIndex((x) => x.id === here) + step) % n) + n) % n];
  const next = firstIn(sp);
  if (next) await switchTo(cx, s, next);
}

function fail(e) {
  notify({ title: "Stray", body: String(e?.message ?? e), level: "error" });
}

// A lamb that has wandered off outside its fence. The lamb is Japanese text art,
// traced so every stroke sits where the original font put it; the fence and grass
// are drawn in the same broken-stroke style. Both SVGs take the text colour, so
// they follow the theme. Once the pane ended, only the fence is left (fence.svg).
const PASTURE = { width: 445, height: 278, scale: 0.35 };

function strayArt(t, ended) {
  const w = Math.round(PASTURE.width * PASTURE.scale), h = Math.round(PASTURE.height * PASTURE.scale);
  return svg(ended ? "mods/stray/fence.svg" : "mods/stray/pasture.svg").flex_none().w(w).h(h).mb(10).text_color(t.muted);
}

// ------------------------------------------------------------------ the view

export default class Stray extends View {
  init(_props, cx) {
    this.role = props()?.role ?? "trigger";
    this.busy = false;
    this.handle = cx.focus_handle();
    if (this.role === "trigger") return this.trigger(cx);
    if (this.role === "ctl") return this.controller(cx);
    if (this.role === "bar") {
      const s = state();
      const overlay = props()?.overlay;
      if (s && s.terminal === props()?.terminal && overlay && s.overlay !== overlay) setShared(KEY, { ...s, overlay });
      // A window left over from an old popout (state gone or moved on) closes itself.
      if (!checking() && overlay && (!s || s.terminal !== props()?.terminal)) cx.timer.after(0, () => closeOverlay(overlay));
    }
    // Key commands ("stray.next" etc. in keys.json) reach every shown copy:
    // the bar acts on them, the placeholder only takes the keyboard.
    cx.spawn(async (cx) => {
      for (;;) {
        const c = await nextCommand();
        if (this.role === "slot" && c === "focus") this.handle.focus();
        if (this.role === "bar") {
          if (c === "next") this.act(cx, (cx) => cycle(cx, 1));
          else if (c === "prev") this.act(cx, (cx) => cycle(cx, -1));
          else if (c === "in") this.act(cx, (cx) => popIn(cx));
          else if (c === "close") closeOverlay(props().overlay);
          else if (c === "focus") this.handle.focus();
        }
        cx.notify();
      }
    });
  }

  controller(cx) {
    const overlay = props()?.overlay;
    if (checking()) return;
    if (!state()?.float) {
      cx.timer.after(0, () => overlay && closeOverlay(overlay));
      return;
    }
    if (props()?.v !== CTL_VERSION) {
      // Opening the same key replaces this window (and ends this copy).
      cx.timer.after(0, () => setShared(KEY, { ...state(), overlay: openCtl() }));
      return;
    }
    if (state().overlay !== overlay) setShared(KEY, { ...state(), overlay });
    // Label, status and theme changes go to the app as they happen.
    cx.timer.every(1500, (cx) => {
      const s = state();
      // Not mid-switch: the shared state still names the old terminal until the
      // switch is done, and writing it would flip the window back for a moment.
      if (s?.float && !working) writeFloat(floatState(s)).catch(() => {});
      cx.spawn(async (cx) => closeOrphans(cx));
    });
    cx.spawn(async (cx) => {
      const readCmd = async () => {
        try { return JSON.parse((await readTextFile(`${FLOAT_DIR()}/cmd.json`)) ?? "null"); } catch (_e) { return null; }
      };
      let last = (await readCmd())?.id ?? null;
      for (;;) {
        await watchFolder(FLOAT_DIR());
        const c = await readCmd();
        if (!c || c.id === last) continue;
        last = c.id;
        if (c.cmd === "next") this.queue(cx, "step", 1);
        else if (c.cmd === "prev") this.queue(cx, "step", -1);
        else if (c.cmd === "space-next") this.queue(cx, "space", 1);
        else if (c.cmd === "space-prev") this.queue(cx, "space", -1);
        else if (c.cmd === "show" && c.terminal) this.queue(cx, "show", c.terminal);
        else if (c.cmd === "in") this.queue(cx, "in", null);
      }
    });
  }

  trigger(cx) {
    const overlay = props()?.overlay;
    if (checking()) return;
    // Closing this invisible popup would cancel the work: close it when done.
    cx.spawn(async (cx) => {
      try {
        const f = focused();
        const s = state();
        // On the placeholder, or typing in the popout window itself: pop back in.
        if (s && (f?.pane === s.slot || f?.terminal === s.terminal || !f?.terminal)) await popIn(cx);
        else if (f?.terminal) {
          homeView = null;  // started from the main window: it's where the person is
          if (s) await popIn(cx, { keepWindow: true });
          await popOut(cx, f.terminal);
        }
      } catch (e) {
        fail(e);
      }
      if (overlay) closeOverlay(overlay);
    });
  }

  /** The window's commands, one switch at a time. Presses that arrive during a
   *  switch aren't dropped: repeated ←/→ (or ↑/↓) add up into one move, a pick or
   *  put back replaces what's waiting. */
  queue(cx, kind, value) {
    const p = this.pending;
    this.pending = p && p.kind === kind && (kind === "step" || kind === "space") ? { kind, value: p.value + value } : { kind, value };
    if (this.draining) return;
    this.draining = true;
    cx.spawn(async (cx) => {
      while (this.pending) {
        const { kind, value } = this.pending;
        this.pending = null;
        try {
          if (kind === "step") await cycle(cx, value);
          else if (kind === "space") await switchSpace(cx, value);
          else if (kind === "show") await show(cx, value);
          else if (kind === "in") await popIn(cx, { view: (homeView = viewToRestore()) });
        } catch (e) {
          fail(e);
        }
      }
      this.draining = false;
    });
  }

  act(cx, work) {
    if (this.busy) return;
    this.busy = true;
    cx.notify();
    cx.spawn(async (cx) => {
      try {
        await work(cx);
      } catch (e) {
        fail(e);
      }
      this.busy = false;
      cx.notify();
    });
  }

  render(cx) {
    if (this.role === "slot") return this.renderSlot(cx);
    if (this.role === "bar") return this.renderBar(cx);
    return div();
  }

  renderSlot(cx) {
    const t = theme();
    const address = props()?.terminal;
    const info = termInfo(address);
    const ended = !info || info.state === "finished";
    const name = info?.program?.name ?? address;
    return v_flex()
      .id("popout-slot")
      .track_focus(this.handle)
      .on_mouse_down("left", (_e, cx) => { this.handle.focus(); cx.notify(); })
      .on_key_down((e, cx) => {
        if (e.key !== "y" || e.modifiers?.platform || e.modifiers?.control || e.modifiers?.alt) return;
        cx.stop_propagation();
        this.act(cx, (cx) => popIn(cx));
      })
      .size_full()
      .items_center()
      .justify_center()
      .gap(8)
      .bg(t.canvas)
      .text_size(13)
      .child(strayArt(t, ended))
      .child(div().text_size(15).font_semibold().text_color(t.foreground).child(ended ? "this pane is done grazing" : "this pane is out grazing"))
      .child(div().text_color(t.muted).child(`${name} · ${address}`))
      .child(
        h_flex()
          .id("popout-in")
          .mt(4)
          .h(30)
          .px(12)
          .gap(8)
          .items_center()
          .rounded(8)
          .bg(t.raised)
          .text_color(t.foreground)
          .text_size(12)
          .cursor_pointer()
          .hover((s) => s.bg(t.hover))
          .on_click((_e, cx) => this.act(cx, (cx) => popIn(cx)))
          .child(
            div()
              .px(5)
              .rounded(4)
              .border_1()
              .border_color(t.input)
              .text_size(11)
              .font_semibold()
              .child("Y"),
          )
          .child(this.busy ? "Putting back…" : ended ? "clear this spot" : "put back"),
      )
      .child(div().text_size(11).text_color(t.dim).child(this.handle.is_focused() ? "" : "click here first, then press Y"));
  }

  renderBar(cx) {
    const t = theme();
    const address = props()?.terminal;
    const info = termInfo(address);
    const s = state();
    const list = s ? cycleList(s) : [];
    const pos = list.indexOf(address);
    const focusedBar = this.handle.is_focused();
    const status = info?.status;
    const dot = status && t[status] ? t[status] : t.dim;
    const folder = (info?.cwd ?? "").split("/").filter(Boolean).pop() ?? "";
    const stop = (_e, cx) => cx.stop_propagation();
    const button = (id, label, onClick, strong) =>
      h_flex()
        .id(id)
        .h(20)
        .px(strong ? 8 : 6)
        .items_center()
        .rounded(5)
        .text_size(11)
        .cursor_pointer()
        .text_color(strong ? t.foreground : t.muted)
        .when(strong, (el) => el.bg(t.raised))
        .hover((st) => st.bg(t.hover).text_color(t.foreground))
        .on_mouse_down("left", stop)
        .on_click((_e, cx) => onClick(cx))
        .child(label);

    return h_flex()
      .id("popout-bar")
      .track_focus(this.handle)
      .on_mouse_down("left", (_e, cx) => { this.handle.focus(); cx.notify(); })
      .on_key_down((e, cx) => {
        if (e.key === "left") this.act(cx, (cx) => cycle(cx, -1));
        else if (e.key === "right") this.act(cx, (cx) => cycle(cx, 1));
        else if (e.key === "up") this.act(cx, (cx) => switchSpace(cx, -1));
        else if (e.key === "down") this.act(cx, (cx) => switchSpace(cx, 1));
        else if (e.key === "enter" || e.key === "escape") run("pane.focus", { terminal: address });
        else return;
        cx.stop_propagation();
      })
      .size_full()
      .px(6)
      .gap(4)
      .items_center()
      .bg(t.chrome)
      .border_b_1()
      .border_color(focusedBar ? t.accent : t.border)
      .text_size(12)
      .child(button("popout-prev", "‹", (cx) => this.act(cx, (cx) => cycle(cx, -1))))
      .child(
        h_flex()
          .flex_1()
          .min_w(0)
          .gap(6)
          .items_center()
          .child(div().size(7).rounded(4).flex_none().bg(dot))
          .child(div().truncate().text_color(t.foreground).child(`${info?.program?.name ?? address}${folder ? ` · ${folder}` : ""}`))
          .when(list.length > 1 && pos >= 0, (el) => el.child(div().flex_none().text_size(11).text_color(t.dim).child(`${pos + 1}/${list.length}`)))
          .when(this.busy, (el) => el.child(div().flex_none().text_size(11).text_color(t.dim).frames(["·", "··", "···"], 250)))
          .when(focusedBar && !this.busy, (el) => el.child(div().flex_none().text_size(10).text_color(t.accent).child("← → panes  ↑ ↓ spaces"))),
      )
      .child(button("popout-next", "›", (cx) => this.act(cx, (cx) => cycle(cx, 1))))
      .child(button("popout-back", "put back", (cx) => this.act(cx, (cx) => popIn(cx)), true));
  }
}
