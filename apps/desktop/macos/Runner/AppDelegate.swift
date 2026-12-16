import Cocoa
import FlutterMacOS
import ServiceManagement

@main
class AppDelegate: FlutterAppDelegate {
  var lifecycle: FlutterMethodChannel?
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let channel = lifecycle else { return .terminateNow }
    channel.invokeMethod("quit", arguments: nil) { result in
      if let result, FlutterMethodNotImplemented.isEqual(result) { exit(0) }
    }
    return .terminateCancel
  }
  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}
