// HexUtils.swift — 十六进制 / ASCII 互转 + 常见蓝牙 UUID 的中文名。
import CoreBluetooth
import Foundation

enum HexUtils {
    /// Data → "01 02 AB"（每字节两位大写十六进制，空格分隔）
    static func hexString(from data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    /// "01 02 AB" / "0102AB" / "0x01 0x02" → Data；含非法字符返回 nil
    static func data(fromHex text: String) -> Data? {
        let cleaned = text
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: ",", with: "")
        guard !cleaned.isEmpty, cleaned.count % 2 == 0 else { return nil }
        var data = Data()
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let next = cleaned.index(index, offsetBy: 2)
            guard let byte = UInt8(cleaned[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }

    /// Data → 可打印 ASCII（不可打印的显示为 .）
    static func asciiString(from data: Data) -> String {
        String(data.map { byte in
            (byte >= 0x20 && byte < 0x7F) ? Character(UnicodeScalar(byte)) : "."
        })
    }
}

/// 常见 16 位蓝牙 UUID 的名字（按 Bluetooth SIG Assigned Numbers 核对）。
///
/// CoreBluetooth 返回的 CBUUID.uuidString 对标准 UUID 是短形式：
/// 16 位是 "180A"，32 位是 "0000180A"，只有非标准基址的才是 128 位全写。
/// 旧代码只认 128 位标准基址形式（且取的是前 4 位 "0000"，本身也错位），
/// 所以真机上标准服务/特征的中文名从来没显示出来过，一律是“自定义”。
/// 现在三种形式都按 16 位短码查表。
enum BLEUUIDNames {
    private static let baseSuffix = "-0000-1000-8000-00805F9B34FB"

    private static let serviceNames: [UInt16: String] = [
        0x1800: "通用访问", 0x1801: "通用属性", 0x180A: "设备信息",
        0x180F: "电池", 0x180D: "心率", 0x1812: "HID",
        0x1820: "IP 支持", 0x180E: "电话提醒",
        0x1810: "血压", 0x1811: "提醒通知", 0x1813: "扫描参数",
        0x1814: "跑步速度与步频", 0x1815: "自动化 IO", 0x1816: "骑行速度与踏频",
        0x1818: "骑行功率", 0x1819: "位置导航", 0x181A: "环境传感",
        0x181B: "身体成分", 0x181C: "用户数据", 0x181D: "体重秤",
        0x1821: "室内定位", 0x1822: "脉搏血氧", 0x1823: "HTTP 代理",
        0x1824: "传输发现", 0x1825: "对象传输", 0x1826: "健身机",
        0x1827: "网状配网", 0x1828: "网状代理", 0x1829: "重连配置",
        0x183A: "胰岛素输注", 0x183B: "二进制传感器", 0x183C: "应急配置",
        0xFFE0: "串口服务（常见）", 0xFFF0: "串口服务（常见）",
    ]

    private static let characteristicNames: [UInt16: String] = [
        0x2A00: "设备名", 0x2A01: "外观", 0x2A02: "外设隐私标志",
        0x2A03: "重连地址", 0x2A04: "首选连接参数", 0x2A05: "服务变更",
        0x2A06: "提醒级别", 0x2A07: "Tx 功率", 0x2A08: "日期时间",
        0x2A19: "电池电量", 0x2A23: "系统 ID", 0x2A24: "型号",
        0x2A25: "序列号", 0x2A26: "固件版本", 0x2A27: "硬件版本",
        0x2A28: "软件版本", 0x2A29: "制造商", 0x2A2A: "认证信息",
        0x2A2B: "当前时间", 0x2A2C: "磁偏角",
        0x2A37: "心率测量", 0x2A38: "身体传感器位置", 0x2A39: "心率控制点",
        0x2A50: "PnP ID", 0x2A56: "数字", 0x2A57: "数字输出",
        0x2A58: "模拟", 0x2A59: "模拟输出",
        0x2A67: "位置与速度",
        0x2A6C: "海拔", 0x2A6D: "气压",
        0x2A6E: "温度", 0x2A6F: "湿度",
        0x2A7E: "有氧心率下限", 0x2A7F: "有氧阈值",
        0xFFE1: "串口收发（常见）", 0xFFE2: "串口收发（常见）",
        0xFFF1: "串口收发（常见）", 0xFFF2: "串口收发（常见）",
    ]

    private static func lookup(_ value: UInt16) -> String? {
        serviceNames[value] ?? characteristicNames[value]
    }

    /// 返回 UUID 的中文名；不认识的标准短码返回 "0xXXXX"，128 位自定义返回 "自定义"。
    /// 支持 CoreBluetooth 返回的全部形式：16 位 "180A"、32 位 "0000180A"、
    /// 128 位标准基址 "0000180A-0000-1000-8000-00805F9B34FB"。
    static func name(for uuid: CBUUID) -> String {
        let s = uuid.uuidString.uppercased()
        // 16 位短形式（真机上标准 UUID 就是这个形式）
        if s.count == 4, let value = UInt16(s, radix: 16) {
            return lookup(value) ?? "0x\(s)"
        }
        // 32 位短形式：0000XXXX 是 16 位短码的展开，其余是厂商 32 位 UUID
        if s.count == 8 {
            if s.hasPrefix("0000") {
                let short = String(s.suffix(4))
                if let value = UInt16(short, radix: 16) {
                    return lookup(value) ?? "0x\(short)"
                }
            }
            return "0x\(s)"
        }
        // 128 位标准蓝牙基址：0000XXXX-0000-1000-8000-00805F9B34FB，短码在第 5–8 位
        if s.hasSuffix(baseSuffix) {
            let short = String(s.dropFirst(4).prefix(4))
            if let value = UInt16(short, radix: 16) {
                return lookup(value) ?? "0x\(short)"
            }
        }
        return "自定义"
    }
}
