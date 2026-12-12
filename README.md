# InsBirding

**From shutter to bird ID, automatically.**

Real-time, on-device bird identification for iPhone and iPad, with automatic photo transfers from your camera via FTP.

[中文](#中文) · [English](#english)

## 界面预览 / Screenshots

<p>
  <img src="docs/images/iphone-review.png" width="280" alt="iPhone portrait with species name, bird crop, full photo and burst list" />
  <img src="docs/images/iphone-summary.png" width="280" alt="Daily summary with two columns of species and selected crops" />
  <img src="docs/images/model-setup.png" width="280" alt="First-launch model download and installation" />
</p>

<img src="docs/images/ipad-review.png" width="900" alt="iPad landscape: burst sidebar, full photo and enlarged bird side by side" />

*真实 App 截图；鸟图、记录和候选分数为合成演示数据，仅展示界面，不代表 BioCLIP 识别结果。*

*Actual app screenshots with synthetic illustrations, records and candidate scores for UI demonstration; these are not BioCLIP inference results.*

## 中文

**拍摄后自动传图，随即在本机识鸟。** InsBirding 让你在拍鸟现场边拍边看识别结果：相机开启自动 FTP 传输后，照片会在拍摄后自动送到 iPhone 或 iPad，App 接收后便自动找鸟、裁剪，并使用 BioCLIP 在本机识别。整个过程无需逐张导入或手动启动识别，让识鸟自然融入拍摄过程。

### 主要功能

- **拍摄即自动传输**：相机拍完自动通过 FTP 发送照片，App 持续接收；支持同一 Wi-Fi 组网，也提供 iPhone 个人热点的地址识别和连接支持。
- **收到即自动识别**：照片接收后自动进行本地检测和分类，随处理完成显示鸟名与放大图，方便拍摄时即时查看。覆盖全球鸟种，提供中文名、英文名、学名及候选相对分数，无需云端识别服务。
- **按连拍批次整理**：利用支持的相机元数据区分每次快门连拍，在批次之间和批次内浏览。可点铅笔手输鸟名或查找本机名录，鸟名与代表照片分别保存。
- **多鸟识别**：分别框选、裁剪和识别画面中的多只鸟，点击鸟框切换目标，同时查看全图与放大图。批次按鸟种去重命名，例如“白鹭+苍鹭”。
- **便捷查看**：适配 iPhone 竖屏和 iPad 横屏；支持日期筛选、全屏缩放、空闲时跟随新批次，以及确认后按批删除。
- **导入与保存**支持从系统相册导入或直接拍照。点鸟框外的全图或点放大图可全屏缩放、拖动，分别保存原图或鸟图至相册。保存成功时顶部短暂显示“已保存到相册”，无需点按。
- **当日汇总**按拍摄日期和鸟种双列展示，结合鸟框像素、检测分数、鸟种分数、清晰度和同批多张照片的结果筛选。证据不足的候选鸟名可在“待核对”中点回原图确认或更正。点鸟种可查看按鸟框像素和估算清晰度排序的鸟图，手选默认图或恢复自动选择。手选后有更好的新图时会提示。每种鸟的默认图可单独保存。
- **修改鸟名**时，点汇总中某个鸟种，再点鸟名右侧的铅笔。可以手输新名字，或直接选当天已有鸟种。保存后会更新这组鸟图和主界面批次名。同名鸟种自动合并，优先保留目标鸟种的手选图。
- **观察数量**按同种鸟的拍摄时段估算。相邻批次间隔超过 5 分钟就另起一段，每段取最大同框数量，各段相加得到总数。点数量可以手调或恢复自动估算。
- **补录 eBird** 时，进入当日汇总右上角的「eBird 补录」，逐种复制或把同一次观鸟的记录交给 [Chrome / Edge 扩展](docs/EBIRD.md)。可补填空白项，也可逐项勾选替换已有数量或 X。核对后在网页上保存。
- **导出**在汇总中勾选鸟种，使用各自的默认图制作列表或双列长图。也可导出 JSON，包含选图、代表文件名、拍摄时间、地点和相关批次的记录，便于筛选 RAW。
- **[Mac 照片命名](docs/DEVELOPMENT.md#mac-renamer)** 选择照片文件夹，用与手机相同的检测器和 BioCLIP 模型在 Mac 本机识别。橙色「待核对」照片默认采用可用的最高分鸟名并勾选。也可导入「当日汇总 → 导出 → JSON 记录」匹配照片。改名前在缩略图网格中核对鸟名和文件名，点照片可查看大图并修改鸟名。原名和虚拟副本编号都会保留，例如 `白鹭_DSC01234-2.jpg`。同框多种鸟用 `+` 连接。
- **[批量添加 eBird 照片](docs/EBIRD.md#按鸟名添加照片)** 在 Add Media 或 Manage Media 页面使用扩展选择照片文件夹，按鸟名匹配并确认上传。自动排除清单中已有的同名文件和 Lightroom 虚拟副本。

### 使用流程

1. 首次启动按提示下载并安装模型。将相机和接收设备接入同一局域网，在 App 中启动 FTP，按显示的地址配置相机自动传送 JPEG。
2. 按下快门，照片自动传入 App 并随即进行本地识别；边拍边查看结果，按需选择鸟名及代表照片。
3. 观鸟结束后按日期导出记录，在电脑上继续整理照片。

### 当前范围

- 项目正在开发中；首次启动可从本项目 GitHub Releases 下载并安装约 1.31 GB 模型，之后即可离线识别。照片接收与识别期间请保持 App 在前台，锁屏后无法保证持续接收。
- 候选分数表示模型的相对判断，不是经过校准的识别准确率。小鸟、遮挡和相似鸟种仍可能漏检或误识别，需要人工核对。
- 自动分批依赖相机元数据，目前主要验证了 Sony α7 V。个人热点适配仍需完成相机端到端验证。
- 时间和地点取自照片元数据，缺失时留空；当前不记录手机轨迹。补录文件供浏览器扩展使用，网页最终保存由用户确认。

## English

**Identify birds as you shoot.** With automatic FTP transfer enabled on your camera, each photo is sent to your iPhone or iPad after capture. InsBirding receives it and automatically detects, crops and identifies birds locally with BioCLIP, showing results as they become ready. Keep shooting and check bird IDs in the field, without importing each photo or starting identification manually.

### Features

- **Automatic transfers after capture**: your camera sends photos over FTP as you shoot, and the app keeps receiving them. Supports a shared Wi-Fi network, with address discovery and connection support for iPhone Personal Hotspot.
- **Automatic identification on arrival**: received photos enter local detection and classification automatically, with bird names and enlarged crops appearing as processing finishes. Identify birds while shooting, across a global bird vocabulary, with Chinese, English and scientific names and relative scores. No cloud inference service is required.
- **Burst-based organization**: use supported camera metadata to separate shutter bursts. Browse batches and enter a species name or pick one from the local catalog. Species decisions and representative photos are saved independently.
- **Multiple birds per photo**: detect, crop and classify birds individually. Tap a bounding box to switch targets and compare the full image with an enlarged crop. Batch titles list each accepted species once.
- **Field-friendly review**: layouts for portrait iPhone and landscape iPad, date filtering, full-screen zoom, automatic following of new batches when idle, and batch deletion with confirmation.
- **Import and save** photos from the camera or Photos. Tap outside a bird box to zoom and pan the full photo. Save either the original or a bird crop.
- **Daily summary** groups identified crops by species in two columns. Candidates with weak support are held for review. Tap a flagged crop to check it in the original frame. Accepted crops are ranked by original pixel area and estimated sharpness. Save a crop, pin your choice or return to automatic selection. A badge flags better new shots while preserving pinned choices.
- **Observation counts and eBird** use the sum of the peak counts per species across periods separated by gaps of more than five minutes. Adjust totals manually or copy the selected species to the [Chrome / Edge helper](docs/EBIRD.md). Review additions and opt in to individual count replacements before saving your existing checklist on eBird.
- **Export** selected species from the summary as a list or two-column image. JSON includes the same picks and source batch records for later RAW selection.
- **[Mac photo renamer](docs/DEVELOPMENT.md#mac-renamer)** identifies birds locally using the same Core ML models as the phone app or matches daily JSON records to Lightroom exports. Review detections, edit species names and select files before renaming. Virtual copy suffixes such as `-2.jpg` are preserved.
- **[eBird photo uploads](docs/EBIRD.md#按鸟名添加照片)** match renamed photos to species on the Manage Media page. Review the matches before uploading. The extension skips existing filenames and Lightroom virtual copies.

### Workflow

1. On first launch, download and install the models when prompted. Connect the camera and receiving device to the same local network. Start FTP in the app and configure the camera to send JPEGs automatically to the displayed address.
2. Press the shutter: photos transfer automatically and enter on-device identification as they arrive. Review results while shooting, and select species and representative photos as needed.
3. Export records by date and continue organizing your photos on a computer.

### Current scope

- This app is under development. On first launch, download and install approximately 1.31 GB of models from this project’s GitHub Releases, then identify birds offline. Keep the app in the foreground while receiving and identifying photos. Continuous reception while locked is not guaranteed.
- Candidate scores are relative model scores, not calibrated accuracy estimates. Small, obscured or similar-looking birds may be missed or misidentified; review the results.
- Automatic burst grouping depends on camera metadata and has primarily been validated with the Sony α7 V. Camera-to-iPhone Personal Hotspot validation is still pending.
- Time and location come from photo metadata and remain empty when absent; phone location tracking is not implemented. The eBird helper uses its own minimal JSON file. It leaves the final save to you.

---

开发与构建说明 / Development and build instructions: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)

开源许可 / License: [AGPL-3.0](LICENSE) · 模型来源 / Model sources: [说明 / Notices](docs/MODEL_SOURCES.md)
