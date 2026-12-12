# 开发说明 / Development guide

本文描述源码结构、构建条件、模型资产、测试和运行约束。面向使用者的功能介绍见 [README](../README.md)。所有命令均从仓库根目录执行；设备编号、签名团队、照片目录及网络地址由开发者在本机指定。

This guide covers the source tree, builds, model assets, tests and runtime constraints. Run commands from the repository root and supply your own signing team, device identifiers, photo paths and network addresses. Model weights are distributed through the pinned GitHub Release; private test data is not published.

## 源码结构 / Source tree

| 目录 | 内容 |
| --- | --- |
| `App/` | SwiftUI 界面、FTP 服务、照片导入、本地 Core ML 推理和识别队列 |
| `MacRenamer/` | Mac 照片命名工具的 SwiftUI 窗口及操作流程 |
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

A clean checkout can build the source and run the core tests. On first launch, the app offers to download, verify and install the pinned model release. Alternatively, prepare an offline build using the script below. Recognition remains local; there is no Mac or cloud inference fallback. Python and ExifTool are development tools, not runtime dependencies of the iOS app.

<a id="mac-renamer"></a>

## Mac 照片命名 / Mac photo renamer

在 macOS 14 或更高版本上，选中 Xcode 的 `InsBirdingRenamer` scheme 即可运行。也可以从仓库根目录构建本地签名的通用应用。Mac 独立运行，手机端保留原有的本机识别流程。

```sh
xcodebuild -project InsBirding.xcodeproj -scheme InsBirdingRenamer \
  -configuration Release -destination 'generic/platform=macOS' \
  ONLY_ACTIVE_ARCH=NO ARCHS='arm64 x86_64' -derivedDataPath build/renamer build
open build/renamer/Build/Products/Release/InsBirdingRenamer.app
```

### 本地识别

1. 在「本地识别」中选取或拖入文件夹，自动处理第一层的未命名照片，包括 Lightroom 虚拟副本。已有中文前缀或名录鸟名加下划线的文件会跳过。文件名以中文地名等作为前缀时也可能被跳过。
2. Mac 与 iOS 目标共用照片解码、YOLO26s 检测、BioCLIP 分类、重复鸟框处理和清晰度评分代码。连拍佐证仅用于能从元数据还原同一批次的照片。Lightroom 裁剪、调色、缩放或移除元数据都可能使结果变化。
3. 在缩略图网格中核对鸟名和拟用文件名。「鸟图」会放大照片中所有鸟框所在的区域，可切换到「全图」。未检测到鸟时显示全图。卡片下方的最高分对应模型候选，手动改名后仍保留原候选供对照。
4. 橙色「待核对」照片如有可用的最高分候选鸟名，默认采用该名字并勾选。名字正确时无需逐张确认，想跳过可取消勾选。没有候选鸟名、未检测到鸟或识别失败的照片默认不改名。点缩略图或「核对」可选择其他候选、追加鸟种或手动输入。点「应用鸟名」更新预览，最终确认重命名时才修改勾选的文件名。
5. 识别途中可以停止，点刷新继续。同一文件夹内未变动照片的结果缓存在本次运行的内存中。切换模式或目录前请先完成需要保留的手改。

模型与手机端使用相同的发布清单。直接从源码构建时，首次在工具内点击下载并安装模型。也可在构建前使用下文的 `--bundle` 选项准备离线安装源。预装版本可在签名前将经校验的两个 macOS `.mlmodelc` 目录和 `bird_labels.json` 放在应用资源中的 `OfflineModels/Models` 下。识别在 Mac 上运行，照片无需联网或上传。

### 导入手机记录

1. 此模式无需模型。在 InsBirding 的「当日汇总」中点「导出」，勾选需要的鸟种，选择「JSON 记录」并传到 Mac。eBird 补录文件缺少文件名。工具也能读取原始 `records.json`。
2. 选择或拖入记录和 Lightroom 导出文件夹。保留相机文件名即可，扩展名和大小写可以不同。工具会逐张匹配所选鸟种在相关批次中的照片，包括非代表图。手工修正的名字优先。不同照片共用一个文件名且鸟名有冲突时会跳过。
3. 在网格中对照 Lightroom 导出照片的完整缩略图核对鸟名，点缩略图可修改鸟名。取消勾选不需要的照片后确认重命名。例如 `DSC01234.jpg` 变成 `白鹭_DSC01234.jpg`，`DSC01234-2.jpg` 变成 `白鹭_DSC01234-2.jpg`。精确匹配优先于虚拟副本编号匹配。多鸟示例为 `白鹭+苍鹭_DSC01235.jpg`。
4. 只处理所选文件夹第一层的常用导出图像格式，跳过隐藏文件、符号链接、RAW、XMP 和已有的目标文件。原图内容和元数据保持不变。窗口内可撤销最近一批改名，关闭窗口前请检查结果。改名和撤销都会跳过被替换或修改过的文件。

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

