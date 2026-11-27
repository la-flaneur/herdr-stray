// Herdr Stray: one always-on-top window showing a single Herdr terminal.
//
// Driven by the Herdr "stray" mod through two files in
// ~/.config/herdr-app/mods/stray/.float/:
//   state.json  written by the mod: which terminal to show, its label, theme.
//               {"terminal": null} means "nothing popped out": the app hides and
//               lets go of the terminal, but keeps running so the next pop-out is
//               instant (it quits after 30 minutes hidden, or if the folder goes).
//   cmd.json    written here: {"cmd": "next" | "prev" | "space-next" | "space-prev" |
//               "show" (with "terminal") | "in", "id": <unique>}.
// The terminal itself is `hc attach <t>` (herdr-core's own viewer), so only
// that one terminal is attached and the main Herdr window keeps the others.

import AppKit
import SwiftTerm

let home = FileManager.default.homeDirectoryForCurrentUser.path
// The mod passes its folder (`open --args <dir>`); this default is Herdr's usual home.
let floatDir = CommandLine.arguments.dropFirst().first(where: { $0.hasPrefix("/") })
  ?? home + "/.config/herdr-app/mods/stray/.float"
let statePath = floatDir + "/state.json"
let cmdPath = floatDir + "/cmd.json"
/// Rewritten every second while the app runs, so the mod knows it needn't start it.
let alivePath = floatDir + "/alive"
func beat() { try? String(Int(Date().timeIntervalSince1970 * 1000)).write(toFile: alivePath, atomically: true, encoding: .utf8) }

struct PaneRef: Decodable, Equatable {
  var terminal: String
  var label: String
  var status: String?
}

struct Place: Decodable, Equatable {
  var space: String
  var panes: [PaneRef]
}

struct FloatState: Decodable, Equatable {
  var terminal: String?
  var title: String?
  var space: String?
  var places: [Place]?
  var pos: Int?
  var count: Int?
  var status: String?
  var theme: [String: String]?
  var font: String?
  var font_size: Double?
  var hc: String?
}

func readState() -> FloatState? {
  guard let data = FileManager.default.contents(atPath: statePath) else { return nil }
  return try? JSONDecoder().decode(FloatState.self, from: data)
}

func sendCommand(_ cmd: String, terminal: String? = nil) {
  let id = String(DispatchTime.now().uptimeNanoseconds)
  var obj = ["cmd": cmd, "id": id]
  if let terminal { obj["terminal"] = terminal }
  let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
  let body = (String(data: data, encoding: .utf8) ?? "") + "\n"
  try? FileManager.default.createDirectory(atPath: floatDir, withIntermediateDirectories: true)
  try? body.write(toFile: cmdPath, atomically: true, encoding: .utf8)
}

func color(_ hex: String?, _ fallback: NSColor) -> NSColor {
  guard var s = hex?.trimmingCharacters(in: .whitespaces), s.hasPrefix("#") else { return fallback }
  s.removeFirst()
  guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return fallback }
  let rgba = s.count == 6 ? (v << 8) | 0xff : v
  return NSColor(srgbRed: CGFloat((rgba >> 24) & 0xff) / 255, green: CGFloat((rgba >> 16) & 0xff) / 255,
                 blue: CGFloat((rgba >> 8) & 0xff) / 255, alpha: CGFloat(rgba & 0xff) / 255)
}

func termColor(_ c: NSColor) -> SwiftTerm.Color {
  let s = c.usingColorSpace(.sRGB) ?? c
  return SwiftTerm.Color(red: UInt16(s.redComponent * 65535), green: UInt16(s.greenComponent * 65535),
                         blue: UInt16(s.blueComponent * 65535))
}

let hcPath: String = {
  for p in [home + "/.local/bin/hc", "/opt/homebrew/bin/hc", "/usr/local/bin/hc"]
  where FileManager.default.isExecutableFile(atPath: p) { return p }
  return "/opt/homebrew/bin/hc"
}()

// MARK: - Terminal view: ⌘-click on "all interfaces" links opens localhost

