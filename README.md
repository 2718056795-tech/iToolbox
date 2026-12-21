# iToolbox · iPhone 开发版

适用于 **iOS 17.0 及以上的 iPhone**。用 Swift、SwiftUI、Swift Charts 与 SF Symbols 实现。iOS 26 起使用系统 Liquid Glass，旧系统使用原生导航和控件。免费、无广告、无需应用账号。目标设备为 iPhone 15 Pro Max，**iOS 27.3 及具体充电器仍待真机验证**。

[下载 dev 开发构建](https://github.com/2718056795-tech/iToolbox/actions/workflows/dev.yml?query=branch%3Adev) · [49 项进度和限制](FEATURES.md) · [开源许可与改动](Resources/Legal/NOTICE.txt)

总览展示充电输入、充电头识别、实时网速与热状态。点击卡片可进详情，右上角齿轮可设置外观和首页卡片。充电页有历史、对比与报告，网络页可主动检测，硬件页可同步查看五分钟曲线。工具页提供无线 U 盘、按大小压缩、格式转换、蓝牙扫描和 NFC 标签。

## 通过链接导入 LiveContainer

在 LiveContainer 的应用列表点「＋」，选择从链接导入，粘贴下面的完整地址。无需登录 GitHub 或解压。

```text
https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Downloads/iToolbox-compatible.ipa
```

这是 [38e9acc 的兼容版开发构建](https://github.com/2718056795-tech/iToolbox/actions/runs/50813756339)，仅在手动更新文件时更换。未签名、无扩展，仍需 LiveContainer 本身已配置好运行环境。SHA-256 为 `7fd4e164b3ac8faa22ed9de086bc22b9de45b5bc47211f98d61fa4cd927eed3f`。

## 用 Windows 下载并侧载

1. 在浏览器登录 GitHub，打开上面的开发构建，选中 dev 分支对应提交的成功任务。在页面下方的 Artifacts 下载所需 ZIP。构建有保留期，过期后需要重新构建。应用本身无需 GitHub 账号。
2. 在 Windows 解压外层 ZIP，保留里面的 .ipa 文件。若要校验，在 PowerShell 运行 `Get-FileHash .\iToolbox-compatible.ipa -Algorithm SHA256`，与该次任务 build-logs 中 compatible.log 末尾的 SHA-256 对照。
3. 通过 iCloud Drive 等自选方式把 IPA 放进 iPhone 的“文件”。未签名 IPA 不能直接点击安装。
4. **LiveContainer + SideStore 合体版建议选 iToolbox-compatible**。在 LiveContainer 的应用列表点添加，选择 IPA，按当前版本的签名或运行配置导入，启动 iToolbox。无需另装扩展。容器共享宿主权限，私有传感器、蓝牙或局域网可能受限。可用同一兼容包在 SideStore 内通过“我的 App”添加并独立重签，用来区分容器限制与系统限制。
5. **独立安装并保留系统显示选 iToolbox-standalone**。主应用和小组件都要签名，签名器必须保留扩展、正确改写标识，并能匹配下文的 App Group 和 NFC 权限。若提示移除扩展、描述文件不匹配或当前账号不支持这些能力，请改用兼容版。按系统提示处理开发者模式和信任，使用个人签名时注意有效期和刷新。

| 能力 | compatible | standalone |
|---|---|---|
|前台监测、历史、媒体和局域网传输、BLE|支持，受系统/容器权限影响|支持，受系统权限影响|
|充电头、输入电流和多区域温度|取决于系统暴露的私有数据|同样无法保证|
|NFC NDEF 读写|仅显示限制说明|需真机、兼容标签和 NFC 权限|
|锁屏、灵动岛、桌面小组件|无扩展|需保留 WidgetKit 扩展，灵动岛还需要支持的机型|

## 真机优先检查

- 首先打开总览或充电页的“充电头识别”，展开“来源与诊断”。用有线 PD 充电头记录能看到的字段名、来源和单位。**输入功率**来自同一时刻手机接口电压与电流，**协商上限**来自当前协商，**最高公布档**只取本端口提供的档位。三者可以不同，不能据此推出整机额定功率或品牌。
- 充电头页参照 MiniWatts，依次显示输入与上限、握手、档位、实时输入电源轨及线材连接信息。上报功率仅读 Watts 字段。握手信息包括名称、制造商、型号、序列号、来源、功率等级、协商档位与连接方式。充电头序列号仅在本页前台显示，不存入历史或分享。线路电阻为整体路径估算，电流至少 0.15 A 时可用单次压降粗估，稳定后至少 24 个不同的连续有效样本、电流跨度至少 0.25 A 才尝试拟合。
- 更换充电头、反复拔插、改用无线供电，留意身份和手动备注是否清空。缺字段显示“—”。没有可靠的厂商和型号时显示“未识别品牌与型号”，可读的档位仍保留。无系统断连事件、档位相同且身份均缺失的快速更换可能无法区分。温度区位按名称归组，机内位置只是示意。
- 连续保持前台，观察输入曲线和有效时长。熄屏或切后台后返回，旧段应归档，曲线不跨间隔连接。使用两个不同备注做充电器对比，或固定充电头并给不同线材标注名称和使用负载。报告分享前可预览，默认隐藏充电时间、身份、线材和备注。
- 分别在 VPN 开关、切网和断网重连后查看双向速率。仅在愿意消耗流量时运行测速。检查失败或无重叠样本时是否留空。
- 用受信任的 Wi-Fi 将 Windows 与 iPhone 连到同一 IPv4 子网。在无线 U 盘页选文件、开启会话，在浏览器输入手机显示的完整 HTTP 地址和 8 位码。双向传一份测试文件并核对，手机接收的副本要在离页前手动保存。停止会话后确认旧码不能再用。
- 用非敏感样本检查压缩上限、转换格式和原件是否保留。检查蓝牙拒绝授权、允许授权及离页停止。独立版仅用自己的可写 NDEF 标签测试，覆盖前核对确认页，写入后重新读取。
- 在设置中更改卡片顺序、切换深浅色，重新打开验证。独立版按需打开实时活动、开启组件更新后再从桌面添加小组件。切后台查看暂停状态。反馈故障时请不要上传 IP、访问码、凭据、序列号、个人备注或未经检查的截图。

## 数据、权限与采样边界

- 默认本地处理，无分析 SDK。约每秒前台采样，进入后台停止，超过 3 秒的间断不积分。功率以梯形法积分，平均值按有效时长加权。仅保留最近 100 段监测，自动检查点约 30 秒一次，意外退出可能损失末段。放电估算需自行填写电池额定 Wh，受电量取整、老化等因素影响。
- 私有 IOKit/IOHID 符号动态加载并隔离在 App/Power，未授予额外系统权限。系统升级或容器限制可能导致数据缺失、数值异常甚至无法运行。仅供侧载测试，不适合 App Store 上架。
- 网络按物理接口统计整机读数，使用十进制 MB/s，不创建 VPN，不使用代理控制接口。切网、重连或接口计数异常会重新取基线。10 秒内双向达到 50 MB 时前台提醒。无线热点、特殊接口等可能影响统计。
- 只有主动查询时才向 ipinfo.io 和 v6.ipinfo.io 请求出口信息，第三方会看到请求来源地址，地区及运营商可能属于代理。变化记录只保存在本机，最多 20 条，可清除。测速和 Wi-Fi 检测会访问 speed.cloudflare.com。测速请求体和响应负载约 12 MB，协议开销另计。使用 HTTPS 请求耗时，结果也受 DNS、TLS、代理及服务器影响。
- 无线 U 盘按需使用本地网络权限。HTTP 明文，仅在可信网络使用。每次会话 10 分钟，离页、后台、手动停止或 8 次错码即停止。每方向最多 32 个、合计 256 MiB，单个最多 64 MiB。接收文件分目录存放，不自动覆盖或再次分享。
- 文件和照片通过系统选择器获取，按用户操作保存输出。iCloud 原件可能由系统下载。重命名、未超上限的原件副本及实况视频等可能保留元数据，分享前自行检查。图片转码长边最多 6144 像素，PDF 转 PNG 长边最多 2400 像素，实况需要能读取配对视频。目标过小、编码不支持或空间不足时可能无法导出。
- 仅开始扫描后申请蓝牙权限。信号强度与环境有关，无法准确推算距离。NFC 仅读写 NDEF，网址不会自动打开。独立版组件快照和实时活动默认关闭，开启后会在系统界面显示电量、输入和更新时间。系统决定实际刷新时机，应用不在后台连续采样。

## 复现构建

开发工作在 dev 分支进行，Actions 只在 dev 推送或该分支手动运行时构建，不创建 Release。当前 CI 选择 Xcode 26.3、iOS 26.2 SDK，Swift 5 语言模式。早期开发构建也使用过 Xcode 26.6、iOS 26.5 SDK。工程由 XcodeGen 生成，无第三方运行时包依赖。

```bash
git clone --branch dev --single-branch https://github.com/2718056795-tech/iToolbox.git
cd iToolbox
# macOS，先选好 Xcode 26.3 或兼容的新版本
brew install xcodegen
swift test
./scripts/build.sh compatible
./scripts/build.sh standalone
./scripts/navigation.sh
```

IPA 和日志保存在 dist。构建脚本还会检查 ZIP、资源、签名材料缺失、最低版本和扩展结构。导航测试需要 Xcode 已安装可用的 iOS 模拟器。Linux 仅能运行纯逻辑的 `swift test`。不要提交个人签名、描述文件或密钥。

如需自行签名，运行 `xcodegen generate --spec standalone.yml`，在 Xcode 打开生成的 iToolbox.xcodeproj。将项目级 BASE_ID 改为自己的唯一标识，为两个 target 选择同一开发团队。主应用使用 BASE_ID，扩展使用 BASE_ID 加 .widget。两者加入同一 group.前缀加 BASE_ID 的 App Group，主应用开启 NFC Tag Reading，签名描述文件需包含 TAG。若通过其他侧载工具改写标识，也要确保两份 Info.plist 中的 SharedGroup 与实际授权一致。签名能力受开发账号和工具限制。

## 许可

本项目使用 [Apache License 2.0](LICENSE)。[MiniWatts、SystemInfoKit、Cloudflare speedtest 的版本、归属和改动](Resources/Legal/NOTICE.txt)及对应许可随应用打包，可在设置中查看。
