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

    func testKnownUUIDNames() {
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "1800")), "通用访问")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "180A")), "设备信息")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "2A26")), "固件版本")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "2A25")), "序列号")
        XCTAssertEqual(BLEUUIDNames.name(for: CBUUID(string: "FFE1")), "串口收发（常见）")
    }

    // MARK: - AirPods 0x07 广播电量解码

    private func ad(_ hex: String) -> Advertisement {
        Advertisement(
            peripheralID: UUID(),
            name: nil,
            rssi: -50,
            manufacturerData: HexUtils.data(fromHex: hex)
        )
    }

    func testAirPodsBatteryRealPro2() {
        // 真机 AirPods Pro 2 广播（含 4C 00 公司 ID）：状态 0x0B，电量 0x53，充电 0x8F。
        // 0x20 未置位 → 主耳为右；高半字节 5=左 50%，低半字节 3=右 30%，盒半字节 F=未知。
        let ad = ad("4C0007190114200b538f10000848273aff815e50000000261e7bfab684")
        XCTAssertEqual(ad.airPodsBattery, "左 50% · 右 30% · 盒 —")
    }

    func testAirPodsBatteryChargingAndCase() {
        // 状态 0x00（主耳为右），电量 0xA8（低 8=主耳 80%，高 A=副耳 100%），
        // 充电 0x60 = 副耳充电(0x20)+盒充电(0x40)，盒电量低半字节 0。
        let ad = ad("4C00071901242000A860020000000000000000000000000000000000000000")
        XCTAssertEqual(ad.airPodsBattery, "左 100%⚡ · 右 80% · 盒 0%⚡")
    }

    func testAirPodsBatteryRejectsNonAirPods() {
        let ad = ad("4C00101901242000A860020000000000000000000000000000000000000000")
        XCTAssertNil(ad.airPodsBattery)
    }
}
