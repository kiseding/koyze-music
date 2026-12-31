import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  // 首页内容高度以 test/home_content_height_test.dart 为准；底部 Dock 和悬浮播放器
  // 预留约 160px，低于这个高度首页就要滚动，
  // 所以它是默认窗口高度的硬下限。（实测方式见 test/home_content_height_test.dart。）
  private static let homeContentHeight: CGFloat = 977
  // 在内容下限之上再留出的呼吸余量。
  private static let breathingRoom: CGFloat = 76
  // 桌面端默认高度 = 首页内容下限 + 呼吸余量。按「刚好装下首页且不局促」定，
  // 而不是按屏幕高度的百分比——百分比在高分辨率屏上会开出一个几乎顶满整屏的窗口。
  private static let comfortableContentHeight: CGFloat =
    homeContentHeight + breathingRoom
  // 但小屏上不能顶满：最多占屏幕可用高度的这个比例，其余留给桌面。
  private static let maxVisibleFrameFraction: CGFloat = 0.85
  // 屏幕实在放不下时的保底高度；再矮就交给首页自身滚动。
  private static let minContentHeight: CGFloat = 560
  // 窗口可拖拽缩小的最小内容尺寸（逻辑点），防止侧栏、歌单表与底栏被压坏。
  private static let minWindowWidth: CGFloat = 900
  private static let minWindowHeight: CGFloat = 600
  // 标题栏 + 居中后上下留出的空隙。
  private static let verticalChrome: CGFloat = 80
  // PC 端默认窗口使用 4:3 横屏比例。
  private static let landscapeWidthPerHeight: CGFloat = 4.0 / 3.0

  private var desktopLyricWindow: MacDesktopLyricWindow?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.applyLandscapeDefaultSize()

    RegisterGeneratedPlugins(registry: flutterViewController)

    desktopLyricWindow = MacDesktopLyricWindow(
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )

    let windowChannel = FlutterMethodChannel(
      name: "koyze/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    windowChannel.setMethodCallHandler { call, result in
      guard call.method == "restartForPatch" else {
        result(FlutterMethodNotImplemented)
        return
      }
      // 默认打开会唤回当前窗口。确认启动了另一个进程后再退出。
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.createsNewApplicationInstance = true
      NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) {
        application, error in
        DispatchQueue.main.async {
          guard error == nil, let application = application,
                application.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            result(false)
            return
          }
          result(true)
          NSApp.terminate(nil)
        }
      }
    }

    super.awakeFromNib()
  }

  /// 默认高度按首页内容定（见上方常数），窗口放不下时再按屏幕可用高度收缩。
  /// setContentSize / contentMinSize 收的都是内容区尺寸，所以这里不需要补偿标题栏。
  private func applyLandscapeDefaultSize() {
    var height = MainFlutterWindow.comfortableContentHeight
    var minWidth = MainFlutterWindow.minWindowWidth
    var minHeight = MainFlutterWindow.minWindowHeight

    if let visibleFrame = (self.screen ?? NSScreen.main)?.visibleFrame {
      // 小屏显示器下防止最小尺寸超出屏幕可用区。
      minWidth = min(minWidth, visibleFrame.width)
      let maxHeight = visibleFrame.height - MainFlutterWindow.verticalChrome
      if maxHeight > 0 {
        minHeight = min(minHeight, maxHeight)
      }
      // 三重约束取最小：舒适高度 / 屏幕可用高度占比上限 / 实际能放下的高度。
      let proportional =
        (visibleFrame.height * MainFlutterWindow.maxVisibleFrameFraction).rounded()
      height = min(height, proportional)
      height = min(height, maxHeight)
      height = max(height, MainFlutterWindow.minContentHeight)
    }

    height = max(height, minHeight)
    let scaledWidth =
      (height * MainFlutterWindow.landscapeWidthPerHeight).rounded()
    let width = max(scaledWidth, minWidth)
    self.contentMinSize = NSSize(width: minWidth, height: minHeight)
    self.setContentSize(NSSize(width: width, height: height))
    self.center()
  }
}

