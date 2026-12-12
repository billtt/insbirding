# 给已经提交的 eBird 清单补录

InsBirding 的 Chrome / Edge 扩展有两个入口。**Edit Species** 用于补录数量，最后由你点 **Save**。**Add Media / Manage Media** 用于按文件名匹配照片，点击上传就会把勾选的文件交给 eBird。

## 安装一次

1. Chrome 打开 `chrome://extensions`，Edge 打开 `edge://extensions`。
2. 开启「开发者模式」，点击「加载已解压的扩展程序」。
3. 选择仓库中的 [BrowserExtension](../BrowserExtension) 文件夹，里面有 `manifest.json`。请保留这个文件夹。以后更新代码后，在扩展管理页点「重新加载」。

参考 [Chrome 本地安装说明](https://developer.chrome.com/docs/extensions/get-started/tutorial/hello-world) 和 [Edge 本地安装说明](https://learn.microsoft.com/en-us/microsoft-edge/extensions/getting-started/extension-sideloading)。

## 补录一次观鸟

1. 在 InsBirding 里按日期打开「当日汇总」。先核对鸟名。标有「估」的数量是各拍摄时段同种鸟最大同框数量之和。请注意漏拍、误识别和重复鸟框，也要考虑听到或看到但没有拍下的个体。
2. 点每个鸟种下方的数量，可直接输入总数或按加减键。同种鸟相邻拍摄批次间隔超过 5 分钟就另起一段，按不同个体计数。正好 5 分钟仍算同一段，同一批不会拆开。例如两段分别最多拍到 2 只和 3 只，自动总数为 5 只。缺少有效时间的照片不参与分段，全部缺少时间时取单张照片的最大同框数。[eBird 的计数建议](https://support.ebird.org/en/support/solutions/articles/48000838845)强调避免重复。
3. 手调总数保留到下次打开。点「恢复自动估算」可恢复分段合计。改鸟名时会保留已填写的数量。合并两组均有手调总数的鸟种时先取较大值，请复核。
4. 点「eBird 补录」，只勾选与目标清单日期、地点和时段相符的鸟种。全天跨了多个地点时，请另行核对每张清单的数量。点「复制给电脑扩展」。如果两端没有共用剪贴板，可点右侧分享按钮，把补录 JSON 文件传到电脑。
5. 电脑登录 [My Checklists](https://ebird.org/mychecklists)，打开原清单，点 **Edit Species**。清掉物种筛选，显示完整的鸟种列表。点浏览器扩展菜单里的「InsBirding · eBird 补录」，粘贴或打开补录文件，点「匹配并预览」。
6. 核对日期、地点和预览中勾选的鸟种。日期明确不匹配时扩展会中止。精确匹配代码的空白项会预选，缺代码时完全同名的候选要自行勾选。全选按钮只影响代码匹配的空白项。
7. 网页上已有数量或 X 时，预览会显示原值和建议值，例如 `2 → 估 5 只`。默认保留原值，逐项勾选后才会用新总数替换。在这个例子里，填写后的数量为 5。数量相同、匹配不明确、找不到或禁止编辑的项目会跳过。
8. 点击「填写」后扩展会再次核对清单并跳过预览后数量已变动的鸟种。返回网页核对新旧数量，手动处理冲突、列表中没有的物种和需要补充说明的记录，最后点击页面底部 **Save**。[eBird 官方清单编辑说明](https://support.ebird.org/en/support/solutions/articles/48000625567-editing-and-sharing-checklists)

## 按鸟名添加照片

1. 准备好[已命名的 Lightroom 导出照片](DEVELOPMENT.md#mac-renamer)。在 eBird 网站上打开同一次观鸟的清单，点击 **Add Media** 或 **Manage Media**，展开 **Observation media**，等待已有媒体加载完成。
2. 点扩展里的「打开照片匹配面板」，在网页右上角选择照片文件夹。浏览器可能会先询问是否允许读取该文件夹。此时扩展只做本地预览，无需粘贴补录数据。
3. 核对文件名、清单和鸟种。例如 `白鹭_DSC001.jpg` 会预选网页中唯一匹配的白鹭。若网页鸟名的语言不同或有歧义，可在下拉框指定。遇到 `白鹭+苍鹭_DSC002.jpg`，点一个鸟名指定主鸟种，上传后可在 **Additional Species** 标记其余鸟种。[eBird 的多鸟照片说明](https://support.ebird.org/en/support/solutions/articles/48000960529)
4. 勾选确认后点击「上传」，保持页面打开，逐种检查网页上的上传状态。**照片交给 eBird 后即开始上传和归档**，文件中原有的 EXIF 也会保留。停止后续上传只会阻止尚未发送的鸟种。网页显示文件名后扩展继续下一组，最终结果以 eBird 为准。[官方上传说明](https://support.ebird.org/en/support/solutions/articles/48000825713)

只处理所选目录第一层的 JPEG、PNG、TIFF，单张最多 10 MB，每种最多 10 个媒体，已有媒体计入上限。文件名结尾为 `-2`、`-3` 等的副本一律跳过，即使同目录没有原图。扩展按当前清单已加载的完整文件名去重，忽略大小写，保留扩展名。更换文件名后无法通过此方式识别同一张图片。

每一组发送前都会再次检查清单、鸟种、文件名和剩余名额。同一页面已交给 eBird 的文件不会自动重试。遇到中断时，先确认网页上的进度，确实失败后刷新媒体页，再选同一文件夹补传。

## 不安装扩展也可以逐种复制

- 在「网页 · 鸟名」模式下，点某行的复制图标，将名字粘贴到网页的物种搜索框，然后填总数。
- 选择「手机 · 数量 + 鸟名」可复制类似 `3 白鹭` 的文字。在 eBird Mobile 打开已提交的清单，点铅笔，在搜索栏粘贴，再点正确的鸟种。[快捷录入会累加](https://support.ebird.org/en/support/solutions/articles/48000960508-ebird-mobile-tips-tricks)，已有记录请核对原数再改。
- eBird 的 [CSV 导入工具](https://support.ebird.org/en/support/solutions/articles/48000907878)按 Record Format 或 Checklist Format 创建清单。补录 JSON 供本扩展使用，无需上传到这个导入页面。

## 数据和限制

整批复制与补录文件只包含格式版本、日期、中英文鸟名、学名、物种代码、数量及是否为估计值。普通分享功能的完整记录 JSON 可能含坐标，扩展不会接受这种文件。

扩展只声明 activeTab 和 scripting 权限，按需读取当前 eBird 编辑页的物种行、日期或已有媒体文件名。所有匹配在本机完成，无后台服务，无需输入密码或 API 密钥。照片只在确认上传后交给 eBird 对应鸟种的文件选择控件。