/// Dev servers print addresses like http://[::]:8765/ or http://0.0.0.0:3000/: "every network
/// interface", which browsers can't open. ⌘-clicking one opens the same page on localhost.
final class StrayTerminalView: LocalProcessTerminalView {
  override func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
    if var parts = URLComponents(string: request.link),
       let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
       let host = parts.host?.trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
       host == "::" || host == "0.0.0.0" {
      parts.host = "localhost"
      if let url = parts.url { NSWorkspace.shared.open(url); return }
    }
    super.requestOpenLink(source: source, request: request)
  }
}

// MARK: - Header: drag to move, click then ← / → to switch panes

final class HeaderButton: NSButton {
  var onPress: () -> Void = {}
  convenience init(_ title: String, bold: Bool = false, action: @escaping () -> Void) {
    self.init(frame: .zero)
    self.title = title
    onPress = action
    isBordered = false
    bezelStyle = .inline
    font = bold ? .systemFont(ofSize: 11, weight: .medium) : .systemFont(ofSize: 15, weight: .regular)
    target = self
    self.action = #selector(fire)
    wantsLayer = true
    layer?.cornerRadius = 5
    translatesAutoresizingMaskIntoConstraints = false
  }
  @objc func fire() { onPress() }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class HeaderView: NSView {
  var onKey: (NSEvent) -> Bool = { _ in false }
  var focusColor = NSColor.systemPink
  var borderColor = NSColor.separatorColor
  var fill = NSColor.windowBackgroundColor { didSet { needsDisplay = true } }
  var focused = false { didSet { needsDisplay = true } }

  override var acceptsFirstResponder: Bool { true }
  override func becomeFirstResponder() -> Bool { focused = true; return true }
  override func resignFirstResponder() -> Bool { focused = false; return true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    window?.performDrag(with: event)
  }
  override func keyDown(with event: NSEvent) {
    if !onKey(event) { super.keyDown(with: event) }
  }
  override func draw(_ dirtyRect: NSRect) {
    fill.setFill()
    bounds.fill()
    (focused ? focusColor : borderColor).setFill()
    NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
  }
}

// MARK: - Pane menu: spaces with their panes, starred ones on top

/// Starred terminals, kept between pop-outs.
let starKey = "starred"
func starred() -> [String] { UserDefaults.standard.stringArray(forKey: starKey) ?? [] }
func toggleStar(_ terminal: String) -> Bool {
  var list = starred()
  let on = !list.contains(terminal)
  if on { list.append(terminal) } else { list.removeAll { $0 == terminal } }
  UserDefaults.standard.set(list, forKey: starKey)
  return on
}

/// Colours for the pane picker, from the Herdr theme the mod sends.
struct PickerColors {
  let bg, border, fg, muted, dim, hover, accent, star: NSColor
  init(_ t: [String: String]) {
    bg = color(t["popover"] ?? t["raised"], NSColor(white: 0.13, alpha: 1))
    border = color(t["border"], NSColor(white: 0.25, alpha: 1))
    fg = color(t["foreground"], .white)
    muted = color(t["muted"], .secondaryLabelColor)
    dim = color(t["dim"], .tertiaryLabelColor)
    hover = color(t["hover"] ?? t["selected"], NSColor(white: 1, alpha: 0.08))
    accent = color(t["accent"], .systemPink)
    star = color(t["ansi3"] ?? t["ansi11"], .systemYellow)
  }
}

func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .medium) -> NSImage? {
  NSImage(systemSymbolName: name, accessibilityDescription: nil)?
    .withSymbolConfiguration(.init(pointSize: size, weight: weight))
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// One pane in the picker: click to show it; the star (shown on hover, or always
/// once starred) keeps it at the top.
final class PickerPaneRow: NSView {
  let terminal: String
  var onPick: (String) -> Void = { _ in }
  var onHover: (PickerPaneRow) -> Void = { _ in }
  var highlighted = false { didSet { needsDisplay = true; updateStar() } }
  private let colors: PickerColors
  private let current: Bool
  private var isStarred: Bool
  private let star = NSButton(frame: .zero)
  override var isFlipped: Bool { true }

  init(pane: PaneRef, label: String, current: Bool, isStarred: Bool, indent: CGFloat, width: CGFloat, status: NSColor?, colors: PickerColors) {
    terminal = pane.terminal
    self.colors = colors
    self.current = current
    self.isStarred = isStarred
    super.init(frame: NSRect(x: 0, y: 0, width: width, height: 26))
    let dot = NSView(frame: NSRect(x: 14 + indent, y: 10, width: 6, height: 6))
    dot.wantsLayer = true
    dot.layer?.cornerRadius = 3
    dot.layer?.backgroundColor = (status ?? colors.dim).cgColor
    addSubview(dot)
    let text = NSTextField(labelWithString: label)
    text.font = .systemFont(ofSize: 12, weight: current ? .semibold : .regular)
    text.textColor = colors.fg
    text.lineBreakMode = .byTruncatingTail
    text.frame = NSRect(x: 27 + indent, y: 5, width: width - 27 - indent - 34, height: 16)
    addSubview(text)
    star.isBordered = false
    star.bezelStyle = .inline
    star.imagePosition = .imageOnly
    star.target = self
    star.action = #selector(flipStar)
    star.toolTip = "Star: keep at the top"
    star.frame = NSRect(x: width - 30, y: 3, width: 22, height: 20)
    addSubview(star)
    updateStar()
  }
  required init?(coder: NSCoder) { fatalError() }

  private func updateStar() {
    star.image = symbol(isStarred ? "star.fill" : "star", size: 11)
    star.contentTintColor = isStarred ? colors.star : colors.dim
    star.isHidden = !(isStarred || highlighted)
  }
  @objc private func flipStar() { isStarred = toggleStar(terminal); updateStar() }

  override func updateTrackingAreas() {
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
  }
  override func mouseEntered(with event: NSEvent) { onHover(self) }
  override func mouseExited(with event: NSEvent) { highlighted = false }
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) {
    if star.frame.contains(convert(event.locationInWindow, from: nil)) { return }
    onPick(terminal)
  }
  override func draw(_ dirtyRect: NSRect) {
    if highlighted {
      colors.hover.setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 5, yRadius: 5).fill()
    }
    if current {
      colors.accent.setFill()
      NSBezierPath(roundedRect: NSRect(x: 5, y: 6, width: 2, height: bounds.height - 12), xRadius: 1, yRadius: 1).fill()
    }
  }
}