/// macOS 原生悬浮桌面歌词窗：无边框透明非激活 NSPanel，支持跨桌面/全屏置顶、
/// 拖拽定位、滚轮调字号、悬停底板、锁定与关闭键、以及锁定鼠标穿透。
private final class MacDesktopLyricWindow {
  private static let channelName = "koyze/desktop_lyric"
  private static let defaultWidth: CGFloat = 760
  private static let defaultHeight: CGFloat = 118
  private static let minFontSize: CGFloat = 16
  private static let maxFontSize: CGFloat = 72

  private let channel: FlutterMethodChannel
  private var panel: NSPanel?
  private var lyricView: MacDesktopLyricView?
  private var fontSize: CGFloat = 28
  private var opacity: CGFloat = 0.92
  private var locked: Bool = false

  init(binaryMessenger: FlutterBinaryMessenger) {
    self.channel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: binaryMessenger
    )
    self.channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call: call, result: result)
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
    hideWindow()
  }

  private func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "show":
      ensureWindow()
      if let args = args {
        applyPosition(args)
      }
      lyricView?.needsDisplay = true
      panel?.orderFrontRegardless()
      result(nil)
    case "hide":
      hideWindow()
      result(nil)
    case "update":
      if let args = args {
        lyricView?.update(
          current: args["current"] as? String ?? "",
          next: args["next"] as? String ?? "",
          highlight: LyricHighlight(args)
        )
      }
      result(nil)
    case "setStyle":
      if let args = args {
        if let size = (args["fontSize"] as? NSNumber)?.doubleValue {
          fontSize = min(max(CGFloat(size), Self.minFontSize), Self.maxFontSize)
        }
        if let alpha = (args["opacity"] as? NSNumber)?.doubleValue {
          opacity = min(max(CGFloat(alpha), 0.2), 1.0)
        }
        if let isLocked = args["locked"] as? Bool {
          locked = isLocked
        }
        applyStyle()
      }
      result(nil)
    case "setPosition":
      if let args = args {
        applyPosition(args)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func ensureWindow() {
    if panel != nil { return }
    let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
      ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
    let originX = screenFrame.midX - Self.defaultWidth / 2
    let originY = screenFrame.minY + 64
    let frame = NSRect(
      x: originX,
      y: originY,
      width: Self.defaultWidth,
      height: Self.defaultHeight
    )

    let floatingPanel = NSPanel(
      contentRect: frame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    floatingPanel.level = .floating
    floatingPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    floatingPanel.isOpaque = false
    floatingPanel.backgroundColor = .clear
    floatingPanel.hasShadow = false
    floatingPanel.hidesOnDeactivate = false
    floatingPanel.isReleasedWhenClosed = false
    floatingPanel.ignoresMouseEvents = locked

    let view = MacDesktopLyricView(frame: NSRect(origin: .zero, size: frame.size))
    view.autoresizingMask = [.width, .height]
    view.onPositionChanged = { [weak self] in
      guard let self = self, let panel = self.panel else { return }
      self.resizePanel()
      // 旧版保存的是默认尺寸的左下角。用同一基准存中心，缩放和重开都不漂移。
      self.emit(event: "position", payload: [
        "x": Int((panel.frame.midX - Self.defaultWidth / 2).rounded()),
        "y": Int((panel.frame.midY - Self.defaultHeight / 2).rounded()),
      ])
    }
    view.onRequestLock = { [weak self] in
      self?.emit(event: "lock", payload: [:])
    }
    view.onFontSizeDelta = { [weak self] delta in
      guard let self = self else { return }
      let next = min(max(self.fontSize + delta, Self.minFontSize), Self.maxFontSize)
      if abs(next - self.fontSize) < 0.5 { return }
      self.fontSize = next
      self.applyStyle()
      self.emit(event: "style", payload: ["fontSize": Int(next.rounded())])
    }
    view.onRequestClose = { [weak self] in
      self?.hideWindow()
      self?.emit(event: "closed", payload: [:])
    }

    floatingPanel.contentView = view
    panel = floatingPanel
    lyricView = view
    view.wantsLayer = true
    applyStyle()
  }

  private func hideWindow() {
    panel?.orderOut(nil)
    panel?.close()
    panel = nil
    lyricView = nil
  }

  private func applyStyle() {
    panel?.ignoresMouseEvents = locked
    panel?.alphaValue = opacity
    resizePanel()
    lyricView?.fontSize = fontSize
    lyricView?.locked = locked
    lyricView?.needsDisplay = true
  }

  private func applyPosition(_ args: [String: Any]) {
    guard let x = args["x"] as? NSNumber, let y = args["y"] as? NSNumber else { return }
    let center = NSPoint(x: CGFloat(x.doubleValue) + Self.defaultWidth / 2,
                         y: CGFloat(y.doubleValue) + Self.defaultHeight / 2)
    guard NSScreen.screens.contains(where: { $0.frame.contains(center) }) else { return }
    resizePanel(around: center)
  }

  private func resizePanel(around anchor: NSPoint? = nil) {
    guard let panel = panel else { return }
    let center = anchor ?? NSPoint(x: panel.frame.midX, y: panel.frame.midY)
    let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? panel.screen ?? NSScreen.main
    guard let visible = screen?.visibleFrame else { return }
    let frame = Self.lyricFrame(fontSize: fontSize, center: center, visible: visible)
    if frame != panel.frame { panel.setFrame(frame, display: true) }
  }

  static func lyricFrame(fontSize: CGFloat, center: NSPoint, visible: NSRect) -> NSRect {
    let width = min(visible.width, 24 * fontSize + 88)
    let height = min(visible.height, 2 * ceil(fontSize * 1.15 + 14))
    return NSRect(
      x: min(visible.maxX - width, max(visible.minX, round(center.x - width / 2))),
      y: min(visible.maxY - height, max(visible.minY, round(center.y - height / 2))),
      width: width, height: height
    )
  }

  private func emit(event: String, payload: [String: Any]) {
    channel.invokeMethod("event", arguments: [
      "event": event,
      "payload": payload,
    ])
  }
}

private struct LyricHighlight {
  let start: Int
  let end: Int
  let fill: CGFloat

  init?(_ args: [String: Any]) {
    guard let start = args["wordStart"] as? Int, let end = args["wordEnd"] as? Int,
          let fill = args["fill"] as? Int else { return nil }
    self.start = start
    self.end = end
    self.fill = min(1, max(0, CGFloat(fill) / 1000))
  }
}

// 字形排版只随文本和字号变化。逐字刷新复用同一条 CTLine，避免字距抖动。
private struct LyricRun {
  private static let sweep: CGGradient = {
    let lit = NSColor(srgbRed: 0.35, green: 1, blue: 0.89, alpha: 1)
    return CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
      colors: [lit.cgColor, lit.withAlphaComponent(0).cgColor] as CFArray, locations: nil)!
  }()

  let line: CTLine
  let width: CGFloat
  let height: CGFloat
  let descent: CGFloat
  let size: CGFloat

  init(_ text: String, size: CGFloat, bold: Bool, maxWidth: CGFloat) {
    func makeLine(_ points: CGFloat, _ string: String) -> CTLine {
      CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
        .font: NSFont.systemFont(ofSize: points, weight: bold ? .bold : .semibold),
        NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
      ]))
    }
    var run = makeLine(size, text)
    let natural = CGFloat(CTLineGetTypographicBounds(run, nil, nil, nil))
    let fitted = min(size, max(13, floor(size * maxWidth / max(natural, 1))))
    if fitted < size { run = makeLine(fitted, text) }
    if CTLineGetTypographicBounds(run, nil, nil, nil) > maxWidth {
      run = CTLineCreateTruncatedLine(run, maxWidth, .end, makeLine(fitted, "…")) ?? run
    }
    var ascent: CGFloat = 0, below: CGFloat = 0
    width = CGFloat(CTLineGetTypographicBounds(run, &ascent, &below, nil))
    height = ceil(ascent + below)
    descent = below
    line = run
    self.size = fitted
  }

  func draw(_ context: CGContext, x: CGFloat, y: CGFloat, color: NSColor,
            highlight: LyricHighlight? = nil) {
    context.saveGState()
    defer { context.restoreGState() }
    context.translateBy(x: x - width / 2, y: y + descent)
    context.textMatrix = .identity
    context.setLineJoin(.round)
    context.setLineWidth(max(2, size * 0.095))
    context.setStrokeColor(NSColor(white: 0.04, alpha: 0.82).cgColor)
    context.setFillColor(color.cgColor)
    context.setShadow(offset: CGSize(width: 0, height: -1.5), blur: 4,
                      color: NSColor(white: 0, alpha: 0.85).cgColor)
    context.setTextDrawingMode(.fillStroke)
    context.textPosition = .zero
    CTLineDraw(line, context)
    // 再填一次保留笔画原有粗细，深色描边只留在字外。
    context.setShadow(offset: .zero, blur: 0, color: nil)
    context.setTextDrawingMode(.fill)
    context.textPosition = .zero
    CTLineDraw(line, context)
    guard let highlight = highlight, highlight.end > 0 else { return }
    let start = CTLineGetOffsetForStringIndex(line, highlight.start, nil)
    let end = CTLineGetOffsetForStringIndex(line, highlight.end, nil)
    let edge = start + (end - start) * highlight.fill
    let feather = min(9, abs(end - start) * 0.28) * sin(.pi * highlight.fill)
    let rtl = end < start
    context.textPosition = .zero
    context.setTextDrawingMode(.clip)
    CTLineDraw(line, context)
    let radius = max(0.1, feather) * (rtl ? -1 : 1)
    context.drawLinearGradient(Self.sweep, start: CGPoint(x: edge - radius, y: 0),
      end: CGPoint(x: edge + radius, y: 0),
      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
  }
}

