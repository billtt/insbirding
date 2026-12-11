# InsBirding

**Instant birding, on your device.**

An iPhone and iPad app that receives photos from your camera via FTP and identifies birds on-device.

[中文](#中文) · [English](#english)

## 中文

InsBirding 将 iPhone 或 iPad 变成随身观鸟工作台。相机拍摄后，通过 FTP 将照片传到 App，自动找出画面中的鸟、放大裁剪并使用 BioCLIP 在本机识别，让你边拍边看，也能在观鸟结束后整理记录。

### 主要功能

- **本地识鸟**：检测和分类都在设备上完成，覆盖全球鸟种，显示中文名、英文名、学名及候选相对分数，无需云端识别服务。
- **相机传图**：内置 FTP 接收服务；支持同一 Wi-Fi 组网，也提供 iPhone 个人热点的地址识别和连接支持。
- **按连拍批次整理**：利用支持的相机元数据区分每次快门连拍，在批次之间和批次内浏览。鸟名与代表照片可分别选择并保存。
- **多鸟识别**：分别框选、裁剪和识别画面中的多只鸟，点击鸟框切换目标，同时查看全图与放大图。
- **便捷查看**：适配 iPhone 竖屏和 iPad 横屏；支持日期筛选、全屏缩放、空闲时跟随新批次，以及确认后按批删除。
- **导入与保存**：从系统相册导入或直接拍照；将当前鸟图裁剪保存到系统相册。
- **观鸟记录**：导出 CSV / JSON，保留鸟名、代表照片文件名，以及照片中已有的拍摄时间和地点，方便后续筛选 RAW 和整理观鸟清单。

### 使用流程

1. 将相机和接收设备接入同一局域网，在 App 中启动 FTP，按显示的地址配置相机自动传送 JPEG。
2. 拍摄后查看自动分批和识别结果，按需选择鸟名及代表照片。
3. 观鸟结束后按日期导出记录，在电脑上继续整理照片。

### 当前范围

- 项目正在开发中；识别模型需单独准备。照片接收与识别期间请保持 App 在前台，锁屏后无法保证持续接收。
- 候选分数表示模型的相对判断，不是经过校准的识别准确率。小鸟、遮挡和相似鸟种仍可能漏检或误识别，需要人工核对。
- 自动分批依赖相机元数据，目前主要验证了 Sony α7 V。个人热点适配仍需完成相机端到端验证。
- 时间和地点取自照片元数据，缺失时留空；当前不记录手机轨迹。导出不包含照片文件，也暂不提供直接上传 eBird 或可直接导入 eBird 的清单。

## English

InsBirding turns your iPhone or iPad into a portable birding workstation. Photos arrive from your camera over FTP, birds are detected and cropped automatically, and BioCLIP identifies them on-device. Review sightings while shooting, then organize your records afterward.

### Features

- **On-device identification**: local detection and classification across a global bird vocabulary, with Chinese, English and scientific names and relative candidate scores. No cloud inference service is required.
- **Camera transfers**: a built-in FTP receiver for a shared Wi-Fi network, with address discovery and connection support for iPhone Personal Hotspot.
- **Burst-based organization**: use supported camera metadata to separate shutter bursts. Browse between and within batches, and save species and representative-photo selections independently.
- **Multiple birds per photo**: detect, crop and classify birds individually. Tap a bounding box to switch targets and compare the full image with an enlarged crop.
- **Field-friendly review**: layouts for portrait iPhone and landscape iPad, date filtering, full-screen zoom, automatic following of new batches when idle, and batch deletion with confirmation.
- **Import and save**: import from Photos, take a photo, or save the current bird crop to the system photo library.
- **Birding records**: export CSV / JSON with species, representative filenames, and capture time and location when present in the photo, for later RAW selection and checklist preparation.

### Workflow

1. Connect the camera and receiving device to the same local network. Start FTP in the app and configure the camera to send JPEGs automatically to the displayed address.
2. Shoot, review the resulting batches, and select species and representative photos as needed.
3. Export records by date and continue organizing your photos on a computer.

### Current scope

- This is an app under development; model assets must be prepared separately. Keep the app in the foreground while receiving and identifying photos. Continuous reception while locked is not guaranteed.
- Candidate scores are relative model scores, not calibrated accuracy estimates. Small, obscured or similar-looking birds may be missed or misidentified; review the results.
- Automatic burst grouping depends on camera metadata and has primarily been validated with the Sony α7 V. Camera-to-iPhone Personal Hotspot validation is still pending.
- Time and location come from photo metadata and remain empty when absent; phone location tracking is not implemented. Exports contain records rather than image files. Direct eBird upload and import-ready eBird checklists are not yet available.

---

开发与构建说明 / Development and build instructions: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)
