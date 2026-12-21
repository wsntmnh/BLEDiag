// BluetoothManager.swift — CoreBluetooth 封装：扫描、连接、发现服务/特征、读写/订阅。
// 只做诊断：列出设备开放的蓝牙服务和通道，不猜协议、不主动刷写。
//
// 1.1.0 修复要点：
// - 所有外设回调先核对身份（=== 当前连接/待连接的外设），断开后迟到的回调直接丢弃，
//   不再串话到新连接，也不会因 services 已清空而下标越界崩溃；
//   重复 UUID 的服务按对象身份区分，不再按 UUID 索引互相覆盖。
// - 扫描与抓广播互斥，状态不再互相污染；蓝牙关闭时复位扫描/抓广播/连接状态，
//   重新打开后按钮状态正确。
// - 连接有 15 秒超时、可取消、防连点（连接中再点其它设备直接忽略）。
// - 写入按 MTU 分片排队发送（有回包逐片等确认，无回包等 canSend 再发）。
// - 事件带单调递增序号，列表满 100 条后差量判定依然有效。
// - 广播/扫描列表有上限；读取失败有提示并记一条失败事件。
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

    /// 厂商数据十六进制
    var manufacturerHex: String {
        guard let data = manufacturerData, !data.isEmpty else { return "—" }
        return HexUtils.hexString(from: data)
    }

    /// Apple AirPods 广播解码（厂商 0x004C，类型 0x07）。
    /// 格式（公开逆向结果）：4C 00 | 07 | 19 | … | 左电量 | 右电量 | 盒电量 | …
    /// 电量字节：第 10 / 11 / 12 字节（从厂商数据开头数），低 4 位是电量（0–10，×10 得百分比，
    /// 0xF 表示未连接），bit7（0x80）表示正在充电。
    var airPodsBattery: String? {
        guard let data = manufacturerData, data.count >= 13 else { return nil }
        // 前两字节是厂商 ID（小端 4C 00 = Apple 0x004C），第三字节是类型 0x07
        guard data[0] == 0x4C, data[1] == 0x00, data[2] == 0x07 else { return nil }
        func decode(_ byte: UInt8) -> String {
            let level = byte & 0x0F
            let charging = (byte & 0x80) != 0
            if level == 0x0F { return "—" }
            return "\(level * 10)%\(charging ? "⚡" : "")"
        }
        let left = decode(data[10])
        let right = decode(data[11])
        let case_ = decode(data[12])
        return "左 \(left) · 右 \(right) · 盒 \(case_)"
    }

    /// 是否是 AirPods 广播
    var isAirPods: Bool {
        guard let data = manufacturerData, data.count >= 3 else { return false }
        return data[0] == 0x4C && data[1] == 0x00 && data[2] == 0x07
    }
}

final class BluetoothManager: NSObject, ObservableObject {
    /// 车易升 OBD 盒子的蓝牙广播名（扫描时置顶）
    static let targetName = "CheYiShengH"
    /// 连接超时（秒）：CoreBluetooth 的 connect 本身永远不超时，必须自己兜底
    static let connectTimeoutSeconds: TimeInterval = 15
    /// 广播 / 扫描列表上限（重复上报模式下附近设备可能很多，无上限会越滚越大）
    static let maxListCount = 100
    /// 事件列表上限
    static let maxEventCount = 100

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
    /// 正在连接的设备名（连接中显示取消入口时用）
    @Published var connectingName: String?
    @Published var services: [DiscoveredService] = []
    /// 收到的数据（通知 / 读取回来的值 / 读取失败），最新在前
    @Published var events: [BLEEvent] = []
    @Published var statusMessage = ""
    /// 抓到的广播（按外设去重，AirPods 置顶）
    @Published var advertisements: [Advertisement] = []
    @Published var isCapturingAds = false

    private var central: CBCentralManager!
    /// 正在等待连接结果的外设；回调只认它和 connectedPeripheral，其余一律丢弃
    private var pendingPeripheral: CBPeripheral?
    private var connectTimeoutWork: DispatchWorkItem?
    /// 事件单调序号：差量判定用它，不用 events.count（满 100 条后 count 不再变化）
    private var eventCounter = 0
    var latestEventSequence: Int { eventCounter }

