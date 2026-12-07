# 蓝牙诊断 1.0.3 build 4 — 2026-12-08

## 改动

读取全部并复制。已连接页新增“读取全部并复制”按钮：

- 把每个可读特征都读一遍（按服务顺序，每个最多等 1 秒回包，超时就记失败继续下一个）。
- 读完把带值的完整报告复制到剪贴板，附“报告已复制”提示。
- 可随时点“停止读取”中断。
- 报告里带值的行现在附 ASCII（可读文本如设备信息里的型号、固件版本直接能看）。

起因：Ws 用蓝牙诊断扫 AirPods Pro，想把私有服务（6AA50001–6AA5000A 等）的值一次读全发来分析，不用一个一个点读。AirPods 没有标准电池服务 0x180F，电量只能从苹果私有特征里找。

## 构建

- Actions run 47866513113，success。未签名 IPA 1,604,968 字节。
- 验证：zip 完整，Info.plist 二进制，bundle/display/version/build 正确
  （com.shidongliang.blediag / 蓝牙诊断 / 1.0.3 / 4），无 CFBundleURLTypes，
  Mach-O arm64。

## 交付

- ~/workspace/your_files/BLEDiag-1.0.3-unsigned.ipa
- ~/workspace/your_files/蓝牙诊断 1.0.3.ipa
- ~/workspace/your_files/BLEDiag-1.0.3.zip（解压后是 .ipa，防丢后缀）
