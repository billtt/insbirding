# 给已经提交的 eBird 清单补录

InsBirding 可以把同一次观鸟的鸟种和数量带到 eBird 网页编辑页。它只填写表单，最后由你点 **Save**。本工具由 InsBirding 项目提供。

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
6. 核对日期、地点和预览中勾选的鸟种。日期明确不匹配时扩展会中止。精确匹配代码的空白项会预选，缺代码时完全同名的候选要自行勾选。有数量、已记 X、匹配不明确、找不到或禁止编辑的项目会跳过。浏览器会在填写前再次核对清单及空白项。
7. 点击「填写」后返回网页。逐项核对新旧数量，手动处理冲突、列表中没有的物种和需要补充说明的记录，最后点击页面底部 **Save**。[eBird 官方清单编辑说明](https://support.ebird.org/en/support/solutions/articles/48000625567-editing-and-sharing-checklists)

## 不安装扩展也可以逐种复制

- 在「网页 · 鸟名」模式下，点某行的复制图标，将名字粘贴到网页的物种搜索框，然后填总数。
- 选择「手机 · 数量 + 鸟名」可复制类似 `3 白鹭` 的文字。在 eBird Mobile 打开已提交的清单，点铅笔，在搜索栏粘贴，再点正确的鸟种。[快捷录入会累加](https://support.ebird.org/en/support/solutions/articles/48000960508-ebird-mobile-tips-tricks)，已有记录请核对原数再改。
- eBird 的 [CSV 导入工具](https://support.ebird.org/en/support/solutions/articles/48000907878)按 Record Format 或 Checklist Format 创建清单。补录 JSON 供本扩展使用，无需上传到这个导入页面。

## 数据和限制

整批复制与补录文件只包含格式版本、日期、中英文鸟名、学名、物种代码、数量及是否为估计值。普通分享功能的完整记录 JSON 可能含坐标，扩展不会接受这种文件。

扩展只声明 activeTab 和 scripting 权限，在用户打开扩展后按需读取当前 eBird 编辑页的可见物种行和日期。所有匹配在本机完成，无后台服务，无需输入密码或 API 密钥。扩展不点击提交按钮。如果 eBird 修改页面结构或扩展无法识别编辑页，请改用逐种复制。
