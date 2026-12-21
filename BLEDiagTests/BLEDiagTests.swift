// BLEDiagTests.swift — unit tests for the 蓝牙诊断 app.
// Only pure helpers are tested here; live Bluetooth needs a real device.
import CoreBluetooth
import XCTest
@testable import BLEDiag

final class BLEDiagTests: XCTestCase {
    func testHexString() {
        XCTAssertEqual(HexUtils.hexString(from: Data([0x01, 0x02, 0xAB])), "01 02 AB")
        XCTAssertEqual(HexUtils.hexString(from: Data()), "")
    }

    func testDataFromHex() {
        XCTAssertEqual(HexUtils.data(fromHex: "0102AB"), Data([0x01, 0x02, 0xAB]))
        XCTAssertEqual(HexUtils.data(fromHex: "01 02 AB"), Data([0x01, 0x02, 0xAB]))
        XCTAssertEqual(HexUtils.data(fromHex: "0x01 0x02"), Data([0x01, 0x02]))
        XCTAssertNil(HexUtils.data(fromHex: "010"))       // 奇数位
        XCTAssertNil(HexUtils.data(fromHex: "ZZ"))        // 非法字符
        XCTAssertNil(HexUtils.data(fromHex: ""))          // 空
    }

    func testHexRoundTrip() {
        let data = Data([0x00, 0x7F, 0x80, 0xFF, 0x12, 0x34])
        XCTAssertEqual(HexUtils.data(fromHex: HexUtils.hexString(from: data)), data)
    }

    func testAsciiString() {
        XCTAssertEqual(HexUtils.asciiString(from: Data("CheYiShengH".utf8)), "CheYiShengH")
        XCTAssertEqual(HexUtils.asciiString(from: Data([0x01, 0x41, 0x00])), ".A.")
    }

    /// CoreBluetooth 返回标准 UUID 时是 16 位短形式（"180A"），中文名必须按短形式命中。
    /// 旧实现只认 128 位形式，这组预期在旧代码下全部得到“自定义”。
    func testKnownUUIDNamesShortForm() {
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "1800")), "通用访问")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "180A")), "设备信息")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "180F")), "电池")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "2A19")), "电池电量")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "2A26")), "固件版本")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "2A25")), "序列号")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "FFE1")), "串口收发（常见）")
    }

    /// 32 位短形式与 128 位标准基址形式也要命中同一张表。
    func testKnownUUIDNamesLongForms() {
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "0000180A")), "设备信息")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "00002A26-0000-1000-8000-00805F9B34FB")), "固件版本")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "00001800-0000-1000-8000-00805F9B34FB")), "通用访问")
    }

    /// 名称表错位修正（按 Bluetooth SIG Assigned Numbers）：
    /// 1821 是室内定位（健身机是 1826）；1827 网状配网 / 1828 网状代理（旧表互换）；
    /// 海拔 2A6C / 气压 2A6D（旧表误写 2A7E/2A7F，那是有氧心率下限/有氧阈值）；
    /// 数字 2A56 / 数字输出 2A57 / 模拟 2A58 / 模拟输出 2A59（旧表整体错一位）；
    /// 位置与速度是 2A67；180C 无此标准服务。
    func testCorrectedUUIDNames() {
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "1821")), "室内定位")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "1826")), "健身机")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "1827")), "网状配网")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "1828")), "网状代理")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "2A6C")), "海拔")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "2A6D")), "气压")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "2A7E")), "有氧心率下限")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "2A7F")), "有氧阈值")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "2A56")), "数字")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "2A57")), "数字输出")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "2A58")), "模拟")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "2A59")), "模拟输出")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "2A67")), "位置与速度")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "180C")), "0x180C")
    }

    func testUnknownUUIDNames() {
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "1234")), "0x1234")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "12345678")), "0x12345678")
        XCTAssertEqual(
            BLEUUIDNames.name(for: CBUUID(string: "6AA50005-0000-0000-0000-000000000000")),
            "自定义"
        )
    }
}
