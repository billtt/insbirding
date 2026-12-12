# InsBirding

**From shutter to bird ID, automatically.**

Real-time, on-device bird identification for iPhone and iPad, with automatic photo transfers from your camera via FTP.

[中文](#中文) · [English](#english)

## 界面预览 / Screenshots

<p>
  <img src="docs/images/iphone-review.png" width="300" alt="iPhone portrait: burst list, full photo, bird crop and species candidates" />
  <img src="docs/images/model-setup.png" width="300" alt="First-launch model download and installation" />
</p>

<img src="docs/images/ipad-review.png" width="900" alt="iPad landscape: burst sidebar, full photo and enlarged bird side by side" />

*真实 App 截图；鸟图、记录和候选分数为合成演示数据，仅展示界面，不代表 BioCLIP 识别结果。*

*Actual app screenshots with synthetic illustrations, records and candidate scores for UI demonstration; these are not BioCLIP inference results.*

## 中文

**拍摄后自动传图，随即在本机识鸟。** InsBirding 让你在拍鸟现场边拍边看识别结果：相机开启自动 FTP 传输后，照片会在拍摄后自动送到 iPhone 或 iPad，App 接收后便自动找鸟、裁剪，并使用 BioCLIP 在本机识别。整个过程无需逐张导入或手动启动识别，让识鸟自然融入拍摄过程。

### 主要功能

- **拍摄即自动传输**：相机拍完自动通过 FTP 发送照片，App 持续接收；支持同一 Wi-Fi 组网，也提供 iPhone 个人热点的地址识别和连接支持。
- **收到即自动识别**：照片接收后自动进行本地检测和分类，随处理完成显示鸟名与放大图，方便拍摄时即时查看。覆盖全球鸟种，提供中文名、英文名、学名及候选相对分数，无需云端识别服务。
- **按连拍批次整理**：利用支持的相机元数据区分每次快门连拍，在批次之间和批次内浏览。鸟名与代表照片可分别选择并保存。
- **多鸟识别**：分别框选、裁剪和识别画面中的多只鸟，点击鸟框切换目标，同时查看全图与放大图。
- **便捷查看**：适配 iPhone 竖屏和 iPad 横屏；支持日期筛选、全屏缩放、空闲时跟随新批次，以及确认后按批删除。
- **导入与保存**：从系统相册导入或直接拍照；将当前鸟图裁剪保存到系统相册。
- **观鸟记录**：选择当日批次，导出 JSON，保留鸟名、代表照片文件名，以及照片中已有的拍摄时间和地点，方便后续筛选 RAW 和整理观鸟清单。
- **长图分享**：将所选批次排成列表或每行两图的长图，预览后保存到相册。同鸟种默认合并，标题可编辑或留空，日期始终保留。

### 使用流程

1. 首次启动按提示下载并安装模型。将相机和接收设备接入同一局域网，在 App 中启动 FTP，按显示的地址配置相机自动传送 JPEG。
2. 按下快门，照片自动传入 App 并随即进行本地识别；边拍边查看结果，按需选择鸟名及代表照片。
3. 观鸟结束后按日期导出记录，在电脑上继续整理照片。

### 当前范围

- 项目正在开发中；首次启动可从本项目 GitHub Releases 下载并安装约 1.31 GB 模型，之后即可离线识别。照片接收与识别期间请保持 App 在前台，锁屏后无法保证持续接收。
- 候选分数表示模型的相对判断，不是经过校准的识别准确率。小鸟、遮挡和相似鸟种仍可能漏检或误识别，需要人工核对。
- 自动分批依赖相机元数据，目前主要验证了 Sony α7 V。个人热点适配仍需完成相机端到端验证。
- 时间和地点取自照片元数据，缺失时留空；当前不记录手机轨迹。导出不包含照片文件，也暂不提供直接上传 eBird 或可直接导入 eBird 的清单。

## English

**Identify birds as you shoot.** With automatic FTP transfer enabled on your camera, each photo is sent to your iPhone or iPad after capture. InsBirding receives it and automatically detects, crops and identifies birds locally with BioCLIP, showing results as they become ready. Keep shooting and check bird IDs in the field, without importing each photo or starting identification manually.

### Features

- **Automatic transfers after capture**: your camera sends photos over FTP as you shoot, and the app keeps receiving them. Supports a shared Wi-Fi network, with address discovery and connection support for iPhone Personal Hotspot.
- **Automatic identification on arrival**: received photos enter local detection and classification automatically, with bird names and enlarged crops appearing as processing finishes. Identify birds while shooting, across a global bird vocabulary, with Chinese, English and scientific names and relative scores. No cloud inference service is required.
- **Burst-based organization**: use supported camera metadata to separate shutter bursts. Browse between and within batches, and save species and representative-photo selections independently.
- **Multiple birds per photo**: detect, crop and classify birds individually. Tap a bounding box to switch targets and compare the full image with an enlarged crop.
- **Field-friendly review**: layouts for portrait iPhone and landscape iPad, date filtering, full-screen zoom, automatic following of new batches when idle, and batch deletion with confirmation.
- **Import and save**: import from Photos, take a photo, or save the current bird crop to the system photo library.
- **Birding records**: select batches from a capture date and export JSON with species, representative filenames, and capture time and location when present in the photo, for later RAW selection and checklist preparation.
- **Shareable images**: create a list or two-column image from selected batches, preview it, then save it to Photos. Duplicate species are merged by default. Edit or omit the title while keeping the capture date.

### Workflow

1. On first launch, download and install the models when prompted. Connect the camera and receiving device to the same local network. Start FTP in the app and configure the camera to send JPEGs automatically to the displayed address.
2. Press the shutter: photos transfer automatically and enter on-device identification as they arrive. Review results while shooting, and select species and representative photos as needed.
3. Export records by date and continue organizing your photos on a computer.

### Current scope

- This app is under development. On first launch, download and install approximately 1.31 GB of models from this project’s GitHub Releases, then identify birds offline. Keep the app in the foreground while receiving and identifying photos. Continuous reception while locked is not guaranteed.
- Candidate scores are relative model scores, not calibrated accuracy estimates. Small, obscured or similar-looking birds may be missed or misidentified; review the results.
- Automatic burst grouping depends on camera metadata and has primarily been validated with the Sony α7 V. Camera-to-iPhone Personal Hotspot validation is still pending.
- Time and location come from photo metadata and remain empty when absent; phone location tracking is not implemented. Exports contain records rather than image files. Direct eBird upload and import-ready eBird checklists are not yet available.

---

开发与构建说明 / Development and build instructions: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)

开源许可 / License: [AGPL-3.0](LICENSE) · 模型来源 / Model sources: [说明 / Notices](docs/MODEL_SOURCES.md)
