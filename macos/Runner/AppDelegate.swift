import Cocoa
import UniformTypeIdentifiers
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private static var files: FlutterMethodChannel?
  private static var pending: [String] = []

  static func bindFiles(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "koyze/audio_files", binaryMessenger: messenger)
    files = channel
    channel.setMethodCallHandler { call, result in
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
    if !pending.isEmpty {
      channel.invokeMethod("open", arguments: pending)
      pending.removeAll()
    }
  }

  override func application(_ sender: NSApplication, openFiles filenames: [String]) {
    if let channel = Self.files {
      channel.invokeMethod("open", arguments: filenames)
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