    /// 分片写入队列：一笔写入拆成多片，按顺序发完再发下一笔
    private struct WriteJob {
        let characteristic: CBCharacteristic
        var chunks: [Data]
        let type: CBCharacteristicWriteType
        let totalBytes: Int
    }
    private var writeQueue: [WriteJob] = []
    /// 有回包写入已发出一片、正在等 didWrite 确认
    private var awaitingWriteAck = false

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    // MARK: - 扫描（与抓广播互斥）

    func startScan() {
        guard bluetoothState == .poweredOn else {
            statusMessage = "蓝牙未开启"
            return
        }
        guard !isScanning else { return }
        // 切换模式前先停掉旧扫描，避免重复上报选项残留、两边状态互相污染
        central.stopScan()
        isCapturingAds = false
        discovered = []
        events = []
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        isScanning = true
        statusMessage = "正在扫描…"
    }

    func stopScan() {
        guard isScanning else { return }
        central.stopScan()
        isScanning = false
        if discovered.isEmpty {
            statusMessage = "没扫到设备，确认盒子已通电、蓝牙已开"
        } else {
            statusMessage = "扫到 \(discovered.count) 个设备"
        }
    }

    // MARK: - 抓广播（与扫描互斥）

    /// 开始抓广播：允许重复上报（AirPods 每秒广播多次），记录每个外设的厂商数据。
    /// 电量就在广播里（Apple 厂商数据 0x004C 类型 0x07），GATT 里没有。
    func startAdvertisementCapture() {
        guard bluetoothState == .poweredOn else {
            statusMessage = "蓝牙未开启"
            return
        }
        guard !isCapturingAds else { return }
        central.stopScan()
        isScanning = false
        advertisements = []
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        isCapturingAds = true
        statusMessage = "正在抓广播…把耳机盒盖打开，靠近手机"
    }

    func stopAdvertisementCapture() {
        guard isCapturingAds else { return }
        central.stopScan()
        isCapturingAds = false
        if advertisements.isEmpty {
            statusMessage = "没抓到广播，把耳机盒盖打开再试"
        } else {
            statusMessage = "抓到 \(advertisements.count) 个设备的广播"
        }
    }

