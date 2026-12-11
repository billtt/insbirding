# 开发说明 / Development guide

本文描述源码结构、构建条件、模型资产、测试和运行约束。面向使用者的功能介绍见 [README](../README.md)。所有命令均从仓库根目录执行；设备编号、签名团队、照片目录及网络地址由开发者在本机指定。

This guide covers the source tree, builds, model assets, tests and runtime constraints. Run commands from the repository root and supply your own signing team, device identifiers, photo paths and network addresses. Model weights and private test data are not included in Git.

## 源码结构 / Source tree

| 目录 | 内容 |
| --- | --- |
| `App/` | SwiftUI 界面、FTP 服务、照片导入、本地 Core ML 推理和识别队列 |
| `Core/` | 分批、EXIF、候选排序、记录导出、多鸟去重与空闲跟随规则 |
| `Tests/` | Swift Package 测试；仅使用合成元数据和测试记录 |
| `AppTests/` | 照片处理、记录保存与批次删除测试 |
| `UITests/` | 界面回归测试；部分场景需要另行准备测试数据 |
| `tools/` | 模型转换、FTP 验证、合成 EXIF 生成及开发工具 |
| `server/` | 历史 Mac 参考推理实现，仅用于研究对照，当前 App 不调用 |
| `project.yml` | XcodeGen 项目定义 |
| `InsBirding.xcodeproj/` | 可直接打开的 Xcode 项目与共享 scheme |

`work/`、`outputs/`、构建产物、Python 环境、模型权重、照片及设备备份仅在本地保存，均不提交。不要将真实照片或完整 EXIF 当作公开测试夹具。

## 构建 / Build

需要 macOS、带 Swift 6 工具链的 Xcode，以及 iOS / iPadOS 17 或更新版本的 SDK 和目标设备。项目中的 Swift Package 使用 Swift tools 6.0；App 使用 Swift 5 语言模式。重新生成项目时另需 XcodeGen。

```sh
swift test
# 修改 project.yml 后才需要重新生成；仓库已包含 Xcode 项目。
xcodegen generate
open InsBirding.xcodeproj
```

在 Xcode 的 Signing & Capabilities 中选择自己的开发团队，并按需使用唯一 Bundle Identifier。默认开发 Bundle Identifier 为 `app.insbirding.debug`，仓库不保存个人签名团队或设备编号。修改可生成的项目设置时，以 `project.yml` 为准。

不签名的编译检查：

```sh
xcodebuild -project InsBirding.xcodeproj -scheme InsBirding \
  -configuration Debug -destination 'generic/platform=iOS' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

A clean checkout can build the source and run the core tests. Recognition requires the separately prepared assets below; the app reports missing models explicitly and does not fall back to a Mac or cloud service. Python and ExifTool are development tools, not runtime dependencies of the iOS app.

## 模型与资产 / Models and assets

### 当前推理链路

JPEG / PNG → 朝向校正 → YOLO 找鸟 → 每只鸟独立裁剪 → BioCLIP 分类 → 多鸟去重 → 记录与界面。

| 项目 | 当前实现 |
| --- | --- |
| 分类模型 | [Imageomics BioCLIP 2.5 ViT-H/14](https://huggingface.co/imageomics/bioclip-2.5-vith14) |
| 上游修订 | `6e3d04e3d6522012c88181085c5ae666e14c45cd` |
| 鸟类候选集合 | 10,785 个全球鸟类条目；当前未应用地区过滤 |
| 分类输入 | RGB，224 × 224，按 CLIP 均值和标准差归一化 |
| 分类计算 | Core ML FP16，CPU + Neural Engine |
| 检测模型 | [Ultralytics YOLO26s](https://docs.ultralytics.com/models/yolo26/) |
| 检测配置 | 960 × 960，FP16，end-to-end 输出，COCO bird 类，阈值 0.25 |
| 检测计算 | Core ML 自动选择计算设备 |
| 裁剪 | 等比补边后还原坐标，每框增加 15% 边缘，并分别分类 |

App 从自己的 Documents 目录读取以下资产：

```text
LocalBirding/
  Models/
    BioCLIPBirds.mlmodelc/
    BirdDetector960.mlmodelc/
    bird_labels.json