private final class MacDesktopLyricView: NSView {
  var fontSize: CGFloat = 28 {
    didSet { if fontSize != oldValue { resetLayout() } }
  }
  private var primary: LyricRun?
  private var secondary: LyricRun?
  private var highlight: LyricHighlight?
  var locked: Bool = false {
    didSet {
      if locked {
        dragOffset = nil
        isHovered = false
      }
      lockButton.isHidden = locked || !isHovered
    }
  }
  var onPositionChanged: (() -> Void)?
  var onRequestLock: (() -> Void)?
  var onFontSizeDelta: ((CGFloat) -> Void)?
  var onRequestClose: (() -> Void)?

  private var currentText: String = ""
  private var nextText: String = ""
  private var isHovered = false {
    didSet { lockButton.isHidden = locked || !isHovered }
  }

  private lazy var lockButton: NSButton = {
    let button = NSButton(frame: NSRect(x: 6, y: bounds.maxY - 32, width: 26, height: 26))
    button.autoresizingMask = [.maxXMargin, .minYMargin]
    button.isBordered = false
    button.imagePosition = .imageOnly
    button.image = NSImage(systemSymbolName: "lock.open", accessibilityDescription: "锁定桌面歌词")
    button.contentTintColor = .white
    button.toolTip = "锁定桌面歌词，点击播放栏「词」旁的锁可解锁"
    button.target = self
    button.action = #selector(lockLyric)
    button.isHidden = true
    addSubview(button)
    return button
  }()

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    resetLayout()
  }
  private var trackingAreaRef: NSTrackingArea?
  private var dragOffset: NSPoint?

  private var closeButtonRect: NSRect {
    NSRect(x: bounds.maxX - 30, y: bounds.maxY - 30, width: 22, height: 22)
  }

  private func resetLayout() {
    primary = nil
    secondary = nil
    needsDisplay = true
  }

  func update(current: String, next: String, highlight: LyricHighlight?) {
    if currentText != current || nextText != next {
      if currentText != current && !currentText.isEmpty &&
          !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        let transition = CATransition()
        transition.type = .fade
        transition.duration = 0.16
        layer?.add(transition, forKey: "lyricLine")
      }
      currentText = current
      nextText = next
      resetLayout()
    }
    self.highlight = highlight
    needsDisplay = true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let existing = trackingAreaRef {
      removeTrackingArea(existing)
    }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingAreaRef = area
  }

  override func mouseEntered(with event: NSEvent) {
    guard !locked else { return }
    isHovered = true
    needsDisplay = true
  }

  override func mouseExited(with event: NSEvent) {
    isHovered = false
    needsDisplay = true
  }

  override func mouseDown(with event: NSEvent) {
    guard !locked else { return }
    let local = convert(event.locationInWindow, from: nil)
    if closeButtonRect.contains(local) {
      onRequestClose?()
      return
    }
    if let window = self.window {
      let screenPt = NSEvent.mouseLocation
      dragOffset = NSPoint(
        x: screenPt.x - window.frame.origin.x,
        y: screenPt.y - window.frame.origin.y
      )
    }
  }

  override func mouseDragged(with event: NSEvent) {
    guard !locked, let offset = dragOffset, let window = self.window else { return }
    let screenPt = NSEvent.mouseLocation
    let nextOrigin = NSPoint(x: screenPt.x - offset.x, y: screenPt.y - offset.y)
    window.setFrameOrigin(nextOrigin)
  }

  override func mouseUp(with event: NSEvent) {
    if dragOffset != nil { onPositionChanged?() }
    dragOffset = nil
  }

  override func scrollWheel(with event: NSEvent) {
    guard !locked else { return }
    if event.scrollingDeltaY > 0.5 {
      onFontSizeDelta?(2)
    } else if event.scrollingDeltaY < -0.5 {
      onFontSizeDelta?(-2)
    }
  }

  override func rightMouseDown(with event: NSEvent) {
    guard !locked else { return }
    let menu = NSMenu()
    let inc = NSMenuItem(title: "增大字号", action: #selector(increaseFont), keyEquivalent: "")
    inc.target = self
    let dec = NSMenuItem(title: "减小字号", action: #selector(decreaseFont), keyEquivalent: "")
    dec.target = self
    let close = NSMenuItem(title: "关闭桌面歌词", action: #selector(closeLyric), keyEquivalent: "")
    close.target = self
    menu.addItem(inc)
    menu.addItem(dec)
    menu.addItem(.separator())
    let lock = NSMenuItem(title: "锁定桌面歌词", action: #selector(lockLyric), keyEquivalent: "")
    lock.target = self
    menu.addItem(lock)
    menu.addItem(close)
    NSMenu.popUpContextMenu(menu, with: event, for: self)
  }

  @objc private func increaseFont() { onFontSizeDelta?(2) }
  @objc private func decreaseFont() { onFontSizeDelta?(-2) }
  @objc private func lockLyric() {
    if !locked { onRequestLock?() }
  }
  @objc private func closeLyric() { onRequestClose?() }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    context.clear(bounds)

    if isHovered && !locked {
      let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 16, yRadius: 16)
      NSColor(calibratedWhite: 0.08, alpha: 0.52).setFill()
      pill.fill()
      NSColor(calibratedWhite: 1.0, alpha: 0.16).setStroke()
      pill.lineWidth = 1.0
      pill.stroke()

      // 悬停右上角关闭圆钮
      let closePath = NSBezierPath(ovalIn: closeButtonRect)
      NSColor(calibratedWhite: 1.0, alpha: 0.16).setFill()
      closePath.fill()
      NSBezierPath(ovalIn: lockButton.frame.insetBy(dx: 2, dy: 2)).fill()
      let xAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
        .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.92),
      ]
      let xStr = NSAttributedString(string: "✕", attributes: xAttrs)
      let xSize = xStr.size()
      xStr.draw(at: NSPoint(
        x: closeButtonRect.midX - xSize.width / 2,
        y: closeButtonRect.midY - xSize.height / 2
      ))
    }

    let width = max(40, bounds.width - 68)
    if primary == nil {
      primary = LyricRun(currentText.isEmpty ? "Koyze" : currentText,
                         size: fontSize, bold: true, maxWidth: width)
      if !nextText.isEmpty {
        secondary = LyricRun(nextText, size: max(13, round((primary?.size ?? fontSize) * 0.68)),
                             bold: false, maxWidth: width)
      }
    }
    guard let primary = primary else { return }
    let gap = max(5, round(fontSize * 0.17))
    let previewHeight = secondary.map { $0.height + gap } ?? 0
    let bottom = round((bounds.height - primary.height - previewHeight) / 2)
    primary.draw(context, x: bounds.midX, y: bottom + previewHeight,
                 color: .white, highlight: highlight)
    secondary?.draw(context, x: bounds.midX, y: bottom,
                    color: NSColor(white: 0.92, alpha: 0.88))
  }
}
