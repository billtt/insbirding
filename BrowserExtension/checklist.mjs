// Plain data only. Never inject names or other clipboard text as HTML or selectors.
export function parseDraft(text) {
  if (!text || text.length > 1_000_000) throw Error("请粘贴 InsBirding 的整批补录数据。")
  let draft
  try { draft = JSON.parse(text) } catch { throw Error("请用 App 的「复制给电脑扩展」或补录文件，不支持普通分享记录。") }
  if (draft?.format !== "InsBirding/eBird-1" || !Array.isArray(draft.entries) ||
      !draft.entries.length || draft.entries.length > 2000) throw Error("补录格式不正确，或没有选中鸟种。")
  if (!/^\d{4}-\d\d-\d\d$/.test(draft.date) || !Number.isFinite(Date.parse(draft.date)) ||
      new Date(draft.date).toISOString().slice(0,10) !== draft.date) throw Error("补录日期无效。")
  for (const entry of draft.entries) {
    if (!entry || typeof entry.name !== "string" || !entry.name.trim() ||
        [entry.name, entry.english, entry.scientific].some(key => typeof key !== "string" || key.length > 300) ||
        (entry.code != null && (typeof entry.code !== "string" || !/^[a-z0-9]{1,32}$/i.test(entry.code))) ||
        !Number.isSafeInteger(entry.count) || entry.count < 1 || entry.count > 99999999 ||
        typeof entry.estimated !== "boolean") throw Error("鸟名、代码或数量无效，请在 App 中核对后重新复制。")
  }
  return draft
}

export function readDate(labels) {
  const months = "jan feb mar apr may jun jul aug sep oct nov dec".split(" ")
  const pad = value => String(value).padStart(2, "0")
  for (const label of labels) {
    const value = label.normalize("NFKC").replace(/\s+/g," ").trim()
    const iso = value.match(/\b(\d{4})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})(?:日|\b)/)
    if (iso) return [iso[1], pad(iso[2]), pad(iso[3])].join("-")
    const en = value.toLowerCase().match(/\b(?:([a-z]{3})[a-z]* (\d{1,2})|(\d{1,2}) ([a-z]{3})[a-z]*),? (\d{4})\b/)
    if (en) {
      const month = months.indexOf(en[1] ?? en[4]) + 1
      if (month) return [en[5], pad(month), pad(en[2] ?? en[3])].join("-")
    }
  }
  return null
}

function normalize(text) {
  return text.normalize("NFKC").trim().replace(/\s+/g, " ").toLowerCase()
}

export function matchEntries(entries, fields) {
  const result = entries.map(entry => {
    const labels = new Set([entry.name, entry.english, entry.scientific].map(normalize).filter(Boolean))
    const matches = fields.filter(field => entry.code ?
      field.code === entry.code.toLowerCase() : labels.has(normalize(field.label)))
    if (!matches.length) return { entry, status: "missing" }
    if (matches.length > 1) return { entry, status: "duplicate" }
    const field = matches[0]
    let status = entry.code ? "code" : "name"
    if (!field.editable) status = "locked"
    else if (field.value === String(entry.count)) status = "same"
    else if (field.value !== "") status = /^(?:\d+|x)$/i.test(field.value) ? "replace" : "conflict"
    return { entry, field, status }
  })
  const seen = new Map()
  for (const row of result) {
    if (!row.field) continue
    const prior = seen.get(row.field.code)
    if (prior) prior.status = row.status = "duplicate"
    seen.set(row.field.code, row)
  }
  return result
}

// Self-contained because chrome.scripting serializes the function. No requests,
// site APIs, cookies, hidden form fields, button clicks or form submissions.
export function checklistPage(request) {
  const page = new URL(location.href)
  const id = page.searchParams.get("subID")
  if (page.protocol !== "https:" || !["ebird.org","www.ebird.org"].includes(page.hostname) ||
      !/\/edit\/checklist\/?$/.test(page.pathname) || !/^S\d+$/.test(id)) {
    return { error: "请先在 eBird 打开原清单，点击 Edit Species，再使用扩展。" }
  }
  const visible = node => node.getClientRects().length && getComputedStyle(node).visibility === "visible"
  const dates = Array.from(document.querySelectorAll(".SubmitPageHeading-meta-item"))
    .filter(visible).map(node => node.innerText.trim()).filter(text => /\b\d{4}\b/.test(text))
  const rows = []
  for (const input of document.querySelectorAll(".SubmitChecklist-species input.sc")) {
    if (!visible(input) || !["tel","text","number"].includes(input.type)) continue
    const code = input.id
    if (!/^[a-z0-9]+$/.test(code) || input.name !== "sp['" + code + "']['count'].count") continue
    const label = input.closest(".SubmitChecklist-species")?.querySelector(".SubmitChecklist-species-name")?.innerText.trim()
    if (label) rows.push({ input, code, label })
  }
  if (!rows.length) return { error: "没有找到可见的鸟种数量框。请在 Edit Species 页面显示完整鸟种列表，再重试。" }
  const editable = input => !input.disabled && !input.readOnly && !input.matches(":disabled")
  if (!request) {
    const fields = rows.map(({ input, code, label }) => ({ code, label, value: input.value, editable: editable(input) }))
    return { id, dates, fields }
  }
  if (id !== request.id || JSON.stringify(dates) !== JSON.stringify(request.dates)) {
    return { error: "清单已切换，请重新预览。" }
  }
  const written = []
  for (const item of request.items) {
    const matches = rows.filter(row => row.code === item.code)
    if (matches.length !== 1 || matches[0].label !== item.label ||
        !Number.isSafeInteger(item.count) || item.count < 1 || item.count > 99999999) continue
    const { input } = matches[0]
    const value = String(item.count)
    // An ordinary fill is blank-only. Only an explicitly selected replacement
    // carries the exact old value from the preview, never from the draft.
    const expected = item.replaceValue ?? ""
    if (typeof expected !== "string" || (expected !== "" && !/^(?:\d+|x)$/i.test(expected)) ||
        expected === value || (input.maxLength > 0 && value.length > input.maxLength)) continue
    const unchanged = () => input.isConnected && visible(input) && editable(input) && input.value === expected
    if (!unchanged()) continue
    input.focus({ preventScroll: true })
    if (!unchanged()) continue
    input.value = value
    input.dispatchEvent(new Event("input", { bubbles: true }))
    input.dispatchEvent(new Event("change", { bubbles: true }))
    input.blur()
    written.push({ input, value, code: item.code })
  }
  return { filled: written.filter(({input, value}) => input.isConnected && input.value === value).map(row => row.code) }
}