```

模型及标签约需 1.3 GB 存储空间，不随 Git 仓库分发。首次加载或系统编译可能花费数十秒，期间收到的照片会保存并排队。模型准备失败必须明确显示错误。

### 转换工具的前置条件

`tools/convert_bioclip_coreml.py` 转换真实的官方视觉编码器，并将鸟类文本向量整合进分类器。它不是从零自动准备全部资产的安装程序，目前要求以下本地输入：

```text
work/model/open_clip_config.json
work/model/open_clip_model.safetensors
work/bird_embeddings.npy
work/bird_names.json
work/ebird-en.json
work/ebird-zh.json
outputs/name_crosswalk.json
```

向量、鸟类名称、标签顺序必须严格一致；不能将来自其他模型或不同词表的向量直接混用。鸟类向量为按分类顺序排列的 `D × N` 数组；标签列表顺序必须对应输出 logits。以上研究资产及自动生成它们的完整流程尚未随仓库发布，需要开发者自行准备和核对。英文、中文名称及 eBird 对照表也应记录各自的数据版本。

转换环境使用独立 Python 环境，需要 `torch`、`torchvision`、`open_clip_torch`、`safetensors`、`numpy`、`Pillow`、`coremltools`；检测导出另需 `ultralytics`。现有脚本尚未提供统一锁定的 Python 依赖文件；不要把 `server/requirements.txt` 中的历史版本备注当成一键安装清单。

```sh
python3 -m venv work/coreml-venv
# 在独立环境中安装相互兼容的上述转换依赖，并先准备输入资产。
work/coreml-venv/bin/python tools/convert_bioclip_coreml.py
xcrun coremlcompiler compile work/coreml/BioCLIPBirds.mlpackage work/coreml
```

`INSBIRDING_ASSETS` 可覆盖资产根目录，默认是当前仓库。分类转换结果写入 `work/coreml/`。

检测导出：

```sh
# 先自行准备官方 yolo26s.pt 权重。
work/coreml-venv/bin/python tools/refine_local_detector.py \
  --weights work/local-pipeline/yolo26s.pt
```

可重复提供 `--photo` 显式指定获准使用的对比图片；未提供时只导出模型，不扫描照片目录。导出后使用 `coremlcompiler` 编译，并将对应模型命名为 `BirdDetector960.mlmodelc`。`tools/prepare_local_detector.py` 为较早的 640 输入对比实验，不能替代当前 960 输入的 App 模型。

将上述三个资产安装到 App 的 `Documents/LocalBirding/Models`。更新 App 或模型前，取得设备数据备份授权并完整备份照片和记录；复制资产时不要使用会清空容器的选项。不要将真实用户容器用作可清空的测试目录。

## 测试 / Testing

### 核心规则与合成 EXIF

```sh
python3 tools/generate_test_fixtures.py
swift test
```

EXIF 夹具完全由代码合成，包含虚构时间、相机标识与连拍计数，以及明确的测试坐标。保留三批 13 / 10 / 11 张的计数、亚秒、重复传输文件后缀、截断输入和大小端 GPS 解析覆盖，不包含照片像素、个人拍摄地点或真实设备序列号。

### FTP

独立地址检查不需要相机或照片：

```sh
mkdir -p work/ftp-test
xcrun swiftc -parse-as-library App/FTPReceiver.swift \
  tools/test_ftp_addresses.swift -o work/ftp-test/address-tests
work/ftp-test/address-tests
```

协议检查使用独立的接收目录和测试口令。在一个终端启动 harness，在另一个终端运行测试；不要与 App 的真实接收服务混用：

```sh
xcrun swiftc -parse-as-library App/FTPReceiver.swift \
  tools/ftp_harness.swift -o work/ftp-test/harness
work/ftp-test/harness work/ftp-test/inbox
```

```sh
python3 tools/test_ftp.py work/ftp-test/inbox
```

测试覆盖实际 PASV 地址、EPSV、账号校验、接收文件类型、路径处理与中断清理。`tools/replay_local_ftp.py --help` 可查看如何将显式指定目录中的 JPEG 重放到开发设备；该操作会向目标 App 导入照片。

### App 与界面

```sh
xcodebuild -project InsBirding.xcodeproj -scheme InsBirding \
  -destination 'platform=iOS Simulator,id=SIMULATOR_ID' \
  -derivedDataPath build-simulator -only-testing:InsBirdingAppTests test
