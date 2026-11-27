// Herdr Stray: one always-on-top window showing a single Herdr terminal.
//
// Driven by the Herdr "stray" mod through two files in
// ~/.config/herdr-app/mods/stray/.float/:
//   state.json  written by the mod: which terminal to show, its label, theme.
//               {"terminal": null} means "nothing popped out": the app quits.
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

/// One pane in the menu: click the row to show it, click the star to (un)star it
/// without closing the menu.
final class PaneRow: NSView {
  let terminal: String
  let onPick: (String) -> Void
  private let text = NSTextField(labelWithString: "")
  private let star = NSButton(frame: .zero)
  private let dot = NSView()
  private var hovered = false { didSet { needsDisplay = true; text.textColor = hovered ? .selectedMenuItemTextColor : .labelColor } }

  init(terminal: String, label: String, current: Bool, isStarred: Bool, indent: CGFloat, status: NSColor?, width: CGFloat,
       onPick: @escaping (String) -> Void) {
    self.terminal = terminal
    self.onPick = onPick
    super.init(frame: NSRect(x: 0, y: 0, width: width, height: 24))
    dot.wantsLayer = true
    dot.layer?.cornerRadius = 3
    dot.layer?.backgroundColor = (status ?? .tertiaryLabelColor).cgColor
    dot.frame = NSRect(x: 14 + indent, y: 9, width: 6, height: 6)
    addSubview(dot)
    text.stringValue = label
    text.font = current ? .systemFont(ofSize: 13, weight: .semibold) : .systemFont(ofSize: 13)
    text.lineBreakMode = .byTruncatingTail
    text.frame = NSRect(x: 26 + indent, y: 3, width: width - 26 - indent - 34, height: 17)
    addSubview(text)
    star.isBordered = false
    star.bezelStyle = .inline
    star.target = self
    star.action = #selector(flipStar)
    star.toolTip = "Star: keep at the top"
    star.frame = NSRect(x: width - 30, y: 2, width: 22, height: 20)
    setStar(isStarred)
    addSubview(star)
  }
  required init?(coder: NSCoder) { fatalError() }

  private func setStar(_ on: Bool) {
    star.attributedTitle = NSAttributedString(string: on ? "★" : "☆",
      attributes: [.foregroundColor: on ? NSColor.systemYellow : NSColor.tertiaryLabelColor, .font: NSFont.systemFont(ofSize: 13)])
  }
  @objc private func flipStar() { setStar(toggleStar(terminal)) }

  override func updateTrackingAreas() {
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
  }
  override func mouseEntered(with event: NSEvent) { hovered = true }
  override func mouseExited(with event: NSEvent) { hovered = false }
  override func mouseUp(with event: NSEvent) {
    if star.frame.contains(convert(event.locationInWindow, from: nil)) { return }
    enclosingMenuItem?.menu?.cancelTracking()
    onPick(terminal)
  }
  override func draw(_ dirtyRect: NSRect) {
    guard hovered else { return }
    NSColor.selectedContentBackgroundColor.setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 4, yRadius: 4).fill()
  }
}

// MARK: - App

final class FloatController: NSObject, NSApplicationDelegate, NSWindowDelegate, LocalProcessTerminalViewDelegate {
  var window: NSWindow!
  let header = HeaderView()
  let dot = NSView()
  var titleButton: HeaderButton!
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
  let frameKey = "windowFrame"