    /// 停掉一切扫描（连接/断开/蓝牙关闭时用，不改状态文案）
    private func stopAllScanning() {
        if isScanning || isCapturingAds {
            central.stopScan()
        }
        isScanning = false
        isCapturingAds = false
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

    // MARK: - 连接（超时 / 可取消 / 防连点）

    func connect(_ item: DiscoveredPeripheral) {
        guard bluetoothState == .poweredOn else {
            statusMessage = "蓝牙未开启"
            return
        }
        // 防连点：已在连接或已连接时再点任何设备都忽略，避免多个连接互相串话
        guard pendingPeripheral == nil, connectedPeripheral == nil else {
            if pendingPeripheral != nil {
                statusMessage = "正在连接 \(connectingName ?? "设备")…先取消再连其它设备"
            }
            return
        }
        stopAllScanning()
        services = []
        events = []
        clearWriteQueue()
        pendingPeripheral = item.peripheral
        connectingName = item.name ?? "设备"
        item.peripheral.delegate = self
        connectionState = .connecting
        statusMessage = "正在连接 \(connectingName ?? "设备")…（\(Int(Self.connectTimeoutSeconds)) 秒无响应自动取消）"
        central.connect(item.peripheral, options: nil)
        scheduleConnectTimeout(for: item.peripheral)
    }

    /// 取消正在进行的连接
    func cancelConnecting() {
        guard let peripheral = pendingPeripheral else { return }
        connectTimeoutWork?.cancel()
        connectTimeoutWork = nil
        pendingPeripheral = nil
        connectingName = nil
        central.cancelPeripheralConnection(peripheral)
        connectionState = .disconnected
        statusMessage = "已取消连接"
    }

    private func scheduleConnectTimeout(for peripheral: CBPeripheral) {
        connectTimeoutWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pendingPeripheral === peripheral else { return }
            self.pendingPeripheral = nil
            self.connectingName = nil
            self.connectTimeoutWork = nil
            self.central.cancelPeripheralConnection(peripheral)
            self.connectionState = .failed("连接超时")
            self.statusMessage = "连接超时，已自动取消。确认设备在附近、已通电后重试"
        }
        connectTimeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.connectTimeoutSeconds, execute: work)
    }

    func disconnect() {
        connectTimeoutWork?.cancel()
        connectTimeoutWork = nil
        if let peripheral = pendingPeripheral {
            central.cancelPeripheralConnection(peripheral)
            pendingPeripheral = nil
            connectingName = nil
        }
        if let peripheral = connectedPeripheral {
            central.cancelPeripheralConnection(peripheral)
        }
        connectedPeripheral = nil
        services = []
        events = []
        clearWriteQueue()
        connectionState = .disconnected
        statusMessage = "已断开"
    }

    /// 连接结束（成功/失败/断开/蓝牙关闭）时的统一清理，不含状态文案
    private func clearConnectionState() {
        connectTimeoutWork?.cancel()
        connectTimeoutWork = nil
        pendingPeripheral = nil
        connectingName = nil
        connectedPeripheral = nil
        services = []
        clearWriteQueue()
    }

    // MARK: - 读写

    /// 特征是否属于当前连接的外设（断开后拿旧特征读写会串话甚至崩溃，先挡住）
    private func belongsToConnected(_ characteristic: CBCharacteristic) -> Bool {
        guard let peripheral = connectedPeripheral else { return false }
        return characteristic.service?.peripheral === peripheral
    }

    func read(_ characteristic: CBCharacteristic) {
        guard belongsToConnected(characteristic), let peripheral = connectedPeripheral else {
            statusMessage = "读取失败：未连接或特征已失效"
            return
        }
        peripheral.readValue(for: characteristic)
    }

    func setNotify(_ characteristic: CBCharacteristic, enabled: Bool) {
        guard belongsToConnected(characteristic), let peripheral = connectedPeripheral else {
            statusMessage = "订阅失败：未连接或特征已失效"
            return
        }
        peripheral.setNotifyValue(enabled, for: characteristic)
    }

    /// 写一串十六进制（比如 "010203"）。超过 MTU 时按 maximumWriteValueLength 分片排队发送：
    /// 有回包逐片等确认，无回包等 canSendWriteWithoutResponse，避免整包被截断/丢弃。
    func write(_ characteristic: CBCharacteristic, hex: String) -> Bool {
        guard let data = HexUtils.data(fromHex: hex), !data.isEmpty else { return false }
        guard belongsToConnected(characteristic), let peripheral = connectedPeripheral else {
            statusMessage = "写入失败：未连接或特征已失效"
            return false
        }
        let type: CBCharacteristicWriteType
        if characteristic.properties.contains(.write) {
            type = .withResponse
        } else if characteristic.properties.contains(.writeWithoutResponse) {
            type = .withoutResponse
        } else {
            return false
        }
        let mtu = max(1, peripheral.maximumWriteValueLength(for: type))
        var chunks: [Data] = []
        var offset = 0
        while offset < data.count {
            let end = min(offset + mtu, data.count)
            chunks.append(data.subdata(in: offset..<end))
            offset = end
        }
        writeQueue.append(WriteJob(characteristic: characteristic, chunks: chunks, type: type, totalBytes: data.count))
        pumpWriteQueue()
        return true
    }

    /// 推进写入队列：能发多少发多少，有回包发一片就停下等确认
    private func pumpWriteQueue() {
        guard !awaitingWriteAck, let peripheral = connectedPeripheral else { return }
        while var job = writeQueue.first {
            guard !job.chunks.isEmpty else {
                writeQueue.removeFirst()
                continue
            }
            if job.type == .withoutResponse, !peripheral.canSendWriteWithoutResponse {
                return // 等 peripheralIsReady 回调再继续
            }
            let chunk = job.chunks.removeFirst()
            writeQueue[0] = job
            peripheral.writeValue(chunk, for: job.characteristic, type: job.type)
            if job.type == .withResponse {
                awaitingWriteAck = true
                return
            }
            if writeQueue[0].chunks.isEmpty {
                let done = writeQueue.removeFirst()
                statusMessage = "已写入 \(done.characteristic.uuid.uuidString)（\(done.totalBytes) 字节）"
            }
        }
    }

    private func clearWriteQueue() {
        writeQueue = []
        awaitingWriteAck = false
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
            if let chIndex = services[serviceIndex].characteristics.firstIndex(where: { $0.characteristic === characteristic }) {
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

    private func appendEvent(kind: BLEEvent.Kind, characteristic: CBCharacteristic, data: Data) {
        eventCounter += 1
        events.insert(
            BLEEvent(sequence: eventCounter, kind: kind,
                     uuid: characteristic.uuid.uuidString,
                     characteristic: characteristic, data: data),
            at: 0
        )
        if events.count > Self.maxEventCount {
            events.removeLast(events.count - Self.maxEventCount)
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension BluetoothManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        bluetoothState = central.state
        if central.state != .poweredOn {
            // 蓝牙关/无权限/重置：扫描和连接都已失效，全部复位，
            // 否则重新打开蓝牙后按钮还停在“停止扫描/停止抓广播”的假状态
            stopAllScanning()
            clearConnectionState()
            connectionState = .disconnected
        }
        switch central.state {
        case .poweredOn:
            statusMessage = "蓝牙已就绪，点扫描开始"
        case .poweredOff:
            statusMessage = "蓝牙已关闭，请在设置里打开"
        case .unauthorized:
            statusMessage = "没有蓝牙权限，请在设置里允许"
        case .unsupported:
            statusMessage = "这台设备不支持蓝牙"
        case .resetting:
            statusMessage = "蓝牙正在重置…"
        default:
            statusMessage = "蓝牙状态未知"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        // 只处理当前模式的回调；停止后迟到的发现结果直接丢弃
        guard isScanning || isCapturingAds else { return }
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)

        if isScanning {
            if let index = discovered.firstIndex(where: { $0.id == peripheral.identifier }) {
                discovered[index].rssi = RSSI.intValue
                if discovered[index].name == nil { discovered[index].name = name }
            } else {
                discovered.append(DiscoveredPeripheral(peripheral: peripheral, name: name, rssi: RSSI.intValue))
            }
            // 目标设备置顶，其次按信号强度；列表封顶，弱信号的挤掉
            discovered.sort { a, b in
                if a.isTarget != b.isTarget { return a.isTarget }
                return a.rssi > b.rssi
            }
            if discovered.count > Self.maxListCount {
                discovered.removeLast(discovered.count - Self.maxListCount)
            }
        }

        if isCapturingAds {
            let manufacturerData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
            let serviceUUIDs = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map { $0.uuidString } ?? []
            if let index = advertisements.firstIndex(where: { $0.peripheralID == peripheral.identifier }) {
                advertisements[index].rssi = RSSI.intValue
                if advertisements[index].name == nil { advertisements[index].name = name }
                if let data = manufacturerData, !data.isEmpty { advertisements[index].manufacturerData = data }
                if !serviceUUIDs.isEmpty { advertisements[index].serviceUUIDs = serviceUUIDs }
            } else {
                advertisements.append(Advertisement(
                    peripheralID: peripheral.identifier,
                    name: name,
                    rssi: RSSI.intValue,
                    manufacturerData: manufacturerData,
                    serviceUUIDs: serviceUUIDs
                ))
            }
            // AirPods 置顶，其次按信号强度；列表封顶，避免重复上报模式下无限增长
            advertisements.sort { a, b in
                if a.isAirPods != b.isAirPods { return a.isAirPods }
                return a.rssi > b.rssi
            }
            if advertisements.count > Self.maxListCount {
                advertisements.removeLast(advertisements.count - Self.maxListCount)
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === pendingPeripheral else {
            // 已取消/已超时的连接迟到成功：立刻断开，不让它冒充当前连接
            central.cancelPeripheralConnection(peripheral)
            return
        }
        connectTimeoutWork?.cancel()
        connectTimeoutWork = nil
        pendingPeripheral = nil
        connectingName = nil
        connectedPeripheral = peripheral
        connectionState = .connected
        statusMessage = "已连接 \(peripheral.name ?? "设备")，正在发现服务…"
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === pendingPeripheral else { return }
        clearConnectionState()
        connectionState = .failed(error?.localizedDescription ?? "连接失败")
        statusMessage = "连接失败：\(error?.localizedDescription ?? "未知原因")"
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        // 只认当前连接的外设；旧连接迟到的断开回调不能清掉新连接
        guard peripheral === connectedPeripheral else { return }
        clearConnectionState()
        events = []
        connectionState = .disconnected
        if let error = error {
            statusMessage = "已断开连接：\(error.localizedDescription)"
        } else {
            statusMessage = "已断开连接"
        }
    }
}

// MARK: - CBPeripheralDelegate

extension BluetoothManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === connectedPeripheral else { return }
        guard error == nil, let found = peripheral.services else {
            statusMessage = "发现服务失败：\(error?.localizedDescription ?? "未知原因")"
            return
        }
        services = found.map { DiscoveredService(service: $0) }
        for service in found {
            peripheral.discoverCharacteristics(nil, for: service)
        }
        statusMessage = "发现 \(found.count) 个服务，正在发现特征…"
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        // 断开后迟到的回调在这里被丢弃（旧代码按 UUID 下标写 services，清空后越界崩溃）
        guard peripheral === connectedPeripheral else { return }
        if let error = error {
            statusMessage = "发现特征失败（\(service.uuid.uuidString)）：\(error.localizedDescription)"
            return
        }
        guard let found = service.characteristics,
              // 按对象身份找服务：重复 UUID 的多个服务各归各的，不互相覆盖
              let index = services.firstIndex(where: { $0.service === service }) else { return }
        services[index].characteristics = found.map { DiscoveredCharacteristic(characteristic: $0) }
        statusMessage = "已发现 \(services.count) 个服务，共 \(services.flatMap { $0.characteristics }.count) 个特征"
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === connectedPeripheral else { return }
        if let error = error {
            statusMessage = "读取失败（\(characteristic.uuid.uuidString)）：\(error.localizedDescription)"
            appendEvent(kind: .error, characteristic: characteristic, data: Data())
            return
        }
        guard let value = characteristic.value else {
            statusMessage = "读取失败（\(characteristic.uuid.uuidString)）：没有返回数据"
            appendEvent(kind: .error, characteristic: characteristic, data: Data())
            return
        }
        updateCharacteristic(characteristic, value: value)
        appendEvent(kind: characteristic.isNotifying ? .notify : .read,
                    characteristic: characteristic, data: value)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === connectedPeripheral else { return }
        updateCharacteristic(characteristic, value: nil, notifying: characteristic.isNotifying)
        if let error = error {
            statusMessage = "订阅状态更新失败（\(characteristic.uuid.uuidString)）：\(error.localizedDescription)"
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === connectedPeripheral else { return }
        awaitingWriteAck = false
        // 找到这片确认对应的写入任务；队列已清（断开等）则忽略迟到的确认
        guard let jobIndex = writeQueue.firstIndex(where: { $0.characteristic === characteristic }) else {
            if let error = error {
                statusMessage = "写入失败：\(error.localizedDescription)"
            }
            return
        }
        if let error = error {
            writeQueue.remove(at: jobIndex)
            statusMessage = "写入失败（\(characteristic.uuid.uuidString)）：\(error.localizedDescription)"
        } else if writeQueue[jobIndex].chunks.isEmpty {
            let done = writeQueue.remove(at: jobIndex)
            statusMessage = "已写入 \(done.characteristic.uuid.uuidString)（\(done.totalBytes) 字节）"
        }
        pumpWriteQueue()
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard peripheral === connectedPeripheral else { return }
        pumpWriteQueue()
    }
}

/// 收到的一条数据（读取回来的值、通知，或读取失败）
struct BLEEvent: Identifiable {
    enum Kind { case read, notify, error }
    let id = UUID()
    /// 单调递增序号，差量判定用（events.count 满 100 后不再变化，不能用）
    let sequence: Int
    let kind: Kind
    let uuid: String
    let characteristic: CBCharacteristic
    let data: Data
}
