# 蓝牙诊断 1.0.1 build 2 — 2026-12-07

## 改动

Ws 在探盒子协议时输十六进制不方便，要求做一键发送版本。
特征详情页（可写特征）新增“快捷发送”区，点一下就发：

- ATZ 复位（41545A0D）
- ATI 版本（4154490D）
- ATE0 关回显（415445300D）
- ATSP0 自动协议（41545350300D）
- 0100 支持项目（303130300D）
- 0902 读车架号（303930320D，需接车）

手动输十六进制的输入框保留。

## 构建

- Actions run 47832001837，success。未签名 IPA 1,582,869 字节。
- 验证：zip 完整，Info.plist 二进制，bundle/display/version/build 正确
  （com.shidongliang.blediag / 蓝牙诊断 / 1.0.1 / 2），无 CFBundleURLTypes，
  Mach-O arm64。

## 交付

- ~/workspace/your_files/BLEDiag-1.0.1-unsigned.ipa
- ~/workspace/your_files/蓝牙诊断 1.0.1.ipa

## 待探

- 往 2C00 一键发 ATZ，看 2C01 回什么（2C01 已订阅，心跳 80 80 正常）。
- 若不回 AT，盒子用自定义二进制协议，需抓小程序真实操作数据。
