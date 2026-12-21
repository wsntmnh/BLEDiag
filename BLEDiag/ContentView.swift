// ContentView.swift — 蓝牙诊断：扫描外设、连接、列出服务与特征、读写/订阅、复制报告。
// 目标是车易升 OBD 盒子（蓝牙名 CheYiShengH），先摸清它开放了哪些蓝牙通道。
import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var bluetooth = BluetoothManager()
    @State private var selectedCharacteristic: DiscoveredCharacteristic?
    @State private var showCopied = false
    @State private var isReadingAll = false
    @State private var readAllProgress = ""
    @State private var readAllTask: Task<Void, Never>?

    /// 依次读取全部可读特征，读完把带值的完整报告复制到剪贴板。
    /// 每个特征最多等 1 秒回包（等这个特征的新事件，含读取失败事件，超时继续下一个）。
    /// 差量判定用事件序号，不用 events.count（满 100 条后 count 不变，判定会失效）。
    /// 点“停止读取”后绝不复制报告，不覆盖剪贴板里原有的内容。
    private func startReadAll() {
        guard !isReadingAll else { return }
        let targets = bluetooth.readableCharacteristics
        guard !targets.isEmpty else { return }
        isReadingAll = true
        readAllProgress = "开始读取…"
        readAllTask = Task {
            for (index, ch) in targets.enumerated() {
                if Task.isCancelled { break }
                if bluetooth.connectedPeripheral == nil { break }
                readAllProgress = "正在读取 \(index + 1)/\(targets.count)…"
                let beforeSequence = bluetooth.latestEventSequence
                bluetooth.read(ch)
                var waited = 0.0
                while waited < 1.0 {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    waited += 0.1
                    if Task.isCancelled { break }
                    // 按特征对象身份判定，重复 UUID 的特征不会互相冒充
                    if bluetooth.events.contains(where: { $0.sequence > beforeSequence && $0.characteristic === ch }) { break }
                }
            }
            if Task.isCancelled {
                readAllProgress = "已停止，报告未复制"
            } else if bluetooth.connectedPeripheral == nil {
                readAllProgress = "已断开，报告未复制"
            } else {
                UIPasteboard.general.string = bluetooth.makeReport()
                readAllProgress = "已读取全部特征，报告已复制"
                withAnimation { showCopied = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    withAnimation { showCopied = false }
                }
            }
            isReadingAll = false
            readAllTask = nil
        }
    }

    private func stopReadAll() {
        // 只发取消信号；任务退出时自己收尾（不复制报告），避免与新一轮读取互相踩状态
        readAllTask?.cancel()
        readAllProgress = "正在停止…"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                statusBar
                if bluetooth.connectedPeripheral == nil {
                    scanView
                } else {
                    connectedView
                }
            }
            .navigationTitle("蓝牙诊断")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $selectedCharacteristic) { item in
                CharacteristicDetailView(item: item, bluetooth: bluetooth)
            }
            .overlay {
                if showCopied {
                    Text("报告已复制")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(Color.black.opacity(0.8)))
                        .transition(.opacity)
                }
            }
        }
    }

    // MARK: - 状态栏

    private var statusBar: some View {
        HStack {
            Circle()
                .fill(bluetooth.bluetoothState == .poweredOn ? Color.green : Color.red)
                .frame(width: 10, height: 10)
            Text(bluetooth.statusMessage.isEmpty ? "蓝牙状态未知" : bluetooth.statusMessage)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .lineLimit(2)
            Spacer()
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(.systemGroupedBackground))
    }

    // MARK: - 扫描页

    private var scanView: some View {
        List {
            if bluetooth.connectionState == .connecting {
                Section {
                    HStack {
                        ProgressView()
                        Text("正在连接 \(bluetooth.connectingName ?? "设备")…")
                        Spacer()
                        Button("取消连接", role: .destructive) {
                            bluetooth.cancelConnecting()
                        }
                    }
                } footer: {
                    Text("连接中不能点其它设备；\(Int(BluetoothManager.connectTimeoutSeconds)) 秒无响应会自动取消。")
                }
            }

            Section {
                Button {
                    if bluetooth.isScanning {
                        bluetooth.stopScan()
                    } else {
                        bluetooth.startScan()
                    }
                } label: {
                    HStack {
                        Spacer()
                        Text(bluetooth.isScanning ? "停止扫描" : "开始扫描")
                            .font(.system(size: 17, weight: .semibold))
                        Spacer()
                    }
                }
                .disabled(bluetooth.bluetoothState != .poweredOn || bluetooth.connectionState == .connecting)
            } footer: {
                Text("盒子通电后点开始扫描，蓝牙名 CheYiShengH 会置顶显示。点设备名连接。")
            }

            if !bluetooth.discovered.isEmpty {
                Section(header: Text("发现的设备（\(bluetooth.discovered.count)）")) {
                    ForEach(bluetooth.discovered) { item in
                        Button {
                            bluetooth.connect(item)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(item.name ?? "未知设备")
                                            .font(.system(size: 16, weight: item.isTarget ? .bold : .regular))
                                        if item.isTarget {
                                            Text("目标")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(Color.blue))
                                        }
                                    }
                                    Text(item.id.uuidString)
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Text("\(item.rssi) dBm")
                                    .font(.system(size: 13))
                                    .foregroundColor(.secondary)
                            }
                        }
                        .disabled(bluetooth.connectionState == .connecting)
                    }
                }
            }

            Section {
                Button {
                    if bluetooth.isCapturingAds {
                        bluetooth.stopAdvertisementCapture()
                    } else {
                        bluetooth.startAdvertisementCapture()
                    }
                } label: {
                    HStack {
                        Spacer()
                        Text(bluetooth.isCapturingAds ? "停止抓广播" : "抓广播（看耳机电量）")
                            .font(.system(size: 17, weight: .semibold))
                        Spacer()
                    }
                }
                .disabled(bluetooth.bluetoothState != .poweredOn || bluetooth.connectionState == .connecting)
                if !bluetooth.advertisements.isEmpty {
                    Button {
                        UIPasteboard.general.string = bluetooth.makeAdvertisementReport()
                        withAnimation { showCopied = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                            withAnimation { showCopied = false }
                        }
                    } label: {
                        Label("复制广播报告", systemImage: "doc.on.doc")
                    }
                }
            } header: {
                Text("广播")
            } footer: {
                Text("AirPods 的电量不在 GATT 里，在蓝牙广播的厂商数据里。点抓广播，打开耳机盒盖靠近手机，就能看到左/右/盒的电量。")
            }

            if !bluetooth.advertisements.isEmpty {
                Section(header: Text("抓到的广播（\(bluetooth.advertisements.count)）")) {
                    ForEach(bluetooth.advertisements) { ad in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(ad.name ?? "未知设备")
                                    .font(.system(size: 16, weight: ad.isAirPods ? .bold : .regular))
                                if ad.isAirPods {
                                    Text("AirPods")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.green))
                                }
                                Spacer()
                                Text("\(ad.rssi) dBm")
                                    .font(.system(size: 13))
                                    .foregroundColor(.secondary)
                            }
                            Text(ad.peripheralID.uuidString)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            Text("厂商数据：\(ad.manufacturerHex)")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.blue)
                                .lineLimit(3)
                            if let battery = ad.airPodsBattery {
                                Text("电量：\(battery)")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(.green)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 已连接页

    private var connectedView: some View {
        List {
            Section {
                Button(role: .destructive) {
                    bluetooth.disconnect()
                } label: {
                    Text("断开连接")
                }
                Button {
                    UIPasteboard.general.string = bluetooth.makeReport()
                    withAnimation { showCopied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                        withAnimation { showCopied = false }
                    }
                } label: {
                    Label("复制报告", systemImage: "doc.on.doc")
                }
                Button {
                    if isReadingAll {
                        stopReadAll()
                    } else {
                        startReadAll()
                    }
                } label: {
                    Label(isReadingAll ? "停止读取" : "读取全部并复制", systemImage: "list.clipboard")
                }
                .disabled(bluetooth.services.isEmpty)
                if !readAllProgress.isEmpty {
                    Text(readAllProgress)
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
            } header: {
                Text(bluetooth.connectedPeripheral?.name ?? "已连接")
            } footer: {
                Text("复制报告只含已读到的值；读取全部会把每个可读特征都读一遍，再把带值的完整报告复制出来，发给 Muse 分析。")
            }

            Section(header: Text("服务（\(bluetooth.services.count)）")) {
                if bluetooth.services.isEmpty {
                    Text("正在发现服务…")
                        .foregroundColor(.secondary)
                }
                ForEach(bluetooth.services) { service in
                    DisclosureGroup {
                        if service.characteristics.isEmpty {
                            Text("无特征")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                        ForEach(service.characteristics) { ch in
                            Button {
                                selectedCharacteristic = ch
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(ch.shortName)
                                            .font(.system(size: 15, weight: .medium))
                                        Spacer()
                                        Text(ch.propertiesText)
                                            .font(.system(size: 12))
                                            .foregroundColor(.secondary)
                                    }
                                    Text(ch.uuidString)
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                    if let value = ch.value, !value.isEmpty {
                                        Text(HexUtils.hexString(from: value))
                                            .font(.system(size: 12, design: .monospaced))
                                            .foregroundColor(.blue)
                                            .lineLimit(2)
                                    }
                                }
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(service.shortName)
                                .font(.system(size: 16, weight: .medium))
                            Text(service.uuidString)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            Text("\(service.characteristics.count) 个特征")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }

            if !bluetooth.events.isEmpty {
                Section(header: Text("收到的数据（最新在前）")) {
                    ForEach(bluetooth.events.prefix(20)) { event in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(event.kind == .notify ? "通知" : (event.kind == .error ? "失败" : "读取"))
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(event.kind == .notify ? .orange : (event.kind == .error ? .red : .blue))
                                Text(event.uuid)
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            Text(event.kind == .error ? "读取失败，见上方状态栏" : HexUtils.hexString(from: event.data))
                                .font(.system(size: 12, design: .monospaced))
                            Text(HexUtils.asciiString(from: event.data))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 特征详情：读取 / 订阅 / 写十六进制

/// 快捷发送预设：点一下就发，不用输十六进制。
/// ATZ/ATI/ATE0/ATSP0 是 ELM327 指令；0100、0902 是 OBD 指令（0902 读车架号，需接车）。
struct QuickSendPreset {
    let label: String
    let detail: String
    let hex: String
}

let quickSendPresets: [QuickSendPreset] = [
    QuickSendPreset(label: "ATZ 复位", detail: "ATZ", hex: "41545A0D"),
    QuickSendPreset(label: "ATI 版本", detail: "ATI", hex: "4154490D"),
    QuickSendPreset(label: "ATE0 关回显", detail: "ATE0", hex: "415445300D"),
    QuickSendPreset(label: "ATSP0 自动协议", detail: "ATSP0", hex: "41545350300D"),
    QuickSendPreset(label: "0100 支持项目", detail: "OBD 01 00", hex: "303130300D"),
    QuickSendPreset(label: "0902 读车架号", detail: "OBD 09 02", hex: "303930320D"),
]

/// 自动扫描的一条结果：哪个命令号有回应，回了什么。
struct ScanResult: Identifiable {
    let id = UUID()
    let command: Int
    let responseHex: String
    let responseAscii: String
}

struct CharacteristicDetailView: View {
    let item: DiscoveredCharacteristic
    @ObservedObject var bluetooth: BluetoothManager
    @Environment(\.dismiss) private var dismiss
    @State private var hexInput = ""
    @State private var writeMessage = ""
    @State private var isScanning = false
    @State private var scanProgress = ""
    @State private var scanResults: [ScanResult] = []
    @State private var scanTask: Task<Void, Never>?

    /// 自动扫描命令：依次发 [命令][80]（00–FF，跳过 04 复位），每个等 0.8 秒，
    /// 把不是心跳（80 80 / 00 80）的回包记下来。约 3 分钟。
    private func startScan() {
        guard !isScanning else { return }
        isScanning = true
        scanResults = []
        scanProgress = "开始扫描…"
        scanTask = Task {
            for cmd in 0...255 where cmd != 0x04 {
                if Task.isCancelled { break }
                let beforeSequence = bluetooth.latestEventSequence
                let hex = String(format: "%02X80", cmd)
                _ = bluetooth.write(item.characteristic, hex: hex)
                scanProgress = String(format: "正在扫描 0x%02X…", cmd)
                try? await Task.sleep(nanoseconds: 800_000_000)
                if Task.isCancelled { break }
                // 用事件序号取新增事件（满 100 条后 count 不变）；失败事件不算回应
                let newEvents = bluetooth.events.filter { $0.sequence > beforeSequence }
                let responses = newEvents.filter { ev in
                    guard ev.kind != .error else { return false }
                    let h = HexUtils.hexString(from: ev.data)
                    return h != "80 80" && h != "00 80"
                }
                if let first = responses.first {
                    scanResults.append(ScanResult(
                        command: cmd,
                        responseHex: HexUtils.hexString(from: first.data),
                        responseAscii: HexUtils.asciiString(from: first.data)
                    ))
                }
            }
            if Task.isCancelled {
                scanProgress = "已停止，找到 \(scanResults.count) 个有回应的命令"
            } else {
                scanProgress = "扫描完成，找到 \(scanResults.count) 个有回应的命令"
            }
            isScanning = false
            scanTask = nil
        }
    }

    private func stopScan() {
        scanTask?.cancel()
        scanProgress = "正在停止…"
    }

    /// 实时值（从 bluetooth.services 里取最新的，避免 sheet 里的副本过期）
    private var live: DiscoveredCharacteristic? {
        for service in bluetooth.services {
            if let found = service.characteristics.first(where: { $0.characteristic === item.characteristic }) {
                return found
            }
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            List {
                Section(header: Text("特征")) {
                    LabeledContent("名称", value: item.shortName)
                    LabeledContent("UUID", value: item.uuidString)
                    LabeledContent("属性", value: item.propertiesText)
                    if let value = live?.value, !value.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("当前值")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                            Text(HexUtils.hexString(from: value))
                                .font(.system(size: 14, design: .monospaced))
                            Text(HexUtils.asciiString(from: value))
                                .font(.system(size: 14, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    } else {
                        Text("暂无数据，点读取或订阅通知")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                }

                Section(header: Text("操作")) {
                    if bluetooth.connectedPeripheral == nil {
                        Text("已断开连接，操作不可用。关掉本页重新连接。")
                            .font(.system(size: 13))
                            .foregroundColor(.orange)
                    }
                    if item.canRead {
                        Button("读取") {
                            bluetooth.read(item.characteristic)
                        }
                    }
                    if item.canNotify {
                        Button((live?.notifying ?? false) ? "取消订阅" : "订阅通知") {
                            bluetooth.setNotify(item.characteristic, enabled: !(live?.notifying ?? false))
                        }
                    }
                    if item.canWrite {
                        TextField("十六进制，如 010203", text: $hexInput)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .font(.system(size: 15, design: .monospaced))
                        Button("发送") {
                            if bluetooth.write(item.characteristic, hex: hexInput) {
                                writeMessage = "已发送"
                            } else {
                                writeMessage = "发送失败：检查十六进制格式"
                            }
                        }
                        if !writeMessage.isEmpty {
                            Text(writeMessage)
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                        Text("注意：往盒子写数据有风险，只在明确知道指令含义时用。")
                            .font(.system(size: 12))
                            .foregroundColor(.orange)
                    }
                    if !item.canRead && !item.canNotify && !item.canWrite {
                        Text("这个特征不支持读写和订阅，只能看 UUID。")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                }

                if item.canWrite {
                    Section(header: Text("快捷发送")) {
                        ForEach(quickSendPresets, id: \.hex) { preset in
                            Button {
                                if bluetooth.write(item.characteristic, hex: preset.hex) {
                                    writeMessage = "已发送 \(preset.detail)"
                                } else {
                                    writeMessage = "发送失败"
                                }
                            } label: {
                                HStack {
                                    Text(preset.label)
                                    Spacer()
                                    Text(preset.detail)
                                        .font(.system(size: 13, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                        Text("点一下就发，不用输十六进制。0902 读车架号需要盒子接车。")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                }

                if item.canWrite {
                    Section(header: Text("自动扫描命令")) {
                        if isScanning {
                            Button("停止扫描", role: .destructive) { stopScan() }
                        } else {
                            Button("开始扫描（00–FF，跳过 04）") { startScan() }
                        }
                        if !scanProgress.isEmpty {
                            Text(scanProgress)
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                        if !scanResults.isEmpty {
                            ForEach(scanResults) { result in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(String(format: "命令 0x%02X", result.command))
                                        .font(.system(size: 14, design: .monospaced))
                                        .fontWeight(.semibold)
                                    Text(result.responseHex)
                                        .font(.system(size: 13, design: .monospaced))
                                    if !result.responseAscii.trimmingCharacters(in: .whitespaces).isEmpty {
                                        Text(result.responseAscii)
                                            .font(.system(size: 13, design: .monospaced))
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                            Button("复制扫描结果") {
                                let lines = scanResults.map { r in
                                    String(format: "0x%02X -> %@", r.command, r.responseHex)
                                }
                                UIPasteboard.general.string = lines.joined(separator: "\n")
                            }
                        }
                        Text("自动把 00 到 FF 都试一遍，约 3 分钟。跳过 04（复位）。只记下有回应的命令，心跳不记。")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("特征详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