  func applicationDidFinishLaunching(_ note: Notification) {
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

  /// Hides the window at once, then asks the mod to put the pane back; the mod
  /// answers with {"terminal": null}, which quits. If it doesn't answer (Herdr not
  /// running), the window comes back so the pane isn't hidden away.
  /// The pane menu under the title: starred panes first, then each space and its panes.
  func openPaneMenu() {
    guard let state = shown, let places = state.places, !places.isEmpty else { return }
    let t = state.theme ?? [:]
    let stars = starred()
    let current = state.terminal
    let pick: (String) -> Void = { terminal in if terminal != current { sendCommand("show", terminal: terminal) } }
    let font = NSFont.systemFont(ofSize: 13)
    func textWidth(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width }
    let allLabels = places.flatMap { pl in pl.panes.map { "\(pl.space) : \($0.label)" } }
    let width = min(460, max(260, (allLabels.map(textWidth).max() ?? 0) + 26 + 16 + 40))
    func row(_ p: PaneRef, label: String, indent: CGFloat) -> NSMenuItem {
      let item = NSMenuItem()
      item.view = PaneRow(terminal: p.terminal, label: label, current: p.terminal == current, isStarred: stars.contains(p.terminal),
                          indent: indent, status: p.status.flatMap { t[$0] }.map { color($0, .tertiaryLabelColor) }, width: width, onPick: pick)
      return item
    }
    func heading(_ title: String) -> NSMenuItem {
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      item.isEnabled = false
      return item
    }
    let menu = NSMenu()
    menu.autoenablesItems = false
    let starredPanes = stars.compactMap { s in places.lazy.compactMap { pl in pl.panes.first { $0.terminal == s }.map { (pl, $0) } }.first }
    if !starredPanes.isEmpty {
      menu.addItem(heading("Starred"))
      for (pl, p) in starredPanes { menu.addItem(row(p, label: "\(pl.space) : \(p.label)", indent: 0)) }
      menu.addItem(.separator())
    }
    for (i, pl) in places.enumerated() {
      if i > 0 { menu.addItem(.separator()) }
      menu.addItem(heading(pl.space))
      for p in pl.panes { menu.addItem(row(p, label: p.label, indent: 10)) }
    }
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: titleButton.bounds.height + 4), in: titleButton)
  }

  @objc func popBackIn() {
    window.orderOut(nil)
    sendCommand("in")
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
      guard let self, !self.quitting, readState()?.terminal != nil else { return }
      self.window.orderFrontRegardless()
    }
  }

  // MARK: state

  func apply(_ state: FloatState) {
    guard let terminal = state.terminal else { return quit() }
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
    // "demo : bash · herdr-stray ⌄": click it for the pane menu.
    let title = NSMutableAttributedString()
    if let sp = state.space, !sp.isEmpty {
      title.append(NSAttributedString(string: sp + " : ", attributes: [.foregroundColor: muted, .font: titleButton.font!]))
    }
    title.append(NSAttributedString(string: (state.title ?? terminal) + " ", attributes: [.foregroundColor: fg, .font: titleButton.font!]))
    title.append(NSAttributedString(string: "⌄", attributes: [.foregroundColor: muted, .font: NSFont.systemFont(ofSize: 11)]))
    titleButton.attributedTitle = title
    if let p = state.pos, let c = state.count, c > 1 { posLabel.stringValue = "\(p)/\(c)" } else { posLabel.stringValue = "" }
    posLabel.textColor = dim
    hint.textColor = accent
    hint.isHidden = !header.focused
    dot.layer?.backgroundColor = color(state.status.flatMap { t[$0] }, dim).cgColor
    for b in [prevButton!, nextButton!] { b.contentTintColor = muted; b.attributedTitle = NSAttributedString(string: b.title, attributes: [.foregroundColor: muted, .font: b.font!]) }
    backButton.layer?.backgroundColor = raised.cgColor
    backButton.attributedTitle = NSAttributedString(string: "put back", attributes: [.foregroundColor: fg, .font: backButton.font!])
    window.title = state.title ?? terminal

    if attached != terminal { attach(terminal, state: state) }
    else if let v = termView { style(v, state) }
    shown = state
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
      MainActor.assumeIsolated { self?.reload() }  // scheduled on the main run loop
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

  func quit() {
    if quitting { return }
    quitting = true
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
    if quitting { return .terminateNow }
    popBackIn()  // the mod answers with {"terminal": null}, which quits for real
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
