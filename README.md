# 蓝牙诊断 BLEDiag — iOS 蓝牙诊断工具

Native SwiftUI 蓝牙诊断工具，使用 CoreBluetooth。

## 用途

为车易升 OBD 盒子（蓝牙名 CheYiShengH，型号 CVS-8132H2）探路：
先摸清盒子对外开放了哪些蓝牙服务和通道，再决定能不能做独立 App。

## 功能

- **扫描**：列出附近的蓝牙外设，CheYiShengH 置顶显示，带信号强度。
- **连接**：点设备名连接，自动发现全部服务和特征。
- **服务/特征**：每个服务、特征显示 UUID、中文名（常见标准 UUID）、读写/通知属性、当前值（十六进制 + ASCII）。
- **读取/订阅**：点特征可读取当前值，或订阅通知看盒子主动发来的数据。
- **写十六进制**：可向可写特征发送十六进制数据（仅在明确知道指令含义时用）。
- **复制报告**：一键复制整份服务/特征报告，发给 Muse 分析。

只做诊断，不猜协议，不主动刷写。数据不离开设备（复制报告是用户自己操作）。

## Build

GitHub Actions（`.github/workflows/build-ipa.yml`）在 macOS runner 上构建未签名 IPA：

```bash
python3 blediag_api.py build-ipa --public   # via the registered custom.github credential
```

用 Sideloadly / AltStore 自签安装未签名 IPA。

## Version

1.1.0 正式版 (build 6). Bundle ID `com.shidongliang.blediag`，显示名 蓝牙诊断。
