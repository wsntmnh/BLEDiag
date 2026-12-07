# 蓝牙诊断 1.0.0 build 1 — 2026-12-07

## 背景

Ws 发来车易升小程序链接（#小程序://车易升编程/Us5fBfpdsE7GwPg），问能不能单独做一个 IPA。
查证后结论：小程序本身无法直接转 IPA，核心功能依赖厂商的蓝牙 OBD 盒子
（专有蓝牙协议）+ 厂商服务器（车架号授权、刷写数据下发），没有公开 SDK /
开放平台 / 蓝牙协议文档。

Ws 回复硬件已购买、服务已购买，并发来小程序“工具升级”页截图：
蓝牙名 CheYiShengH、蓝牙地址 C34B88B6-13E9-8744-4DA1-1CD802…、
工具编号 50110136353154465d5b1439、型号 CVS-8132H2、版本 2.9。
这张图只说明盒子身份，没有协议。Ws 同意先做诊断工具探路。

## 本版功能（1.0.0 build 1）

- 扫描：列出附近蓝牙外设，CheYiShengH 置顶，带 RSSI 信号强度。
- 连接：点设备名连接，自动发现全部服务和特征。
- 服务/特征：UUID、中文名（常见标准 UUID 查表）、读写/通知属性、
  当前值（十六进制 + ASCII）。
- 特征详情：读取、订阅通知、写十六进制（有风险提示）。
- 收到的数据：通知/读取回来的值，最新在前，最多保留 100 条。
- 复制报告：一键复制整份服务/特征报告（纯文本），发给 Muse 分析。

只做诊断，不猜协议，不主动刷写。

## 技术

- SwiftUI + CoreBluetooth，iOS 17+，Swift 5.0，无第三方依赖。
- 源文件：BLEDiagApp.swift、ContentView.swift、BluetoothManager.swift、HexUtils.swift。
- 权限：NSBluetoothAlwaysUsageDescription = "扫描并连接蓝牙设备，查看蓝牙服务"。
- Bundle ID：com.shidongliang.blediag；显示名：蓝牙诊断；图标：蓝牙符号（蓝底）。
- 从 Compass 项目克隆（fileSystemSynchronizedGroups 结构），改名 + 替换源码。
- 单元测试：HexUtils（十六进制互转、ASCII）、BLEUUIDNames（标准 UUID 查表）。

## 构建

- GitHub 仓库：wsntmnh/BLEDiag（公开，main 分支）。
- 构建脚本：~/workspace/custom-connectors/custom.github/bin/blediag_api.py
  （由 compass_api.py 复制改名）。
- Actions run 47827382337，success。未签名 IPA 1,578,418 字节。
- 验证：zip 完整，Info.plist 二进制，bundle/display/version/build 正确，
  无 CFBundleURLTypes，Mach-O arm64，Assets.car 1.4M（含新图标），
  LaunchScreen 已编译。

## 交付

- ~/workspace/your_files/BLEDiag-1.0.0-unsigned.ipa
- ~/workspace/your_files/蓝牙诊断 1.0.0.ipa

## 下一步

Ws 用法：盒子通电（不用接车）→ 打开 App → 开始扫描 → 点 CheYiShengH
连接 → 点“复制报告”发给 Muse。
拿到报告后分析盒子开放的通道：如果是标准串口通道（0xFFE0/0xFFF0 之类），
有路往下走；如果是全自定义，需要抓一次小程序真实刷写的蓝牙数据才能反推。
即使蓝牙这头通了，服务器授权（车架号 + 刷写数据下发）仍是另一堵墙，
完整替代仍不确定。
