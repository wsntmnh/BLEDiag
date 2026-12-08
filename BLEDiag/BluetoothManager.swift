// BluetoothManager.swift — CoreBluetooth 封装：扫描、连接、发现服务/特征、读写/订阅。
// 目标设备是车易升 OBD 盒子（蓝牙名 CheYiShengH，型号 CVS-8132H2）。
// 只做诊断：列出盒子开放的蓝牙服务和通道，不猜协议、不主动刷写。
import CoreBluetooth
import Foundation

/// 扫描到的外设
struct DiscoveredPeripheral: Identifiable {
    let peripheral: CBPeripheral
    var name: String?
    var rssi: Int
    var id: UUID { peripheral.identifier }
    var isTarget: Bool { name == BluetoothManager.targetName }
}

/// 一个特征（含最新读到的值）
struct DiscoveredCharacteristic: Identifiable {
    let id = UUID()
    let characteristic: CBCharacteristic
    var value: Data?
    var notifying = false

    var uuidString: String { characteristic.uuid.uuidString }
    var shortName: String { BLEUUIDNames.name(for: characteristic.uuid) }
    var propertiesText: String {
        var parts: [String] = []
        let p = characteristic.properties
        if p.contains(.read) { parts.append("读") }
        if p.contains(.write) { parts.append("写") }
        if p.contains(.writeWithoutResponse) { parts.append("写(无回)") }
        if p.contains(.notify) { parts.append("通知") }
        if p.contains(.indicate) { parts.append("指示") }
        if p.contains(.broadcast) { parts.append("广播") }
        return parts.isEmpty ? "—" : parts.joined(separator: " ")
    }
    var canRead: Bool { characteristic.properties.contains(.read) }
    var canWrite: Bool {
        characteristic.properties.contains(.write) || characteristic.properties.contains(.writeWithoutResponse)
    }
    var canNotify: Bool {
        characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate)
    }
}

/// 一个服务及其特征
struct DiscoveredService: Identifiable {
    let id = UUID()
    let service: CBService
    var characteristics: [DiscoveredCharacteristic] = []
    var uuidString: String { service.uuid.uuidString }
    var shortName: String { BLEUUIDNames.name(for: service.uuid) }
}

/// 抓到的一条蓝牙广播（扫描时收到的 advertisementData）
struct Advertisement: Identifiable {
    let id = UUID()
    let peripheralID: UUID
    var name: String?
    var rssi: Int
    var manufacturerData: Data?
    var serviceUUIDs: [String] = []
    var lastSeen = Date()

    /// 厂商数据十六进制
    var manufacturerHex: String {
        guard let data = manufacturerData, !data.isEmpty else { return "—" }
        return HexUtils.hexString(from: data)
    }

    /// Apple AirPods 广播解码（厂商 0x004C，类型 0x07，Proximity Pairing）。
    /// 厂商数据（含 4C 00 公司 ID）布局：
    ///   [0..1] 4C 00 公司 ID（小端）
    ///   [2]    0x07 消息类型
    ///   [3]    0x19 长度
    ///   [4]    0x01 前缀
    ///   [5..6] 型号
    ///   [7]    状态位：0x20 = 主耳为左耳，0x40 = 盒内上下文
    ///   [8]    电量：低半字节=主耳，高半字节=副耳（0–10 ×10%，11–15 未知）
    ///   [9]    充电：低半字节=盒电量；0x10 主耳充电，0x20 副耳充电，0x40 盒充电
    ///   [10]   盒盖
    var airPodsBattery: String? {
        guard let data = manufacturerData, data.count >= 10 else { return nil }
        // 前两字节是厂商 ID（小端 4C 00 = Apple 0x004C），第三字节是类型 0x07
        guard data[0] == 0x4C, data[1] == 0x00, data[2] == 0x07 else { return nil }

        // 半字节电量：0–10 为档位（×10%），11–15 表示未知/未连接
        func percent(_ nibble: UInt8) -> Int? {
            guard nibble <= 10 else { return nil }
            return Int(nibble) * 10
        }

        let status = data[7]
        let battery = data[8]
        let charge = data[9]
        // 0x20 置位时主耳是左耳，否则主耳是右耳
        let flipped = (status & 0x20) != 0

        let primary = battery & 0x0F
        let secondary = battery >> 4
        let primaryCharging = (charge & 0x10) != 0
        let secondaryCharging = (charge & 0x20) != 0
        let caseCharging = (charge & 0x40) != 0
        let caseNibble = charge & 0x0F

        let leftNibble = flipped ? primary : secondary
        let rightNibble = flipped ? secondary : primary
        let leftCharging = flipped ? primaryCharging : secondaryCharging
        let rightCharging = flipped ? secondaryCharging : primaryCharging

        func side(_ nibble: UInt8, _ charging: Bool) -> String {
            guard let p = percent(nibble) else { return "—" }
            return "\(p)%\(charging ? "⚡" : "")"
        }
        let caseText: String = {
            guard let p = percent(caseNibble) else { return "—" }
            return "\(p)%\(caseCharging ? "⚡" : "")"
        }()
        return "左 \(side(leftNibble, leftCharging)) · 右 \(side(rightNibble, rightCharging)) · 盒 \(caseText)"
    }