### 普通开发者：下载现成模型

不需要 Python 机器学习环境或重新转换模型。首次启动 App，点击“下载并安装模型”，即可从 [models-v1 Release](https://github.com/billtt/insbirding/releases/tag/models-v1) 获取约 1.31 GB 的模型文件。App 显示下载、校验和安装进度，支持暂停与重试。

如果希望在开发电脑上预先下载，使用 Python 3.11+ 标准库脚本：

```sh
# 下载到本地工作目录，校验大小及 SHA-256；重复运行会复用有效文件。
python3 tools/prepare_models.py
# 或者直接下载到 App 的离线资源目录，随后正常构建。
python3 tools/prepare_models.py --bundle
# 无网络检查已有文件。
python3 tools/prepare_models.py --bundle --verify-only
```

`--bundle` 将文件放入被 Git 忽略的 `App/Resources/OfflineModels/models-v1/`。Xcode 使用目录引用原样打包，不提前编译模型。首次启动点击“安装本地模型”，App 在当前设备上编译，无需再次联网。默认构建不携带大模型，首次使用时在线下载。可用 `--output` 选择其他下载目录。

### 下载与安装约定

- 下载地址、版本、文件大小及 SHA-256 固定在随 App 打包的 `App/Resources/model-manifest.json`，不从远程“latest”清单接受未知模型。
- 传输使用 HTTPS / GitHub Releases，下载写入磁盘，逐块计算哈希，避免将约 1.3 GB 的权重一次读入内存。
- App 和准备脚本对大权重使用最多 8 路 HTTP Range 分段下载，已完成的分段保留供重试，合并后再校验完整文件的 SHA-256。小文件使用单连接；App 在系统提供恢复数据时续传，恢复信息失效则重新请求。GitHub 必须正确响应分段范围，否则停止并提示重试。
- 下载失败、校验失败、编译失败或取消，均不激活不完整模型；模型文件不会写进 `Photos` 或覆盖 `records.json`。
- `.mlpackage` 源文件校验后在设备上编译，检查输入输出和 10,785 条标签，再原子更新安装指针。旧有效安装保留用于恢复。
- 新安装保存在 App 的 `Library/Application Support/InsBirdingModels/`，不进入 iCloud 备份；成功后清理本次下载缓存。安装时需约 4.5 GB 可用空间。
- 旧版 `Documents/LocalBirding/Models` 中已安装的模型继续兼容，不会自动重新下载。首次缺少模型时，收到的照片排队等待安装，不把“尚未安装”写成每张照片的识别失败。
- 安装期间保持 App 在前台，App 会阻止自动锁屏；切换后台不保证继续下载或编译。退出后重新打开可重试，已完成的文件保留。

新版本发布流程：更新模型源与版本号 → `tools/package_model_release.py` → 核对来源与许可 → 真实安装／推理验证 → 发布固定版本的 Release 及对应源码。已发布版本不可覆盖文件；更换模型必须使用新版本和新哈希。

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

向量、鸟类名称、标签顺序必须严格一致；不能将来自其他模型或不同词表的向量直接混用。鸟类向量为按分类顺序排列的 `D × N` 数组；标签列表顺序必须对应输出 logits。重新转换仍需自行准备和核对这些研究资产；使用已发布模型无需生成这些输入。英文、中文名称及 eBird 对照表也应记录各自的数据版本。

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

常规使用应通过上述自动安装流程；手动转换只用于模型开发。更新设备上的 App 前，应按授权备份真实照片和记录。不要清空容器或把真实记录用作可删除的测试目录。

## 测试 / Testing

### 核心规则与合成 EXIF

```sh
python3 tools/generate_test_fixtures.py
swift test
python3 tools/test_prepare_models.py
```

模型测试覆盖清单路径和下载源校验、哈希、截断／损坏、续传、取消及安装失败时保留旧模型和用户数据。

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

### 文档截图 / Documentation screenshots

README 展示真实 App 界面，但图片、日期、记录和候选分数均为合成演示数据，不是 BioCLIP 识别结果，也不包含个人照片或地点。重新生成演示资料：

```sh
mkdir -p work/screenshots
xcrun swiftc -parse-as-library Core/*.swift tools/make_screenshot_fixture.swift \
  -o work/screenshots/make-fixture
work/screenshots/make-fixture work/screenshots/fixture
```

只在专用空白模拟器中将这些资料复制到 App Documents，然后运行 `ModelSetupUITests/testDocumentationPortrait` 或 `testDocumentationLandscape`。不要覆盖真机或已有观鸟记录。`testFirstLaunchSetupAndDismissal` 检查空白安装提示；`testPublishedModelDownloadPauseResumeAndInstall` 会真实下载约 1.31 GB，须单独在空白模拟器上运行，需联网并预留安装时间；`testBundledModelInstallation` 用于验证 `--bundle` 构建的本地安装。

多鸟界面测试另用 `work/screenshots/make-fixture work/screenshots/multi --multi` 生成合成数据，仅在专用空白模拟器将其内容放入 Documents/LocalReceiverTest。运行 `BirdShareUITests/testFilteredSummaryReturnsToExactBox` 验证批次列出两个鸟名、低检测分候选的核对与补录。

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
- 原图在 `Documents/Photos/`，记录在 `Documents/records.json`。汇总手选记录独立保存在 `Documents/SummarySelections/<拍摄日期>.json`，无日期使用 `undated`。汇总选图和手调数量不写入批次记录。文件中的 `choices` 和 `counts` 按鸟种键区分，旧版直接保存选图字典的文件仍可读取。
- 拍摄时间、时区及 GPS 来自照片；缺失时留空，不用接收时刻或手机所在地替代。批次数和检测框数不能作为鸟的个体数。
- JSON 配置可用于后续 RAW 匹配和清单整理，但不是直接可导入 eBird 的模板。RAW 文件匹配须结合文件名与拍摄时间，App 不自动删除 RAW。

## 当日汇总与导出 / Daily summary and export

主界面的铅笔可从本机名录中搜索中英文名或学名，也可直接录入名录外的名字。名录外的名称只写中文名栏，学名、英文名留空。批次鸟名的作用范围与点击候选一致，单鸟连拍共用，多鸟照片只对已确认的目标生效。额外确认的鸟名按照片 UUID 和鸟框位置保存在 `additionalSpecies`。批次标题去重后用“+”连接。

新照片的鸟框按原图校正朝向后的像素计量，含检测器预留边缘。短边不足 80 像素的框保留在全图，可手动命名，跳过 BioCLIP 分类。旧记录保留原始候选。检测分数评估目标像不像鸟，BioCLIP 分数表示鸟类候选的相对匹配程度，两个分数均按启发式阈值使用。

批次标题和汇总采用同一套筛选规则，定义在 `Core/BirdEvidence.swift`。以下阈值用于初筛，未经过有标注样本的准确率校准。

| 条件 | 鸟框短边 | 检测分数 | 鸟种首选分数 | 已测清晰度 |
| --- | --- | --- | --- | --- |
| 单张即可纳入 | ≥ 160 px | ≥ 0.70 | ≥ 0.85 | ≥ 0.10 |
| 同批至少两张不同照片达到门槛且首选相同 | ≥ 120 px | ≥ 0.55 | ≥ 0.65 | ≥ 0.10 |

旧记录中没有的检测分数、无法估算的清晰度不参与拦截。人工确认鸟名优先，过去手选的汇总图也只在鸟种、照片和鸟框都匹配时保留。仅有弱证据的鸟种列入“待核对”，点照片返回对应原图和鸟框。未达门槛的图不会参与自动选图或导出选图。已有人为确认的目标不重新识别。

汇总打开时固定拍摄日期和批次快照，逐张使用已确认或模型首选的鸟名，按学名聚合，名录外按手输名字聚合。没有有效鸟框或名字的照片不列入。原始照片的朝向校正后尺寸决定鸟框像素面积。新识别复用已解码的照片，旧记录用最大边 2560 像素的预览。在每个鸟框中央 64% 的宽高内比较相邻和跨三像素的亮度变化，估算清晰度。评分为面积乘以 0.25 到 1.75 的清晰度系数，细节不足时仅使用面积。运动、遮挡、背景和噪声都会影响估算，无法据此确定相机的实际对焦点。计算在本机串行执行，新记录附带鸟框测量值，旧记录的测量结果缓存在 Library/Caches，下次打开复用并重新聚合排序。

汇总手选以照片 UUID 和鸟框几何位置定位，同时记录当时已有的照片。打开时自动选最高分，手动选择仍有效时优先保留。仅对新增且超过手选图分数的照片提示，可选新图、保留当前图或恢复自动。目标失效时回到自动推荐。

鸟种详情页右侧的铅笔可修改当前组的全部鸟图。提交前按批次、照片 UUID、拍摄日期、鸟框位置和原鸟名核对，目标变化时提示重新打开汇总。更正写入批次的人工确认记录，保留模型原始候选、代表照片和独立鸟框选择。若改成当天已有鸟种，合并两组重新排序，优先保留目标组的有效手选图，其次沿用原组手选图。两边都没有手选图时使用合并后的最高分图。合并带入的已有照片不会触发新图提示。

汇总中的导出可逐种选择。列表、双列长图和 JSON 使用相同的选定鸟图。JSON 版本 2 的 `selections` 每种鸟一项，包含选定的鸟名、文件名、RAW 文件名提示、拍摄时间、坐标、鸟框和批次 ID。`batches` 保留相关来源批次的完整记录，同批可能包含其他鸟种或无鸟照片。配置不包含图像像素。

标题默认从首张带有效 GPS 的所选照片查询拍摄地名（iOS 26+ 使用 MapKit，旧系统使用 Core Location）。地名查询可能联网；不使用设备当前地点替代历史拍摄地，也不上传照片。缺少 GPS 或查询失败时留空，手动编辑／清空后不会被异步结果覆盖。空标题在长图中省略，日期始终保留；缺失日期显示“拍摄日期未记录”。

图片在后台串行解码并生成，保持鸟图比例，限制像素与解码大小以控制内存。极长内容适当缩小，超出可读尺寸则提示分次分享。图片只包含排版像素，不复制原照片的 GPS / EXIF。保存时仅请求相册添加权限。原图、鸟图、汇总默认图和导出长图共用相册写入流程。写入成功后显示约 1.8 秒浮动提示，失败时显示具体原因并保留原始照片和记录。

## eBird 补录

参见[使用说明](EBIRD.md)。`Core/ObservationCounts.swift` 基于汇总纳入的鸟框，按照片 ID 和框位置去重。同种鸟相邻批次按相机拍摄时间分段，间隔超过 5 分钟时新开一段。每段取同框最大数，自动总数为各段之和。未记录拍摄时间的照片不单独成段，整组都没有有效时间时回退到整组的同框最大值。手调总数优先。扩展传输格式为 `InsBirding/eBird-1`，与完整分享 JSON 独立。

运行 `node --test tools/test_ebird*.mjs` 验证数据校验、匹配、预览、清单变更、照片去重和重复执行。只用合成页面和数据测试写入。数量编辑入口在 `BrowserExtension/checklist.mjs`。媒体页使用 `media-core.js` 读取鸟种、已有文件名和上传控件，`media-panel.js` 在隔离环境中处理文件夹选择和确认。网页结构变化时要重新验证这些控件。不要保存真实页面、账号或清单 ID 到测试夹具。

## 网络与后台 / Networking and background execution

FTP 默认为端口 `2121`、用户名 `1`、初始密码 `1`；密码可在设置中修改。使用普通 FTP、被动模式、目录 `/`，相机启用自动传输并在 RAW+JPEG 时只传 JPEG。首次需要允许本地网络访问；协议不提供传输加密，适用于可信本地网络。

App 在所有可用接口监听；地址列表枚举 Wi-Fi 和热点桥接接口，不把蜂窝或 VPN 地址作为相机连接地址。前台定期刷新，PASV 回复使用当前控制连接的实际本机 IPv4 地址；EPSV 同样支持。不硬编码个人热点地址，且相机自己的客户端 IP 不是 FTP 服务器 IP。

同一路由器下的相机传输已做真机验证。热点地址与 PASV 修复已通过地址规则及 Mac 协议测试，但相机通过 iPhone 个人热点的完整传输仍需实测，不能用普通局域网测试代替。

FTP 开启期间禁用自动锁屏。手动锁屏或切到后台仍可能被系统挂起；回前台后继续处理已保存的队列。普通 Live Activity 不授予持续执行权限。iOS / iPadOS 26 起的 `BGContinuedProcessingTask` 可用于继续已启动、有完成条件并报告真实进度的任务，但不能保证无限期等待新照片，当前 App 尚未接入。见 [Apple 后台任务文档](https://developer.apple.com/documentation/BackgroundTasks/performing-long-running-tasks-on-ios-and-ipados)及 [后台执行限制](https://developer.apple.com/forums/thread/685525)。

## 验证范围 / Validation scope

模型发布流程已验证公开 Release 的完整下载与 SHA-256、App 暂停／继续、在线安装、随包离线安装及重启加载。安装界面使用专用 iPhone / iPad 模拟器验证，发布文件在 Mac 上完成真实 Core ML 编译与 BioCLIP 推理接口检查；这不等于新一轮真机准确率或性能测试。下表为已有模型的历史真机测试。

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

项目源码采用 [AGPL-3.0](../LICENSE)。模型的来源、转换与许可见 [MODEL_SOURCES.md](MODEL_SOURCES.md)；图标等第三方资产保留各自条款。模型权重通过 Release 分发，Git 不包含个人数据或签名凭据。
