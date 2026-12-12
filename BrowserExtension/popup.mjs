import { parseDraft, readDate, matchEntries, checklistPage } from "./checklist.mjs"

const $ = id => document.getElementById(id)
let preview
const chosen = () => preview.matches.filter(row => row.box?.checked)

const isMedia = url => /^https:\/\/(?:www\.)?ebird\.org\/(?:[a-z-]+\/)?checklist\/S\d+\/media\/?(?:[?#]|$)/i.test(url)
chrome.tabs.query({active:true, currentWindow:true}).then(([tab]) => {
  $("counts").hidden = isMedia(tab?.url)
})

$("media").onclick = async () => {
  $("error").textContent = ""
  $("media").disabled = true
  try {
    const [tab] = await chrome.tabs.query({active:true, currentWindow:true})
    if (!isMedia(tab?.url)) {
      $("error").textContent = "请先打开 eBird 清单，点击 Add Media 或 Manage Media。"
      return
    }
    const [response] = await chrome.scripting.executeScript({
      target:{tabId:tab.id}, files:["media-core.js","media-panel.js"]
    })
    if (response?.result?.opened) window.close()
    else $("error").textContent = response?.result?.error || "无法打开照片匹配面板，请重新加载页面。"
  } catch {
    $("error").textContent = "无法读取媒体页面，请重新打开扩展。"
  } finally { $("media").disabled = false }
}

async function execute(target, request = null) {
  let response
  try {
    ;[response] = await chrome.scripting.executeScript({ target, func: checklistPage, args: [request] })
  } catch {
    throw Error("无法读取原页面。请检查当前是否为 eBird 的 Edit Species 页面，然后重新预览。")
  }
  if (!response?.result || response.result.error) {
    throw Error(response?.result?.error || "网页结构发生变化，请重新打开物种编辑页。")
  }
  return response
}

function update() {
  const selected = chosen()
  const replacing = selected.filter(row => row.status === "replace").length
  $("fill").textContent = "填写 " + selected.length + " 种" + (replacing ? "（含替换 " + replacing + " 种）" : "")
  $("fill").disabled = !$("check").checked || !selected.length
  const codes = preview.matches.filter(row => row.status === "code")
  $("select").hidden = !codes.length
  $("select").textContent = codes.every(row => row.box.checked) ? "取消代码匹配空白项" : "全选代码匹配空白项"
}

function showRow(row) {
  const { entry, field, status } = row
  const note = {
    code: "代码匹配 · " + field?.label, name: "仅鸟名匹配，请确认 · " + field?.label,
    replace: (entry.code ? "勾选替换" : "仅鸟名匹配，勾选替换") + " · " + field?.label,
    same: "已记录，数量相同", conflict: "网页已有其他内容，请手动核对",
    missing: "列表中未匹配，请在网页查找", locked: "网页禁止编辑", duplicate: "重复或歧义，已跳过",
    filled: "已填入，尚未保存", changed: "页面有变动，请手动核对"
  }
  const selectable = ["code", "name", "replace"].includes(status)
  const element = document.createElement(selectable ? "label" : "div")
  element.className = "row"
  if (selectable) {
    const box = document.createElement("input")
    box.type = "checkbox"
    box.checked = status === "code"
    box.addEventListener("change", update)
    element.append(box)
    row.box = box
  }
  const title = document.createElement("span")
  title.textContent = entry.name
  const description = document.createElement("small")
  description.textContent = note[status]
  if (!["code","same","filled"].includes(status)) description.className = "review"
  title.append(description)
  const count = document.createElement("b")
  const previous = (status === "replace" || status === "filled") && field.value ? field.value + " → " : ""
  count.textContent = previous + (entry.estimated ? "估 " : "") + entry.count + " 只"
  element.append(title, count)
  return element
}

function reset() {
  preview = null
  $("error").textContent = $("result").textContent = ""
  $("review").hidden = $("back").hidden = true
  $("start").hidden = $("controls").hidden = $("confirm").hidden = false
  $("check").checked = false
  $("rows").replaceChildren()
}

$("back").onclick = reset
$("open").onclick = () => $("file").click()
$("file").onchange = async () => {
  const file = $("file").files[0]
  if (!file) return
  $("file").value = ""
  $("error").textContent = ""
  try {
    if (file.size > 1_000_000) throw Error("文件过大，请选择 InsBirding 的 eBird 补录文件。")
    const value = await file.text()
    parseDraft(value)
    $("source").value = value
  } catch (error) { $("error").textContent = error.message }
}

$("preview").onclick = async () => {
  reset()
  $("preview").disabled = true
  try {
    const draft = parseDraft($("source").value.trim())
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true })
    if (!/^https:\/\/(www\.)?ebird\.org\//.test(tab?.url)) throw Error("请在 eBird 的 Edit Species 页面打开扩展。")
    const { result, documentId } = await execute({ tabId: tab.id })
    const date = readDate(result.dates)
    if (date && date !== draft.date) throw Error("清单日期 " + date + " 与补录日期 " + draft.date + " 不同，请切换到正确的清单。")
    const matches = matchEntries(draft.entries, result.fields)
    const open = matches.filter(row => ["code","name"].includes(row.status)).length
    const replacements = matches.filter(row => row.status === "replace").length
    preview = { tabId: tab.id, documentId, id: result.id, dates: result.dates, matches }
    $("day").textContent = draft.date + " · " + matches.length + " 种鸟"
    $("summary").textContent = (date ? "日期已匹配。" : "无法识别网页日期，请人工核对。") +
      "可补填 " + open + " 种，可替换 " + replacements + " 种。"
    $("rows").replaceChildren(...matches.map(showRow))
    $("start").hidden = true
    $("review").hidden = $("back").hidden = false
    $("confirm").hidden = $("controls").hidden = !open && !replacements
    update()
  } catch (error) { $("error").textContent = error.message }
  finally { $("preview").disabled = false }
}

$("check").onchange = update
$("select").onclick = () => {
  const clear = preview.matches.filter(row => row.status === "code").every(row => row.box.checked)
  for (const row of preview.matches) if (row.status === "code") row.box.checked = !clear
  update()
}

$("fill").onclick = async () => {
  if (!preview || !$("check").checked || !chosen().length) return
  const { tabId, documentId, id, dates, matches } = preview
  const selected = chosen()
  const items = selected.map(({ entry, field, status }) => {
    const item = { code: field.code, label: field.label, count: entry.count }
    if (status === "replace") item.replaceValue = field.value
    return item
  })
  $("fill").disabled = $("back").disabled = true
  $("controls").hidden = $("confirm").hidden = true
  for (const row of matches) if (row.box) row.box.disabled = true
  try {
    const target = documentId ? { tabId, documentIds: [documentId] } : { tabId }
    const { result } = await execute(target, { id, dates, items })
    for (const row of selected) row.status = result.filled.includes(row.field.code) ? "filled" : "changed"
    const report = matches.filter(row => !row.box || selected.includes(row))
    $("rows").replaceChildren(...report.map(showRow))
    const replaced = selected.filter(row => row.status === "filled" && row.field.value !== "").length
    $("summary").textContent = "已补填 " + (result.filled.length - replaced) + " 种，已替换 " + replaced + " 种。"
    $("result").textContent = "尚未保存。请返回网页核对数量，处理需要补充说明的记录，最后点击 Save。"
  } catch (error) { $("error").textContent = error.message }
  finally { $("back").disabled = false }
}
