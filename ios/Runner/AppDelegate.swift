import Darwin
import Flutter
import Network
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var ble: LeafBle?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let radio = engineBridge.pluginRegistry.registrar(forPlugin: "LeafBle") {
      ble = LeafBle(messenger: radio.messenger())
    }
    let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LeafGlass")
    registrar?.register(LeafGlassFactory(), withId: "leaflink/glass")
    if let share = engineBridge.pluginRegistry.registrar(forPlugin: "LeafShare") {
      FlutterMethodChannel(name: "leaflink/share", binaryMessenger: share.messenger())
        .setMethodCallHandler { call, result in
          guard call.method == "file" else {
            result(FlutterMethodNotImplemented)
            return
          }
          guard let path = call.arguments as? String, let file = LeafShare.report(path) else {
            result(FlutterError(code: "invalid_file", message: "Файл недоступен", details: nil))
            return
          }
          guard let host = share.viewController, let view = host.viewIfLoaded,
            view.window?.windowScene?.activationState == .foregroundActive,
            host.presentedViewController == nil, !host.isBeingDismissed
          else {
            result(FlutterError(code: "unavailable", message: "Окно недоступно", details: nil))
            return
          }
          let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
          if let popover = sheet.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
          }
          sheet.completionWithItemsHandler = { _, _, _, error in
            if error == nil {
              result(nil)
            } else {
              result(FlutterError(code: "share_failed", message: "Не удалось передать файл", details: nil))
            }
          }
          host.present(sheet, animated: true)
        }
    }
    if let display = engineBridge.pluginRegistry.registrar(forPlugin: "LeafDisplay") {
      FlutterMethodChannel(name: "leaflink/display", binaryMessenger: display.messenger())
        .setMethodCallHandler { call, result in
          guard call.method == "keepAwake", let awake = call.arguments as? Bool else {
            result(FlutterMethodNotImplemented)
            return
          }
          UIApplication.shared.isIdleTimerDisabled = awake
          result(nil)
        }
    }
    if let wifi = engineBridge.pluginRegistry.registrar(forPlugin: "LeafWiFi") {
      FlutterMethodChannel(name: "leaflink/wifi", binaryMessenger: wifi.messenger())
        .setMethodCallHandler { call, result in
          guard call.method == "localAddress" else {
            result(FlutterMethodNotImplemented)
            return
          }
          guard let host = call.arguments as? String else {
            result(nil)
            return
          }
          LeafWiFiLookup().start(host, result: result)
        }
    }
  }
}

private enum LeafShare {
  static func report(_ path: String) -> URL? {
    let files = FileManager.default
    guard path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return nil }
    let file = URL(fileURLWithPath: path)
    let name = file.lastPathComponent
    guard name.range(of: #"^LeafLink-[^/\\\p{Cc}]+\.(html|csv)\z"#, options: .regularExpression) != nil
    else { return nil }
    // Resolve only the trusted roots before appending the export directory.
    // A symlink replacing that directory or a report must not expand the scope.
    let resolved = file.resolvingSymlinksInPath()
    let roots = files.urls(for: .cachesDirectory, in: .userDomainMask) + [files.temporaryDirectory]
    guard roots.contains(where: {
      $0.resolvingSymlinksInPath().appendingPathComponent("leaflink-share")
        .appendingPathComponent(name).path == resolved.path
    }), files.isReadableFile(atPath: resolved.path),
      (try? resolved.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    else { return nil }
    return resolved
  }
}

// Query Wi-Fi specifically, even when iOS sends internet traffic over cellular.
// The Wi-Fi interface is usually en0, but its BSD name is not guaranteed.
private final class LeafWiFiLookup {
  private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
  private var pending: FlutterResult?

  func start(_ host: String, result: @escaping FlutterResult) {
    var ip = in_addr()
    guard inet_pton(AF_INET, host, &ip) == 1 else {
      result(nil)
      return
    }
    let target = UInt32(bigEndian: ip.s_addr)
    guard Self.isUnicast(target), Self.dotted(target) == host else {
      result(nil)
      return
    }
    pending = result
    monitor.pathUpdateHandler = { [weak self] path in
      let names = Set(path.availableInterfaces.filter { $0.type == .wifi }.map(\.name))
      self?.finish(Self.localAddress(target, on: names))
    }
    monitor.start(queue: .main)
    // Keep this one-shot lookup alive until the first update or the deadline.
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.finish(nil) }
  }

  private func finish(_ address: String?) {
    guard let result = pending else { return }
    pending = nil
    monitor.cancel()
    result(address)
  }

  private static func localAddress(_ target: UInt32, on names: Set<String>) -> String? {
    var first: UnsafeMutablePointer<ifaddrs>?
    guard !names.isEmpty, getifaddrs(&first) == 0, let head = first else { return nil }
    defer { freeifaddrs(head) }
    let active = UInt32(IFF_UP | IFF_RUNNING)
    var bestMask: UInt32 = 0
    var best: String?
    var next: UnsafeMutablePointer<ifaddrs>? = head
    while let current = next {
      let info = current.pointee
      next = info.ifa_next
      guard let addr = info.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
      let source = ipv4(addr)
      if source == target { return nil }
      guard (info.ifa_flags & active) == active, names.contains(String(cString: info.ifa_name)),
        isUnicast(source), let netmask = info.ifa_netmask
      else { continue }
      let mask = ipv4(netmask)
      let hosts = ~mask
      // Require a contiguous mask, two usable hosts, and a shared subnet.
      guard mask > bestMask, hosts >= 3, (hosts & (hosts &+ 1)) == 0,
        (source & mask) == (target & mask),
        (target & hosts) != 0, (target & hosts) != hosts,
        (source & hosts) != 0, (source & hosts) != hosts
      else { continue }
      bestMask = mask
      best = dotted(source)
    }
    return best
  }

  private static func ipv4(_ address: UnsafeMutablePointer<sockaddr>) -> UInt32 {
    address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
      UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
    }
  }

  private static func isUnicast(_ ip: UInt32) -> Bool {
    let first = ip >> 24
    return first > 0 && first != 127 && first < 224
  }

  private static func dotted(_ ip: UInt32) -> String {
    [24, 16, 8, 0].map { String((ip >> $0) & 255) }.joined(separator: ".")
  }
}

// Only the material is native. Navigation, gestures and accessibility
// belong to a single Flutter widget shared with Android.
private final class LeafGlassFactory: NSObject, FlutterPlatformViewFactory {
  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    LeafGlass(frame: frame)
  }
}

private final class LegacyCapsule: UIVisualEffectView {
  override func layoutSubviews() {
    super.layoutSubviews()
    layer.cornerRadius = bounds.height / 2
  }
}

private final class LeafGlass: NSObject, FlutterPlatformView {
  private let surface: UIVisualEffectView

  init(frame: CGRect) {
    if #available(iOS 26.0, *) {
      let material = UIGlassEffect(style: .regular)
      surface = UIVisualEffectView(effect: material)
      surface.cornerConfiguration = .capsule()
    } else {
      surface = LegacyCapsule(effect: UIBlurEffect(style: .systemThinMaterialLight))
      surface.layer.cornerRadius = frame.height / 2
      surface.clipsToBounds = true
    }
    super.init()
    surface.frame = frame
    surface.overrideUserInterfaceStyle = .light
    surface.isUserInteractionEnabled = false
    surface.accessibilityElementsHidden = true
  }

  func view() -> UIView { surface }
}
