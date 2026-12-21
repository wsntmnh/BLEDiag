# 蓝牙诊断 1.0.4 build 5 — 2026-12-08

## 改动

抓广播（看耳机电量）。扫描页新增“抓广播”功能：

- 点“抓广播（看耳机电量）”，允许重复上报，记录每个外设的蓝牙广播厂商数据。
- AirPods 置顶显示，带绿色“AirPods”标记；显示厂商数据十六进制和解码出的电量（左/右/盒，带充电标志 ⚡）。
- 解码：Apple 厂商数据 0x004C 类型 0x07，第 10/11/12 字节分别是左/右/盒电量（低 4 位 0–10，×10 得百分比，0xF 表示未连接；bit7 表示正在充电）。原始十六进制也一并显示，方便对照验证。
- “复制广播报告”把抓到的广播（设备名、标识、信号、厂商数据、解码电量）复制到剪贴板，发给 Muse 分析。

起因：Ws 两次用“读取全部”扫 AirPods Pro，6AA50005 始终是 149（第一次 74×2+1 吻合是巧合），6.5 小时后重读纹丝不动，证明电量不在 GATT 里。电量在蓝牙广播的厂商数据里，iPhone 开盖弹窗和电池小组件读的就是广播。BLEDiag 之前只读 GATT，不抓广播，所以看不到电量。

## 构建

- Actions run 47943413115，success。未签名 IPA 1,627,236 字节。
- 验证：zip 完整，Info.plist 二进制，bundle/display/version/build 正确
  （com.shidongliang.blediag / 蓝牙诊断 / 1.0.4 / 5），无 CFBundleURLTypes，
  Mach-O arm64，未签名。

## 交付

- ~/workspace/your_files/BLEDiag-1.0.4-unsigned.ipa
- ~/workspace/your_files/蓝牙诊断 1.0.4.ipa
- ~/workspace/your_files/BLEDiag-1.0.4.zip（解压后是 .ipa，防丢后缀）