    /// 是否是 AirPods 广播
    var isAirPods: Bool {
        guard let data = manufacturerData, data.count >= 3 else { return false }
        return data[0] == 0x4C && data[1] == 0x00 && data[2] == 0x07
    }
}

final class BluetoothManager: NSObject, ObservableObject {
    /// 车易升 OBD 盒子的蓝牙广播名
    static let targetName = "CheYiShengH"

    enum ConnectionState: Equatable {
        case disconnected
        case connecting
        case connected
        case failed(String)
    }

    @Published var bluetoothState: CBManagerState = .unknown
    @Published var isScanning = false
    @Published var discovered: [DiscoveredPeripheral] = []
    @Published var connectedPeripheral: CBPeripheral?
    @Published var connectionState: ConnectionState = .disconnected
    @Published var services: [DiscoveredService] = []
    /// 收到的数据（通知 / 读取回来的值），最新在前
    @Published var events: [BLEEvent] = []
    @Published var statusMessage = ""
    /// 抓到的广播（按外设去重，最新在前）
    @Published var advertisements: [Advertisement] = []
    @Published var isCapturingAds = false

    private var central: CBCentralManager!
    private var pendingPeripheral: CBPeripheral?
    /// 正在等发现特征的服务（按 UUID 索引，避免回调乱序）
    private var serviceIndexByUUID: [CBUUID: Int] = [:]

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    // MARK: - 扫描

    func startScan() {
        guard bluetoothState == .poweredOn else {
            statusMessage = "蓝牙未开启"
            return
        }
        discovered = []
        events = []
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        isScanning = true
        statusMessage = "正在扫描…"
    }

    func stopScan() {
        central.stopScan()
        isScanning = false
        if discovered.isEmpty {
            statusMessage = "没扫到设备，确认盒子已通电、蓝牙已开"
        } else {
            statusMessage = "扫到 \(discovered.count) 个设备"
        }
    }

    // MARK: - 抓广播

    /// 开始抓广播：允许重复上报（AirPods 每秒广播多次），记录每个外设的厂商数据。
    /// 电量就在广播里（Apple 厂商数据 0x004C 类型 0x07），GATT 里没有。
    func startAdvertisementCapture() {
        guard bluetoothState == .poweredOn else {
            statusMessage = "蓝牙未开启"
            return
        }
        advertisements = []
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        isCapturingAds = true
        statusMessage = "正在抓广播…把耳机盒盖打开，靠近手机"
    }

    func stopAdvertisementCapture() {
        central.stopScan()
        isCapturingAds = false
        if advertisements.isEmpty {
            statusMessage = "没抓到广播，把耳机盒盖打开再试"
        } else {
            statusMessage = "抓到 \(advertisements.count) 个设备的广播"
        }
    }