```

将 `SIMULATOR_ID` 替换为本机模拟器编号。`AppTests` 使用临时目录及合成图片。部分 `UITests` 仍引用开发时约定的样本名称和已有识别记录，需要在独立模拟器中准备相应测试数据；私人照片不随仓库分发，因此不能声称全套 UI 测试在空白 checkout 上直接通过。模拟器 UI 检查不能代替真机 BioCLIP 推理验证。

DEBUG 参数包括 `--start-receiver`、`--isolated-receiver-test`、`--benchmark-bioclip`、`--benchmark-photos`、`--test-idle-follow`。基准测试要求额外本地资产；这些入口不出现在日常设置界面。不要在真实记录上自动运行删除测试。

## 数据与交互约定 / Behavior and records

- 一次快门连拍为一批；相邻两次快门即使拍同一只鸟，也分为两批。利用 Sony 序列计数、文件编号、拍摄日期与相机标识推导批次；不使用网络到达间隔猜测。缺少元数据时先按单张归组，提供手动合并、拆分。
- 自动代表照片为拍摄顺序中第一张 Top-1 相对分数严格大于 80% 的照片；没有则取最高分，平分取较早照片。其余照片仍会处理。
- 鸟名、代表照片和目标鸟框独立保存。晚到照片、新结果和更换检测器不能覆盖手动选择；鸟框去重时映射旧目标引用。
- 候选按分数降序，显示至累计分数首次达到 95%，保留已选名字；完整 Top-5 仍保存在 JSON 中。分数不是校准概率。
- 无操作 10 秒后，新批次可自动显示；用户触摸或正在操作时不切换，按选定拍摄日期限制跟随范围。
- 删除需确认具体批次。确认后批次若又追加照片，需要重新确认；记录写入失败时不删照片文件。
- 原图在 `Documents/Photos/`，记录在 `Documents/records.json`。CSV 每批一行，JSON 保存全批照片信息、鸟框、候选及选择；导出不包含图像像素。
- 拍摄时间、时区及 GPS 来自照片；缺失时留空，不用接收时刻或手机所在地替代。批次数和检测框数不能作为鸟的个体数。
- CSV 可用于后续 RAW 匹配和清单整理，但不是直接可导入 eBird 的模板。RAW 文件匹配须结合文件名与拍摄时间，App 不自动删除 RAW。

## 网络与后台 / Networking and background execution

FTP 默认为端口 `2121`、用户名 `1`、初始密码 `1`；密码可在设置中修改。使用普通 FTP、被动模式、目录 `/`，相机启用自动传输并在 RAW+JPEG 时只传 JPEG。首次需要允许本地网络访问；协议不提供传输加密，适用于可信本地网络。

App 在所有可用接口监听；地址列表枚举 Wi-Fi 和热点桥接接口，不把蜂窝或 VPN 地址作为相机连接地址。前台定期刷新，PASV 回复使用当前控制连接的实际本机 IPv4 地址；EPSV 同样支持。不硬编码个人热点地址，且相机自己的客户端 IP 不是 FTP 服务器 IP。

同一路由器下的相机传输已做真机验证。热点地址与 PASV 修复已通过地址规则及 Mac 协议测试，但相机通过 iPhone 个人热点的完整传输仍需实测，不能用普通局域网测试代替。

FTP 开启期间禁用自动锁屏。手动锁屏或切到后台仍可能被系统挂起；回前台后继续处理已保存的队列。普通 Live Activity 不授予持续执行权限。iOS / iPadOS 26 起的 `BGContinuedProcessingTask` 可用于继续已启动、有完成条件并报告真实进度的任务，但不能保证无限期等待新照片，当前 App 尚未接入。见 [Apple 后台任务文档](https://developer.apple.com/documentation/BackgroundTasks/performing-long-running-tasks-on-ios-and-ipados)及 [后台执行限制](https://developer.apple.com/forums/thread/685525)。

## 验证范围 / Validation scope

历史真机测试使用 56 张已标注裁剪图，隔离检测器影响；FP16 分类在以下设备均为 Top-1 53/56、Top-3 55/56，首选鸟种一致：

| 设备 / 计算方式 | 热运行分类中位耗时 | 进程驻留内存峰值 |
| --- | ---: | ---: |
| iPad mini A17 Pro / CPU + GPU | 0.380 s | 2,752 MB |
| iPad mini A17 Pro / 自动 | 0.094 s | 2,719 MB |
| iPad mini A17 Pro / CPU + Neural Engine | 0.087 s | 1,404 MB |
| iPhone 17 Pro / CPU + Neural Engine | 0.073 s | 1,384 MB |

这些是内部小样本结果，测试照片与原始日志不公开；并非独立可复现的公共基准，也不代表野外总体准确率、全流程检测率、长时间温升或续航。已观察到检测漏检、局部重复框和相似鸟种混淆；高分不能代替人工核对。

## 上游来源 / Upstream references

- [BioCLIP 模型卡与许可](https://huggingface.co/imageomics/bioclip-2.5-vith14)：官方权重来源。
- [Ultralytics YOLO26](https://docs.ultralytics.com/models/yolo26/) 与 [许可说明](https://www.ultralytics.com/license)：检测器及导出工具来源。
- [Apple SF Symbols](https://developer.apple.com/sf-symbols/)：当前图标使用系统 `bird` 符号，生成工具为 `tools/render_app_icon.swift`。

模型、分类名称数据和图标来源各自的条款独立适用；本仓库不包含模型权重、个人数据或签名凭据。
