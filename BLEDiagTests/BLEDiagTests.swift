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
}
