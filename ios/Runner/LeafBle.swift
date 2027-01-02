import CoreBluetooth
import Flutter
import Foundation

// Flutter's default task queue and all CoreBluetooth callbacks run on main.
final class LeafBle: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
  private struct UART {
    let service: CBUUID
    let receive: CBUUID
    let send: CBUUID

    init(_ service: String, _ receive: String, _ send: String? = nil) {
      self.service = CBUUID(string: service)
      self.receive = CBUUID(string: receive)
      self.send = CBUUID(string: send ?? receive)
    }
  }

  // Never pick arbitrary writable characteristics from a nearby peripheral.
  private static let profiles = [
    UART("FFF0", "FFF1", "FFF2"),
    UART("FFE0", "FFE1", "FFE2"),
    UART("FFE0", "FFE1"),
    UART("18F0", "2AF0", "2AF1"),
    UART("E7810A71-73AE-499D-8C15-FAA9AEF0C3F2", "BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F"),
    UART("6E400001-B5A3-F393-E0A9-E50E24DCCA9E",
         "6E400003-B5A3-F393-E0A9-E50E24DCCA9E", "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"),
  ]

  private let channel: FlutterMethodChannel
  private var central: CBCentralManager?
  private var nearby: [UUID: CBPeripheral] = [:]
  private var names: [UUID: String] = [:]
  private var strengths: [UUID: Int] = [:]
  private var device: CBPeripheral?
  private var services: [CBService] = []
  private var receive: CBCharacteristic?
  private var send: CBCharacteristic?
  private var connected = false

  // One outstanding operation. A scan, connect or write always completes
  // exactly once, including cancellation during the iOS permission prompt.
  private var pending: FlutterResult?
  private var target: UUID?
  private var includeUnnamed = false
  private var waitingForPower = false
  private var buffered: Data?
  private var timer: DispatchWorkItem?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "leaflink/ble", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, reply in
      guard let self = self else { reply(FlutterMethodNotImplemented); return }
      self.handle(call, reply)
    }
  }

  private func handle(_ call: FlutterMethodCall, _ reply: @escaping FlutterResult) {
    switch call.method {
    case "scan", "connect":
      var selected: UUID?
      if call.method == "connect" {
        let id = (call.arguments as? String) ?? (call.arguments as? [String: String])?["id"]
        guard let id = id, let uuid = UUID(uuidString: id) else {
          reply(FlutterError(code: "notFound", message: "Выберите адаптер из списка.", details: nil))
          return
        }
        selected = uuid
      }
      close()
      target = selected
      includeUnnamed = call.method == "scan" &&
        (call.arguments as? [String: Any])?["includeUnnamed"] as? Bool == true
      pending = reply
      waitingForPower = true
      deadline(20)
      // Construct lazily so Wi-Fi users never see a Bluetooth prompt.
      if let manager = central {
        centralManagerDidUpdateState(manager)
      } else {
        central = CBCentralManager(delegate: self, queue: .main,
          options: [CBCentralManagerOptionShowPowerAlertKey: false])
      }
    case "write":
      guard connected, let peripheral = device, peripheral.state == .connected,
            let output = send else {
        reply(FlutterError(code: "disconnected", message: "Адаптер отключён.", details: nil))
        return
      }
      guard pending == nil, let data = (call.arguments as? FlutterStandardTypedData)?.data,
            (1...20).contains(data.count) else {
        reply(FlutterError(code: "unsupported", message: "Ожидается одна команда до 20 байт.", details: nil))
        return
      }
      pending = reply
      deadline(4)
      if output.properties.contains(.write) {
        peripheral.writeValue(data, for: output, type: .withResponse)
      } else {
        buffered = data
        flush(peripheral)
      }
    case "close":
      close()
      reply(nil)
    default:
      reply(FlutterMethodNotImplemented)
    }
  }

  private func flush(_ peripheral: CBPeripheral) {
    guard peripheral === device, let data = buffered, let output = send,
          peripheral.canSendWriteWithoutResponse else { return }
    peripheral.writeValue(data, for: output, type: .withoutResponse)
    complete(nil)
  }

  private func deadline(_ seconds: Double, scan: Bool = false) {
    timer?.cancel()
    let item = DispatchWorkItem { [weak self] in
      guard let self = self else { return }
      if scan {
        self.central?.stopScan()
        let list: [[String: Any]] = self.strengths.sorted { $0.value > $1.value }.map {
          ["id": $0.key.uuidString, "name": self.names[$0.key] ?? "", "rssi": $0.value]
        }
        self.complete(list)
      } else {
        self.fail("timeout", "Время ожидания Bluetooth истекло.")
      }
    }
    timer = item
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
  }

  private func complete(_ value: Any?) {
    timer?.cancel()
    timer = nil
    buffered = nil
    waitingForPower = false
    target = nil
    includeUnnamed = false
    let reply = pending
    pending = nil
    reply?(value)
  }

  private func close(_ code: String = "disconnected", _ message: String = "Подключение закрыто.") {
    if central?.isScanning == true { central?.stopScan() }
    if let peripheral = device {
      peripheral.delegate = nil
      if central?.state == .poweredOn { central?.cancelPeripheralConnection(peripheral) }
      // A late disconnect must not cancel a new connection to the same UUID.
      central?.delegate = nil
      central = nil
      nearby.removeAll()
    }
    device = nil
    receive = nil
    send = nil
    services.removeAll()
    connected = false
    complete(FlutterError(code: code, message: message, details: nil))
  }

  private func fail(_ code: String, _ message: String) {
    let notify = connected
    close(code, message)
    if notify { channel.invokeMethod("disconnected", arguments: message) }
  }

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    guard central === self.central else { return }
    switch central.state {
    case .poweredOn:
      guard waitingForPower else { return }
      waitingForPower = false
      if let id = target {
        guard let peripheral = nearby[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else {
          fail("notFound", "Повторите поиск Bluetooth-адаптера.")
          return
        }
        device = peripheral
        peripheral.delegate = self
        deadline(12)
        central.connect(peripheral, options: nil)
      } else {
        nearby.removeAll()
        names.removeAll()
        strengths.removeAll()
        central.scanForPeripherals(withServices: nil, options: nil)
        deadline(4, scan: true)
      }
    case .unknown, .resetting:
      if !waitingForPower { fail("disconnected", "Bluetooth перезапускается.") }
    case .poweredOff:
      fail("off", "Включите Bluetooth в настройках iPhone.")
    case .unauthorized:
      fail("denied", "Разрешите LeafLink доступ к Bluetooth в настройках iPhone.")
    default:
      fail("unsupported", "Bluetooth LE недоступен на этом устройстве.")
    }
  }

  func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                      advertisementData: [String: Any], rssi RSSI: NSNumber) {
    guard central === self.central, central.isScanning else { return }
    let name = [advertisementData[CBAdvertisementDataLocalNameKey] as? String, peripheral.name]
      .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .first { !$0.isEmpty }
    guard includeUnnamed || name != nil else { return }
    nearby[peripheral.identifier] = peripheral
    if let name = name { names[peripheral.identifier] = name }
    strengths[peripheral.identifier] = RSSI.intValue == 127 ? -127 : RSSI.intValue
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    guard central === self.central, peripheral === device else { return }
    peripheral.discoverServices(Array(Set(Self.profiles.map { $0.service })))
  }

  private func reportLinkIssue(_ error: Error?) {
    // Send only the numeric status while Dart still owns the failing link.
    guard let error = error else { return }
    channel.invokeMethod("linkIssue", arguments: ["kind": "cb", "code": (error as NSError).code])
  }

  func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
    guard central === self.central, peripheral === device else { return }
    reportLinkIssue(error)
    fail("disconnected", "Не удалось подключиться к адаптеру.")
  }

  func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
    guard central === self.central, peripheral === device else { return }
    reportLinkIssue(error)
    fail("disconnected", "Связь с Bluetooth-адаптером потеряна.")
  }

  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard peripheral === device else { return }
    if let error = error { fail("disconnected", error.localizedDescription); return }
    let uuids = Self.profiles.map { $0.service }
    services = (peripheral.services ?? []).filter { uuids.contains($0.uuid) }.sorted {
      (uuids.firstIndex(of: $0.uuid) ?? Int.max) < (uuids.firstIndex(of: $1.uuid) ?? Int.max)
    }
    discoverNext(peripheral)
  }

  private func discoverNext(_ peripheral: CBPeripheral) {
    receive = nil
    send = nil
    guard !services.isEmpty else {
      fail("unsupported", "Не найден совместимый канал Bluetooth LE для ELM327.")
      return
    }
    let service = services.removeFirst()
    let ids = Self.profiles.filter { $0.service == service.uuid }.flatMap { [$0.receive, $0.send] }
    peripheral.discoverCharacteristics(Array(Set(ids)), for: service)
  }

  func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
    guard peripheral === device else { return }
    if error == nil, let chars = service.characteristics {
      for profile in Self.profiles where profile.service == service.uuid {
        guard let rx = chars.first(where: { $0.uuid == profile.receive }),
              let tx = chars.first(where: { $0.uuid == profile.send }),
              !rx.properties.intersection([.notify, .indicate]).isEmpty,
              !tx.properties.intersection([.write, .writeWithoutResponse]).isEmpty else { continue }
        receive = rx
        send = tx
        peripheral.setNotifyValue(true, for: rx)
        return
      }
    }
    discoverNext(peripheral)
  }

  func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                  error: Error?) {
    guard peripheral === device, characteristic === receive, let output = send else { return }
    if connected {
      if error != nil || !characteristic.isNotifying {
        fail("disconnected", "Адаптер прекратил передачу данных.")
      }
      return
    }
    guard error == nil, characteristic.isNotifying else { discoverNext(peripheral); return }
    connected = true
    let name = names[peripheral.identifier] ?? peripheral.name ?? "ELM327"
    let rx = characteristic.uuid.uuidString.prefix(8)
    let tx = output.uuid.uuidString.prefix(8)
    complete("\(name) \(rx)/\(tx)")
  }

  func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
    guard peripheral === device, characteristic === receive, connected else { return }
    if let error = error { fail("disconnected", error.localizedDescription); return }
    if let bytes = characteristic.value, !bytes.isEmpty {
      channel.invokeMethod("bytes", arguments: FlutterStandardTypedData(bytes: bytes))
    }
  }

  func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
    guard peripheral === device, characteristic === send, connected else { return }
    if let error = error { fail("disconnected", error.localizedDescription); return }
    complete(nil)
  }

  func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
    flush(peripheral)
  }
}
