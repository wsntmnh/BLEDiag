# 蓝牙诊断 1.1.0 正式版 build 6 — 2026-12-22

正式版。检查修复版，不新增功能（AirPods 电量不可达、车易升已停，均不做）。

## 中等问题修复
- UUID 中文名：CoreBluetooth 返回标准 UUID 是 16/32 位短形式（"180A"/"0000180A"），
  旧代码只认 128 位形式且取错位（前 4 位 "0000"），真机上中文名从未显示、一律"自定义"。
  现三种形式都按 16 位短码查表；单测预期同步修正并新增短/长形式与错位表用例。
- 特征回调下标越界崩溃/串话：所有外设回调先核对身份（=== 当前连接/待连接外设），
  断开后迟到回调直接丢弃；重复 UUID 服务按对象身份区分，不再按 UUID 下标互相覆盖；
  旧连接迟到的断开/连接成功回调不能清掉或冒充新连接。
- 扫描与抓广播状态互相污染：两者互斥，切换先停旧扫描；发现回调只喂当前模式；
  连接时一并停掉两种扫描。
- 蓝牙关开后按钮状态恢复：蓝牙非 poweredOn 时复位扫描/抓广播/连接状态，
  重新打开后不再停在"停止扫描/停止抓广播"假状态。
- 连接超时+可取消+防连点：15 秒无响应自动取消并提示；连接中显示取消入口；
  连接中点其它设备/扫描/抓广播全部禁用，管理器层也拒绝第二个连接。
- 「停止读取」真正停剪贴板覆盖：取消后任务收尾不复制报告；断开中途同样不复制；
  自动扫描命令停止后也不再误报"扫描完成"。

## 低等问题修复
- 事件差量判定满 100 条后失效：事件带单调递增序号，读取全部/自动扫描按序号取新增，
  读取全部另按特征对象身份判定（重复 UUID 不冒充）。
- 写入分片：按 maximumWriteValueLength(MTU) 分片排队；有回包逐片等确认，
  无回包等 canSendWriteWithoutResponse/peripheralIsReady，整包不再被截断丢弃。
- 读取失败提示：状态栏提示 + 事件列表记"失败"（读取全部据此提前结束该特征等待）；
  发现特征失败、未连接读写订阅也都有提示。
- 广播列表上限：广播与扫描列表封顶 100（AirPods/目标置顶、弱信号挤掉）。
- UUID 名称表错位修正（按 Bluetooth SIG Assigned Numbers 核对）：
  1821 室内定位（健身机是 1826）、1827 网状配网/1828 网状代理（旧表互换）、
  2A6C 海拔/2A6D 气压（旧表误写 2A7E/2A7F，实为有氧心率下限/有氧阈值）、
  2A56 数字/2A57 数字输出/2A58 模拟/2A59 模拟输出（旧表整体错一位）、
  位置与速度改 2A67、删无此服务的 180C。
- 死代码清理：connectionState 改为 UI 实际读取（连接中横幅/禁用态）；
  删 serviceIndexByUUID、reportText、Advertisement.lastSeen、BLEEvent.time；
  pendingPeripheral 改为回调身份核对与超时/取消的依据。
- zh-Hans 本地化声明：knownRegions 加入 "zh-Hans" + zh-Hans.lproj/InfoPlist.strings
  （已验证打进 IPA；系统弹窗/摇一摇撤销显示中文）。

## 构建
- Actions 并行竞速：首轮 run 50857330459 success（同批 3 个排队被 GitHub 取消，
  非代码失败）；补 zh-Hans.lproj 后重打，胜出 run 50858785192 success，其余取消。
  含 build-for-testing 编译检查（单测只编译、未在模拟器运行）。
- 验证：zip 完整，Info.plist 二进制，bundle/display/version/build 正确
  （com.shidongliang.blediag / 蓝牙诊断 / 1.1.0 / 6），含 zh-Hans.lproj，
  无 CFBundleURLTypes，Mach-O arm64，未签名。IPA 1,638,556 字节。

## 交付
- ~/workspace/your_files/蓝牙诊断 1.1.0 正式版.ipa
- ~/workspace/your_files/BLEDiag-1.1.0.zip（内含同名 .ipa，防丢后缀）