final class PickerPanel: NSPanel {
  override var canBecomeKey: Bool { true }
}

/// The pane picker under the title: our own panel in the theme's colours. Starred
/// panes first, then each space and its panes. ↑/↓ and Enter pick, Esc or a click
/// elsewhere closes it.
final class PanePicker: NSObject {
  private var panel: PickerPanel?
  private var monitors: [Any] = []
  private var rows: [PickerPaneRow] = []
  private var onPick: (String) -> Void = { _ in }
  private weak var anchor: NSView?
  var isOpen: Bool { panel != nil }

  func open(below anchor: NSView, state: FloatState, onPick: @escaping (String) -> Void) {
    close()
    guard let window = anchor.window, let places = state.places, !places.isEmpty else { return }
    self.onPick = onPick
    self.anchor = anchor
    let colors = PickerColors(state.theme ?? [:])
    let t = state.theme ?? [:]
    let stars = starred()
    let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    func textWidth(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width }
    let labels = places.flatMap { pl in pl.panes.map { "\(pl.space) : \($0.label)" } }
    let width = min(440, max(240, (labels.map(textWidth).max() ?? 0) + 27 + 12 + 40))

    let doc = FlippedView()
    var y: CGFloat = 6
    rows = []
    func heading(_ title: String) {
      let l = NSTextField(labelWithString: title)
      l.font = .systemFont(ofSize: 11, weight: .semibold)
      l.textColor = colors.dim
      l.lineBreakMode = .byTruncatingTail
      l.frame = NSRect(x: 14, y: y + 5, width: width - 28, height: 15)
      doc.addSubview(l)
      y += 22
    }
    func divider() {
      let line = NSView(frame: NSRect(x: 10, y: y + 5, width: width - 20, height: 1))
      line.wantsLayer = true
      line.layer?.backgroundColor = colors.border.cgColor
      doc.addSubview(line)
      y += 11
    }
    func row(_ p: PaneRef, label: String, indent: CGFloat) {
      let r = PickerPaneRow(pane: p, label: label, current: p.terminal == state.terminal, isStarred: stars.contains(p.terminal),
                            indent: indent, width: width, status: p.status.flatMap { t[$0] }.map { color($0, colors.dim) }, colors: colors)
      r.frame.origin = NSPoint(x: 0, y: y)
      r.onPick = { [weak self] term in self?.pick(term) }
      r.onHover = { [weak self] r in self?.highlight(r) }
      doc.addSubview(r)
      rows.append(r)
      y += 26
    }
    let starredPanes = stars.compactMap { s in places.lazy.compactMap { pl in pl.panes.first { $0.terminal == s }.map { (pl, $0) } }.first }
    if !starredPanes.isEmpty {
      heading("Starred")
      for (pl, p) in starredPanes { row(p, label: "\(pl.space) : \(p.label)", indent: 0) }
      divider()
    }
    for (i, pl) in places.enumerated() {
      if i > 0 { divider() }
      heading(pl.space)
      for p in pl.panes { row(p, label: p.label, indent: 8) }
    }
    y += 6
    doc.frame = NSRect(x: 0, y: 0, width: width, height: y)

    // Below the title, as tall as fits on the screen (then it scrolls).
    let a = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
    let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
    let height = min(y, max(120, a.minY - 4 - screen.minY - 8), 460)
    var x = a.minX - 8
    x = min(max(x, screen.minX + 8), screen.maxX - width - 8)
    let frame = NSRect(x: x, y: a.minY - 4 - height, width: width, height: height)

    let p = PickerPanel(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    p.level = .popUpMenu
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = true
    p.isReleasedWhenClosed = false
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    let box = NSView(frame: NSRect(origin: .zero, size: frame.size))
    box.wantsLayer = true
    box.layer?.backgroundColor = colors.bg.cgColor
    box.layer?.cornerRadius = 8
    box.layer?.borderWidth = 1
    box.layer?.borderColor = colors.border.cgColor
    box.layer?.masksToBounds = true
    let scroll = NSScrollView(frame: box.bounds)
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = y > height
    scroll.scrollerStyle = .overlay
    scroll.autohidesScrollers = true
    scroll.documentView = doc
    box.addSubview(scroll)
    p.contentView = box
    window.addChildWindow(p, ordered: .above)
    p.makeKeyAndOrderFront(nil)
    panel = p
    // The current pane is in view and highlighted, ready for ↑/↓.
    if let cur = rows.first(where: { $0.terminal == state.terminal }) {
      highlight(cur)
      doc.scrollToVisible(cur.frame.insetBy(dx: 0, dy: -30))
    }

    monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
      guard let self, self.isOpen else { return e }
      switch e.keyCode {
      case 53: self.close(); return nil                              // esc
      case 125: self.move(1); return nil                              // down
      case 126: self.move(-1); return nil                             // up
      case 36, 76: if let r = self.rows.first(where: \.highlighted) { self.pick(r.terminal) }; return nil  // return
      default: return e
      }
    } as Any)
    monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
      guard let self, e.window !== self.panel else { return e }
      // A click on the title itself is left to the title, which closes the picker.
      if let a = self.anchor, e.window === a.window, a.bounds.contains(a.convert(e.locationInWindow, from: nil)) { return e }
      self.close()
      return e
    } as Any)
    if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in self?.close() }) {
      monitors.append(g)
    }
  }

  private func highlight(_ r: PickerPaneRow) { rows.forEach { $0.highlighted = $0 === r } }
  private func move(_ by: Int) {
    guard !rows.isEmpty else { return }
    let i = rows.firstIndex(where: \.highlighted).map { ($0 + by + rows.count) % rows.count } ?? 0
    highlight(rows[i])
    rows[i].superview?.scrollToVisible(rows[i].frame)
  }
  private func pick(_ terminal: String) {
    let f = onPick
    close()
    f(terminal)
  }
  func close() {
    monitors.forEach(NSEvent.removeMonitor)
    monitors = []
    if let p = panel { p.parent?.removeChildWindow(p); p.orderOut(nil) }
    panel = nil
    rows = []
  }
}