    /// 广播报告（纯文本，复制后发给 Muse 分析）
    func makeAdvertisementReport() -> String {
        var lines: [String] = []
        lines.append("蓝牙广播报告")
        lines.append("抓到 \(advertisements.count) 个设备")
        lines.append("")
        for ad in advertisements {
            lines.append("设备：\(ad.name ?? "未知")")
            lines.append("标识：\(ad.peripheralID.uuidString)")
            lines.append("信号：\(ad.rssi) dBm")
            if !ad.serviceUUIDs.isEmpty {
                lines.append("服务 UUID：\(ad.serviceUUIDs.joined(separator: ", "))")
            }
            lines.append("厂商数据：\(ad.manufacturerHex)")
            if let battery = ad.airPodsBattery {
                lines.append("AirPods 电量：\(battery)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 连接

    func connect(_ item: DiscoveredPeripheral) {
        stopScan()
        services = []
        events = []
        pendingPeripheral = item.peripheral
        item.peripheral.delegate = self
        connectionState = .connecting
        statusMessage = "正在连接 \(item.name ?? "设备")…"
        central.connect(item.peripheral, options: nil)
    }

    func disconnect() {
        if let peripheral = connectedPeripheral {
            central.cancelPeripheralConnection(peripheral)
        }
        connectedPeripheral = nil
        services = []
        connectionState = .disconnected
        statusMessage = "已断开"
    }

    // MARK: - 读写

    func read(_ characteristic: CBCharacteristic) {
        connectedPeripheral?.readValue(for: characteristic)
    }

    func setNotify(_ characteristic: CBCharacteristic, enabled: Bool) {
        connectedPeripheral?.setNotifyValue(enabled, for: characteristic)
    }

    /// 写一串十六进制（比如 "010203"），按特征支持的方式写
    func write(_ characteristic: CBCharacteristic, hex: String) -> Bool {
        guard let data = HexUtils.data(fromHex: hex), !data.isEmpty else { return false }
        guard let peripheral = connectedPeripheral else { return false }
        if characteristic.properties.contains(.write) {
            peripheral.writeValue(data, for: characteristic, type: .withResponse)
        } else if characteristic.properties.contains(.writeWithoutResponse) {
            peripheral.writeValue(data, for: characteristic, type: .withoutResponse)
        } else {
            return false
        }
        return true
    }

    /// 所有可读特征（按服务顺序），供“读取全部”逐个读
    var readableCharacteristics: [CBCharacteristic] {
        services.flatMap { $0.characteristics }.filter { $0.canRead }.map { $0.characteristic }
    }

    // MARK: - 报告

    /// 整份服务/特征报告（纯文本，复制后发给 Muse 分析）
    func makeReport() -> String {
        var lines: [String] = []
        lines.append("蓝牙诊断报告")
        if let peripheral = connectedPeripheral {
            lines.append("设备：\(peripheral.name ?? "未知")")
            lines.append("标识：\(peripheral.identifier.uuidString)")
        }
        lines.append("服务数：\(services.count)")
        lines.append("")
        for service in services {
            lines.append("服务 \(service.uuidString)（\(service.shortName)）")
            for ch in service.characteristics {
                var line = "  特征 \(ch.uuidString)（\(ch.shortName)）[\(ch.propertiesText)]"
                if let value = ch.value, !value.isEmpty {
                    line += " = \(HexUtils.hexString(from: value))"
                    // 可读文本（如设备信息里的型号、固件版本）顺带附上 ASCII，方便直接看
                    let ascii = HexUtils.asciiString(from: value)
                    if ascii.contains(where: { $0 != "." }) {
                        line += "  (\(ascii))"
                    }
                }
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 内部

    private func updateCharacteristic(_ characteristic: CBCharacteristic, value: Data?, notifying: Bool? = nil) {
        for serviceIndex in services.indices {
            if let chIndex = services[serviceIndex].characteristics.firstIndex(where: { $0.characteristic.uuid == characteristic.uuid && $0.characteristic === characteristic }) {
                if let value = value {
                    services[serviceIndex].characteristics[chIndex].value = value
                }
                if let notifying = notifying {
                    services[serviceIndex].characteristics[chIndex].notifying = notifying
                }
                return
            }
        }
    }

    private func appendEvent(_ event: BLEEvent) {
        events.insert(event, at: 0)
        if events.count > 100 { events.removeLast(events.count - 100) }
    }
}

// MARK: - CBCentralManagerDelegate

extension BluetoothManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        bluetoothState = central.state
        switch central.state {
        case .poweredOn:
            statusMessage = "蓝牙已就绪，点扫描开始"
        case .poweredOff:
            statusMessage = "蓝牙已关闭，请在设置里打开"
        case .unauthorized:
            statusMessage = "没有蓝牙权限，请在设置里允许"
        case .unsupported:
            statusMessage = "这台设备不支持蓝牙"
        default:
            statusMessage = "蓝牙状态未知"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
        if let index = discovered.firstIndex(where: { $0.id == peripheral.identifier }) {
            discovered[index].rssi = RSSI.intValue
            if discovered[index].name == nil { discovered[index].name = name }
        } else {
            discovered.append(DiscoveredPeripheral(peripheral: peripheral, name: name, rssi: RSSI.intValue))
        }
        // 目标设备置顶
        discovered.sort { a, b in
            if a.isTarget != b.isTarget { return a.isTarget }
            return a.rssi > b.rssi
        }
        // 抓广播模式：记录厂商数据（AirPods 电量就在里面）
        if isCapturingAds {
            let manufacturerData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
            let serviceUUIDs = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map { $0.uuidString } ?? []
            if let index = advertisements.firstIndex(where: { $0.peripheralID == peripheral.identifier }) {
                advertisements[index].rssi = RSSI.intValue
                if advertisements[index].name == nil { advertisements[index].name = name }
                if let data = manufacturerData, !data.isEmpty { advertisements[index].manufacturerData = data }
                if !serviceUUIDs.isEmpty { advertisements[index].serviceUUIDs = serviceUUIDs }
                advertisements[index].lastSeen = Date()
            } else {
                advertisements.append(Advertisement(
                    peripheralID: peripheral.identifier,
                    name: name,
                    rssi: RSSI.intValue,
                    manufacturerData: manufacturerData,
                    serviceUUIDs: serviceUUIDs
                ))
            }
            // AirPods 置顶，其次按信号强度
            advertisements.sort { a, b in
                if a.isAirPods != b.isAirPods { return a.isAirPods }
                return a.rssi > b.rssi
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectedPeripheral = peripheral
        connectionState = .connected
        statusMessage = "已连接 \(peripheral.name ?? "设备")，正在发现服务…"
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        connectionState = .failed(error?.localizedDescription ?? "连接失败")
        statusMessage = "连接失败：\(error?.localizedDescription ?? "未知原因")"
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        connectedPeripheral = nil
        services = []
        connectionState = .disconnected
        statusMessage = "已断开连接"
    }
}

// MARK: - CBPeripheralDelegate

extension BluetoothManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let found = peripheral.services else {
            statusMessage = "发现服务失败：\(error?.localizedDescription ?? "未知原因")"
            return
        }
        services = found.map { DiscoveredService(service: $0) }
        serviceIndexByUUID = [:]
        for (index, service) in found.enumerated() {
            serviceIndexByUUID[service.uuid] = index
            peripheral.discoverCharacteristics(nil, for: service)
        }
        statusMessage = "发现 \(found.count) 个服务，正在发现特征…"
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil, let found = service.characteristics,
              let index = serviceIndexByUUID[service.uuid] else { return }
        services[index].characteristics = found.map { DiscoveredCharacteristic(characteristic: $0) }
        statusMessage = "已发现 \(services.count) 个服务，共 \(services.flatMap { $0.characteristics }.count) 个特征"
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let value = characteristic.value else { return }
        updateCharacteristic(characteristic, value: value)
        appendEvent(BLEEvent(kind: characteristic.isNotifying ? .notify : .read,
                             uuid: characteristic.uuid.uuidString, data: value))
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        updateCharacteristic(characteristic, value: nil, notifying: characteristic.isNotifying)
        if let error = error {
            statusMessage = "订阅失败：\(error.localizedDescription)"
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            statusMessage = "写入失败：\(error.localizedDescription)"
        } else {
            statusMessage = "已写入 \(characteristic.uuid.uuidString)"
        }
    }
}

/// 收到的一条数据（读取回来的值或通知）
struct BLEEvent: Identifiable {
    enum Kind { case read, notify }
    let id = UUID()
    let kind: Kind
    let uuid: String
    let data: Data
    let time = Date()
}
