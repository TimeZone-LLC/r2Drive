import Cocoa
import ServiceManagement
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let messenger = flutterViewController.engine.binaryMessenger
    (NSApp.delegate as? AppDelegate)?.lifecycle = FlutterMethodChannel(name: "r2drive/lifecycle", binaryMessenger: messenger)
    FlutterMethodChannel(name: "launch_at_startup", binaryMessenger: messenger).setMethodCallHandler { call, result in
      guard #available(macOS 13.0, *) else { result(false); return }
      do {
        let service = SMAppService.mainApp
        if call.method == "launchAtStartupSetEnabled",
           let args = call.arguments as? [String: Bool] {
          if args["setEnabledValue"] == true { try service.register() }
          else { try service.unregister() }
          result(nil)
        } else { result(service.status == .enabled) }
      } catch { result(FlutterError(code: "login", message: error.localizedDescription, details: nil)) }
    }
    super.awakeFromNib()
  }
}