// MARK: - App

final class FloatController: NSObject, NSApplicationDelegate, NSWindowDelegate, LocalProcessTerminalViewDelegate {
  var window: NSWindow!
  let header = HeaderView()
  let dot = NSView()
  var titleButton: HeaderButton!
  let picker = PanePicker()
  let posLabel = NSTextField(labelWithString: "")
  let hint = NSTextField(labelWithString: "← → panes  ↑ ↓ spaces")
  var prevButton: HeaderButton!
  var nextButton: HeaderButton!
  var backButton: HeaderButton!
  var termView: LocalProcessTerminalView?
  var shown: FloatState?
  var attached: String?
  var quitting = false
  var watcher: DispatchSourceFileSystemObject?
  var fileWatcher: DispatchSourceFileSystemObject?
  var lastStateDate: Date?
  /// Saving starts only once the remembered frame is back, so setup never overwrites it.
  var frameRestored = false
  var attachedAt = Date.distantPast
  var retried = false
  /// Put back was clicked: stay hidden until the mod answers, even if a label update lands first.
  var hiding = false
  var restingSince: Date?
  var quitWhenPutBack = false
  let frameKey = "windowFrame"

  func applicationDidFinishLaunching(_ note: Notification) {
    beat()
    guard let state = readState(), state.terminal != nil else { return quit() }
    buildMenu()
    buildWindow()
    apply(state)
    restoreFrame()
    watch()
    // Shown without taking focus from Herdr; clicking it gives it the keyboard.
    window.orderFrontRegardless()
  }

