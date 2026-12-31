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
/// 拖拽定位、滚轮调字号、悬停底板与关闭键、以及锁定鼠标穿透。
private final class MacDesktopLyricWindow {
  private static let channelName = "koyze/desktop_lyric"
  private static let defaultWidth: CGFloat = 760
  private static let defaultHeight: CGFloat = 118
  private static let minFontSize: CGFloat = 16
  private static let maxFontSize: CGFloat = 72

  private let channel: FlutterMethodChannel
  private var panel: NSPanel?
  private var lyricView: MacDesktopLyricView?
  private var currentText: String = ""
  private var nextText: String = ""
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
        currentText = (args["current"] as? String) ?? ""
        nextText = (args["next"] as? String) ?? ""
        lyricView?.update(current: currentText, next: nextText)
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
    view.onPositionChanged = { [weak self] origin in
      self?.emit(event: "position", payload: [
        "x": Int(origin.x.rounded()),
        "y": Int(origin.y.rounded()),
      ])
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
    view.update(current: currentText, next: nextText)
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
    lyricView?.fontSize = fontSize
    lyricView?.locked = locked
    lyricView?.needsDisplay = true
  }

  private func applyPosition(_ args: [String: Any]) {
    guard let panel = panel else { return }
    guard
      let x = (args["x"] as? NSNumber)?.doubleValue,
      let y = (args["y"] as? NSNumber)?.doubleValue
    else { return }
    var origin = NSPoint(x: CGFloat(x), y: CGFloat(y))
    let screens = NSScreen.screens
    if !screens.isEmpty {
      let targetRect = NSRect(origin: origin, size: panel.frame.size)
      let visible = screens.contains { $0.visibleFrame.intersects(targetRect) }
      if !visible, let primary = (NSScreen.main ?? screens.first)?.visibleFrame {
        origin = NSPoint(
          x: primary.midX - panel.frame.width / 2,
          y: primary.minY + 64
        )
      }
    }
    panel.setFrameOrigin(origin)
  }

  private func emit(event: String, payload: [String: Any]) {
    channel.invokeMethod("event", arguments: [
      "event": event,
      "payload": payload,
    ])
  }
}

private final class MacDesktopLyricView: NSView {
  var fontSize: CGFloat = 28
  var locked: Bool = false {
    didSet {
      if locked {
        isHovered = false
      }
    }
  }
  var onPositionChanged: ((NSPoint) -> Void)?
  var onFontSizeDelta: ((CGFloat) -> Void)?
  var onRequestClose: (() -> Void)?

  private var currentText: String = ""
  private var nextText: String = ""
  private var isHovered: Bool = false
  private var trackingAreaRef: NSTrackingArea?
  private var dragOffset: NSPoint?

  private var closeButtonRect: NSRect {
    NSRect(x: bounds.maxX - 30, y: bounds.maxY - 30, width: 22, height: 22)
  }

  func update(current: String, next: String) {
    if currentText == current && nextText == next { return }
    currentText = current
    nextText = next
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
    if dragOffset != nil, let origin = window?.frame.origin {
      onPositionChanged?(origin)
    }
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
    menu.addItem(close)
    NSMenu.popUpContextMenu(menu, with: event, for: self)
  }

  @objc private func increaseFont() { onFontSizeDelta?(2) }
  @objc private func decreaseFont() { onFontSizeDelta?(-2) }
  @objc private func closeLyric() { onRequestClose?() }

  override func draw(_ dirtyRect: NSRect) {
    NSColor.clear.set()
    bounds.fill()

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

    let primaryText = currentText.isEmpty ? "Koyze" : currentText
    let secondaryText = nextText

    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    paragraph.lineBreakMode = .byTruncatingTail

    let shadow = NSShadow()
    shadow.shadowColor = NSColor(calibratedWhite: 0.0, alpha: 0.85)
    shadow.shadowOffset = NSSize(width: 0, height: -1.5)
    shadow.shadowBlurRadius = 5.0

    let primaryFont = NSFont.systemFont(ofSize: fontSize, weight: .bold)
    let secondarySize = max(13, (fontSize * 0.60).rounded())
    let secondaryFont = NSFont.systemFont(ofSize: secondarySize, weight: .medium)

    let primaryAttrs: [NSAttributedString.Key: Any] = [
      .font: primaryFont,
      .foregroundColor: NSColor.white,
      .paragraphStyle: paragraph,
      .shadow: shadow,
    ]
    let secondaryAttrs: [NSAttributedString.Key: Any] = [
      .font: secondaryFont,
      .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.72),
      .paragraphStyle: paragraph,
      .shadow: shadow,
    ]

    let horizontalPad: CGFloat = 34
    let drawWidth = max(40, bounds.width - horizontalPad * 2)
    let primaryStr = NSAttributedString(string: primaryText, attributes: primaryAttrs)
    let primaryHeight = min(primaryStr.size().height + 4, bounds.height * 0.62)

    if secondaryText.isEmpty {
      let y = (bounds.height - primaryHeight) / 2
      primaryStr.draw(in: NSRect(x: horizontalPad, y: y, width: drawWidth, height: primaryHeight))
    } else {
      let secondaryStr = NSAttributedString(string: secondaryText, attributes: secondaryAttrs)
      let secondaryHeight = min(secondaryStr.size().height + 4, bounds.height * 0.36)
      let gap: CGFloat = 4
      let totalHeight = primaryHeight + gap + secondaryHeight
      let bottomY = (bounds.height - totalHeight) / 2
      secondaryStr.draw(in: NSRect(
        x: horizontalPad,
        y: bottomY,
        width: drawWidth,
        height: secondaryHeight
      ))
      primaryStr.draw(in: NSRect(
        x: horizontalPad,
        y: bottomY + secondaryHeight + gap,
        width: drawWidth,
        height: primaryHeight
      ))
    }
  }
}
