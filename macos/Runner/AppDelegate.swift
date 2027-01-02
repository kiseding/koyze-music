import Cocoa
import UniformTypeIdentifiers
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private static var media: FlutterMethodChannel?
  private static var mediaState: [String: Any] = [:]

  static func bindMedia(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "koyze/desktop_media", binaryMessenger: messenger)
    media = channel
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "initialize", "clear": mediaState = [:]
      case "update": mediaState = call.arguments as? [String: Any] ?? [:]
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }
  }

  override func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
    let state = Self.mediaState
    let playing = state["playing"] as? Bool == true
    let chinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
    let menu = NSMenu()
    menu.autoenablesItems = false
    func add(_ command: String, _ label: String, _ symbol: String, _ enabled: Bool) {
      let item = menu.addItem(withTitle: label, action: #selector(dockAction(_:)),
                              keyEquivalent: "")
      item.target = self
      item.representedObject = command
      item.isEnabled = enabled
      if #available(macOS 11.0, *) {
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
      }
    }
    add("previous", chinese ? "上一首" : "Previous", "backward.end.fill",
        state["canGoPrevious"] as? Bool == true)
    add("playPause", playing ? (chinese ? "暂停" : "Pause") : (chinese ? "播放" : "Play"),
        playing ? "pause.fill" : "play.fill", !state.isEmpty)
    add("next", chinese ? "下一首" : "Next", "forward.end.fill",
        state["canGoNext"] as? Bool == true)
    return menu
  }

  @objc private func dockAction(_ sender: NSMenuItem) {
    guard let command = sender.representedObject as? String else { return }
    Self.media?.invokeMethod(command, arguments: nil)
  }

  private static var files: FlutterMethodChannel?
  private static var filesReady = false
  private static var pending: [String] = []

  static func bindFiles(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "koyze/audio_files", binaryMessenger: messenger)
    files = channel
    filesReady = false
    channel.setMethodCallHandler { call, result in
      if call.method == "takePending" {
        filesReady = true
        let queued = pending
        pending.removeAll()
        result(queued)
        return
      }
      guard call.method == "associate", let ext = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard #available(macOS 12.0, *), let type = UTType(filenameExtension: ext) else {
        result(FlutterError(code: "unsupported", message: nil, details: nil))
        return
      }
      NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { error in
        DispatchQueue.main.async {
          if let error = error {
            result(FlutterError(code: "association", message: error.localizedDescription, details: nil))
          } else {
            result(nil)
          }
        }
      }
    }
  }

  override func application(_ sender: NSApplication, openFiles filenames: [String]) {
    if Self.filesReady, let channel = Self.files {
      channel.invokeMethod("open", arguments: filenames) { response in
        if (response as AnyObject?) === FlutterMethodNotImplemented {
          Self.pending.append(contentsOf: filenames)
        }
      }
    } else {
      Self.pending.append(contentsOf: filenames)
    }
    sender.reply(toOpenOrPrint: .success)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