  // ⌘C / ⌘V / ⌘A reach the terminal through the menu's key equivalents.
  func buildMenu() {
    let main = NSMenu()
    let appItem = NSMenuItem()
    let appMenu = NSMenu()
    appMenu.addItem(withTitle: "Put back", action: #selector(popBackIn), keyEquivalent: "q")
    appItem.submenu = appMenu
    main.addItem(appItem)
    let editItem = NSMenuItem()
    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = edit
    main.addItem(editItem)
    NSApp.mainMenu = main
  }

  func buildWindow() {
    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
                      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                      backing: .buffered, defer: false)
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isReleasedWhenClosed = false
    window.level = .floating
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.minSize = NSSize(width: 240, height: 120)
    window.delegate = self
    // Minimising would only hide the pane in the Dock: the yellow button puts it back instead.
    if let mini = window.standardWindowButton(.miniaturizeButton) {
      mini.target = self
      mini.action = #selector(popBackIn)
      mini.toolTip = "Put back"
    }

    let content = NSView()
    content.wantsLayer = true
    window.contentView = content

    header.translatesAutoresizingMaskIntoConstraints = false
    header.onKey = { [weak self] e in self?.headerKey(e) ?? false }
    content.addSubview(header)

    prevButton = HeaderButton("‹") { sendCommand("prev") }
    nextButton = HeaderButton("›") { sendCommand("next") }
    titleButton = HeaderButton("") { [weak self] in self?.openPaneMenu() }
    titleButton.toolTip = "Pick a pane"
    titleButton.font = .systemFont(ofSize: 12)
    titleButton.lineBreakMode = .byTruncatingTail
    titleButton.alignment = .left
    backButton = HeaderButton("put back", bold: true) { [weak self] in self?.popBackIn() }
    dot.wantsLayer = true
    dot.layer?.cornerRadius = 3.5
    dot.translatesAutoresizingMaskIntoConstraints = false
    for l in [posLabel, hint] {
      l.translatesAutoresizingMaskIntoConstraints = false
      l.lineBreakMode = .byTruncatingTail
      l.font = .systemFont(ofSize: 12)
    }
    posLabel.font = .systemFont(ofSize: 11)
    hint.font = .systemFont(ofSize: 10)
    // When the window is narrow the bar gives way in this order: the hint, the n/m
    // count, then the title. The arrows and put back stay.
    hint.setContentCompressionResistancePriority(.init(200), for: .horizontal)
    posLabel.setContentCompressionResistancePriority(.init(220), for: .horizontal)
    titleButton.setContentCompressionResistancePriority(.init(240), for: .horizontal)
    for v in [prevButton!, dot, titleButton!, posLabel, hint, nextButton!, backButton!] as [NSView] { header.addSubview(v) }

    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: content.topAnchor),
      header.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      header.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      header.heightAnchor.constraint(equalToConstant: 30),
      prevButton.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 74),
      prevButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
      prevButton.widthAnchor.constraint(equalToConstant: 20),
      dot.leadingAnchor.constraint(equalTo: prevButton.trailingAnchor, constant: 6),
      dot.centerYAnchor.constraint(equalTo: header.centerYAnchor),
      dot.widthAnchor.constraint(equalToConstant: 7),
      dot.heightAnchor.constraint(equalToConstant: 7),
      titleButton.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 4),
      titleButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
      titleButton.heightAnchor.constraint(equalToConstant: 20),
      posLabel.leadingAnchor.constraint(equalTo: titleButton.trailingAnchor, constant: 4),
      posLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
      hint.leadingAnchor.constraint(equalTo: posLabel.trailingAnchor, constant: 6),
      hint.centerYAnchor.constraint(equalTo: header.centerYAnchor),
      hint.trailingAnchor.constraint(lessThanOrEqualTo: nextButton.leadingAnchor, constant: -4),
      nextButton.trailingAnchor.constraint(equalTo: backButton.leadingAnchor, constant: -6),
      nextButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
      nextButton.widthAnchor.constraint(equalToConstant: 20),
      backButton.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
      backButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
      backButton.heightAnchor.constraint(equalToConstant: 20),
      backButton.widthAnchor.constraint(equalToConstant: 64),
    ])

    // ⌃⌥← / ⌃⌥→ (or ⌘⌥← / ⌘⌥→) switch panes, ⌃⌥↑ / ⌃⌥↓ switch Herdr spaces and ⌘⇧O
    // puts the pane back, from anywhere in the window, even while the terminal has the
    // keyboard. Plain ⌥← / ⌥→ stay word jumps in the terminal; ⌃ + arrows belong to macOS.
    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
      guard let self else { return e }
      let mods = e.modifierFlags.intersection([.command, .option, .shift, .control])
      let switching = mods == [.control, .option] || mods == [.command, .option]
      if switching && e.keyCode == 123 { sendCommand("prev"); return nil }
      if switching && e.keyCode == 124 { sendCommand("next"); return nil }
      if switching && e.keyCode == 126 { sendCommand("space-prev"); return nil }
      if switching && e.keyCode == 125 { sendCommand("space-next"); return nil }
      if mods == [.command, .shift] && e.charactersIgnoringModifiers?.lowercased() == "o" { self.popBackIn(); return nil }
      return e
    }
  }

  func headerKey(_ e: NSEvent) -> Bool {
    switch e.keyCode {
    case 123: sendCommand("prev")
    case 124: sendCommand("next")
    case 126: sendCommand("space-prev")
    case 125: sendCommand("space-next")
    case 36, 53: if let t = termView { window.makeFirstResponder(t) }  // return, esc
    default: return false
    }
    return true
  }

  /// The pane picker under the title (click again to close it).
  func openPaneMenu() {
    if picker.isOpen { picker.close(); return }
    guard let state = shown else { return }
    let current = state.terminal
    picker.open(below: titleButton, state: state) { terminal in
      if terminal != current { sendCommand("show", terminal: terminal) }
    }
  }

  /// Hides the window at once, then asks the mod to put the pane back; the mod
  /// answers with {"terminal": null}, which quits. If it doesn't answer (Herdr not
  /// running), the window comes back so the pane isn't hidden away.
  @objc func popBackIn() {
    hiding = true
    picker.close()
    window.orderOut(nil)
    sendCommand("in")
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
      guard let self, !self.quitting, self.hiding, readState()?.terminal != nil else { return }
      self.hiding = false
      self.window.orderFrontRegardless()
    }
  }

  // MARK: state

  func apply(_ state: FloatState) {
    guard let terminal = state.terminal else { return rest() }
    let t = state.theme ?? [:]
    let bg = color(t["background"], .black)
    let fg = color(t["foreground"], .white)
    let chrome = color(t["chrome"], bg)
    let muted = color(t["muted"], .secondaryLabelColor)
    let dim = color(t["dim"], .tertiaryLabelColor)
    let accent = color(t["accent"], .systemPink)
    let raised = color(t["raised"], chrome)

    window.backgroundColor = bg
    window.appearance = NSAppearance(named: .darkAqua)
    header.fill = chrome
    header.focusColor = accent
    header.borderColor = color(t["border"], .separatorColor)
    // "demo : bash · herdr-stray" and a chevron: click it for the pane picker.
    let title = NSMutableAttributedString()
    if let sp = state.space, !sp.isEmpty {
      title.append(NSAttributedString(string: sp + " : ", attributes: [.foregroundColor: muted, .font: titleButton.font!]))
    }
    title.append(NSAttributedString(string: state.title ?? terminal, attributes: [.foregroundColor: fg, .font: titleButton.font!]))
    titleButton.attributedTitle = title
    titleButton.image = symbol("chevron.down", size: 8, weight: .semibold)
    titleButton.imagePosition = .imageTrailing
    titleButton.imageHugsTitle = true
    titleButton.contentTintColor = muted
    if let p = state.pos, let c = state.count, c > 1 { posLabel.stringValue = "\(p)/\(c)" } else { posLabel.stringValue = "" }
    posLabel.textColor = dim
    hint.textColor = accent
    hint.isHidden = !header.focused
    dot.layer?.backgroundColor = color(state.status.flatMap { t[$0] }, dim).cgColor
    for b in [prevButton!, nextButton!] { b.contentTintColor = muted; b.attributedTitle = NSAttributedString(string: b.title, attributes: [.foregroundColor: muted, .font: b.font!]) }
    backButton.layer?.backgroundColor = raised.cgColor
    backButton.attributedTitle = NSAttributedString(string: "put back", attributes: [.foregroundColor: fg, .font: backButton.font!])
    window.title = state.title ?? terminal

    if attached != terminal { hiding = false; attach(terminal, state: state) }
    else if let v = termView { style(v, state) }
    shown = state
    restingSince = nil
    if !window.isVisible && !hiding { window.orderFrontRegardless() }
  }

  func style(_ v: LocalProcessTerminalView, _ state: FloatState) {
    let t = state.theme ?? [:]
    let bg = color(t["background"], .black)
    let fg = color(t["foreground"], .white)
    v.nativeBackgroundColor = bg
    v.nativeForegroundColor = fg
    v.caretColor = color(t["cursor"] ?? t["accent"], fg)
    let ansi = (0..<16).compactMap { t["ansi\($0)"] }
    if ansi.count == 16 { v.installColors(ansi.map { termColor(color($0, fg)) }) }
    let size = CGFloat(state.font_size ?? 13)
    v.font = state.font.flatMap { NSFont(name: $0, size: size) }
      ?? NSFont(name: "SFMono-Regular", size: size)
      ?? .monospacedSystemFont(ofSize: size, weight: .regular)
  }

  /// A fresh terminal view per terminal: the old `hc attach` is stopped first.
  func attach(_ terminal: String, state: FloatState) {
    let hadFocus = termView.map { window.firstResponder === $0 } ?? false
    let headerHadFocus = window.firstResponder === header
    if let old = termView {
      old.processDelegate = nil
      old.terminate()
      old.removeFromSuperview()
    }
    let v = StrayTerminalView(frame: .zero)
    v.translatesAutoresizingMaskIntoConstraints = false
    v.processDelegate = self
    v.optionAsMetaKey = true
    // Its natural size (80×25 cells) must never resize the window: the window decides.
    for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
      v.setContentHuggingPriority(.init(1), for: axis)
      v.setContentCompressionResistancePriority(.init(1), for: axis)
    }
    style(v, state)
    window.contentView!.addSubview(v)
    NSLayoutConstraint.activate([
      v.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
      v.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 6),
      v.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -2),
      v.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor, constant: -4),
    ])
    window.contentView!.layoutSubtreeIfNeeded()
    if attached != terminal { retried = false }
    termView = v
    attached = terminal
    attachedAt = Date()

    var env = ProcessInfo.processInfo.environment
    env["TERM"] = "xterm-256color"
    env["COLORTERM"] = "truecolor"
    if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
    let hc = state.hc.flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil } ?? hcPath
    v.startProcess(executable: hc, args: ["attach", terminal], environment: env.map { "\($0)=\($1)" }, execName: "hc")
    // Keep the keyboard where it was: on the bar, ← / → can be pressed again and again.
    if headerHadFocus { window.makeFirstResponder(header) }
    else if hadFocus || window.isKeyWindow { window.makeFirstResponder(v) }
  }

  /// Watches state.json itself (the mod edits it in place, which a folder watch
  /// doesn't see) and the folder (for when it's created or replaced), plus a slow
  /// poll as a backstop.
  func watch() {
    watchFile()
    let fd = open(floatDir, O_EVTONLY)
    if fd >= 0 {
      let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
      src.setEventHandler { [weak self] in self?.watchFile(); self?.reload() }
      src.setCancelHandler { close(fd) }
      src.resume()
      watcher = src
    }
    Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {  // scheduled on the main run loop
        guard let self else { return }
        beat()
        self.reload()
        if let r = self.restingSince, Date().timeIntervalSince(r) > 30 * 60 { self.quit() }
      }
    }
  }

  func watchFile() {
    guard fileWatcher == nil else { return }
    let fd = open(statePath, O_EVTONLY)
    guard fd >= 0 else { return }
    let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .attrib, .delete, .rename], queue: .main)
    src.setEventHandler { [weak self] in
      guard let self else { return }
      if !src.data.intersection([.delete, .rename]).isEmpty {
        src.cancel()
        self.fileWatcher = nil
        self.watchFile()  // the file was replaced: follow the new one
      }
      self.reload()
    }
    src.setCancelHandler { close(fd) }
    src.resume()
    fileWatcher = src
  }

  func reload() {
    let date = (try? FileManager.default.attributesOfItem(atPath: statePath))?[.modificationDate] as? Date
    if date == nil { return quit() }
    guard date != lastStateDate else { return }
    // A half-written file fails to decode: try again shortly.
    guard let state = readState() else {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.reload() }
      return
    }
    lastStateDate = date
    if state != shown { apply(state) }
  }

  /// Nothing popped out: hide and let go of the terminal, but keep running.
  func rest() {
    picker.close()
    window.orderOut(nil)
    if let v = termView {
      v.processDelegate = nil
      v.terminate()
      v.removeFromSuperview()
    }
    termView = nil
    attached = nil
    shown = nil
    hiding = false
    if restingSince == nil { restingSince = Date() }
    if quitWhenPutBack { quit() }
  }

  func quit() {
    if quitting { return }
    quitting = true
    try? FileManager.default.removeItem(atPath: alivePath)
    saveFrame()
    UserDefaults.standard.synchronize()
    termView?.processDelegate = nil
    termView?.terminate()
    NSApp.terminate(nil)
  }

  // MARK: window / app

  /// Where and how big the window was last time (moved or resized), kept on screen.
  func restoreFrame() {
    let visible = NSScreen.screens.map(\.visibleFrame)
    if let s = UserDefaults.standard.string(forKey: frameKey) {
      let r = NSRectFromString(s)
      if r.width >= window.minSize.width, r.height >= window.minSize.height,
         visible.contains(where: { $0.intersects(r) }) {
        window.setFrame(r, display: true)
        frameRestored = true
        return
      }
    }
    if let screen = NSScreen.main?.visibleFrame {
      window.setFrame(NSRect(x: screen.maxX - 520 - 16, y: screen.minY + 16, width: 520, height: 360), display: true)
    }
    frameRestored = true
  }

  func saveFrame() {
    guard frameRestored, window.isVisible else { return }
    UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: frameKey)
  }

  func windowDidMove(_ notification: Notification) { saveFrame() }
  func windowDidResize(_ notification: Notification) { saveFrame() }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    popBackIn()
    return false
  }

  func windowDidBecomeKey(_ notification: Notification) { hint.isHidden = !header.focused }
  func windowDidUpdate(_ notification: Notification) {
    if hint.isHidden == header.focused { hint.isHidden = !header.focused }
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if quitting || attached == nil { return .terminateNow }
    quitWhenPutBack = true
    popBackIn()  // the mod answers with {"terminal": null}; then it quits for real
    return .terminateCancel
  }

  // MARK: LocalProcessTerminalViewDelegate

  func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
  func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
  func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
  func processTerminated(source: TerminalView, exitCode: Int32?) {
    // ctrl+\ detached, or the program ended: hand it back to Herdr. An attach that ends
    // within two seconds (e.g. a previous viewer still letting go) gets one more try first.
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.quitting, source === self.termView else { return }
      if !self.retried, Date().timeIntervalSince(self.attachedAt) < 2, let t = self.attached, let st = self.shown {
        self.retried = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
          guard let self, !self.quitting, self.attached == t else { return }
          self.attached = nil
          self.attach(t, state: st)
          self.retried = true  // attach() resets it for a new terminal; this is the same one
        }
        return
      }
      self.popBackIn()
    }
  }
}

MainActor.assumeIsolated {
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  let controller = FloatController()
  app.delegate = controller
  withExtendedLifetime(controller) { app.run() }
}
