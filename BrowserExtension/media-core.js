// Injected on demand in the extension's isolated world. Only public page
// controls are used. No checklist data or files are sent to the popup.
globalThis.insBirdingMedia = (() => {
  const key = value => value.trim().normalize("NFC").toLowerCase()
  const birdKey = name => key(name).replace(/\s+/g, "")
  const types = { jpg:"image/jpeg", jpeg:"image/jpeg", png:"image/png", tif:"image/tiff", tiff:"image/tiff" }
  const limit = 10

  function checklistID(url) {
    const page = new URL(url)
    return page.protocol === "https:" && ["ebird.org","www.ebird.org"].includes(page.host) &&
      page.pathname.match(/^\/(?:[a-z-]+\/)?checklist\/(S\d+)\/media\/?$/i)?.[1]
  }

  function species(row) {
    const link = row.querySelector(".Observation-species a.Species")
    const code = link?.getAttribute("href")?.match(/\/species\/([a-z0-9]+)\/?(?:[?#].*)?$/i)?.[1]
    const name = link?.querySelector(".Species-common")?.textContent.trim()
    return {code,name}
  }

  function scan() {
    const id = checklistID(location.href)
    if (!id) throw Error("请先从 eBird 清单进入 Add Media 或 Manage Media。")
    const uploaded = new Set()
    for (const media of document.querySelectorAll(".MediaUpload")) {
      const name = media.querySelector(".MediaUpload-mediaFileName")?.textContent.trim()
      if (!name) throw Error("已有媒体的文件名尚未显示。请等页面加载或上传完成后重新预览。")
      uploaded.add(key(name))
    }
    const targets = new Map()
    for (const row of document.querySelectorAll(".Observation")) {
      // Checklist-level categories such as Habitat are not species.
      const {code,name} = species(row)
      if (!code || !name) continue
      const count = row.querySelectorAll(".MediaUpload").length
      const badge = row.querySelector(".Observation-tools strong")?.textContent.trim()
      if (badge && /^\d+$/.test(badge) && Number(badge) > count) {
        throw Error("有媒体的文件名尚未加载。请展开媒体列表，加载完成后重新预览。")
      }
      const controls = row.querySelectorAll('.Observation-tools form input[type="file"]')
      const input = controls.length === 1 ? controls[0] : null
      const button = input?.closest("form")?.querySelector("button")
      const editable = input?.isConnected && !input.matches(":disabled") && button?.getClientRects().length &&
        !button.matches(':disabled,[aria-disabled="true"]') && getComputedStyle(button).visibility === "visible"
      if (targets.has(code)) targets.get(code).input = null
      else targets.set(code, {code, name, count, input: editable ? input : null})
    }
    if (!targets.size) throw Error("未找到鸟种。请在 Manage Media 中展开 Observation media，等待页面加载。")
    return { id, uploaded, targets }
  }

  function collect(files, page, pending) {
    const byName = new Map()
    for (const target of page.targets.values()) {
      const name = birdKey(target.name)
      byName.set(name, byName.has(name) ? null : target)
    }
    const rows = [], seen = new Set(), selected = new Map()
    const skipped = { copies:0, existing:0, repeated:0, unsupported:0, size:0 }
    for (const file of Array.from(files).sort((a,b)=>a.name.localeCompare(b.name,"zh",{numeric:true}))) {
      if (file.name.startsWith(".") || (file.webkitRelativePath || "").split("/").length > 2) continue
      const full = key(file.name)
      const dot = full.lastIndexOf(".")
      const type = dot > 0 && Object.hasOwn(types, full.slice(dot+1)) && types[full.slice(dot+1)]
      if (!type || (file.type && !/^image\/(?:jpe?g|x-png|png|tiff)$/i.test(file.type))) {
        skipped.unsupported++
        continue
      }
      const stem = full.slice(0,dot)
      if (/-(?:[2-9]|[1-9]\d+)$/.test(stem)) { skipped.copies++; continue }
      if (page.uploaded.has(full) || pending.has(full)) { skipped.existing++; continue }
      if (seen.has(full)) { skipped.repeated++; continue }
      if (!file.size || file.size > 10 * 1024 * 1024) { skipped.size++; continue }
      seen.add(full)
      const split = stem.indexOf("_")
      const names = split > 0 ? stem.slice(0,split).split("+").map(birdKey) : []
      const target = names.length === 1 ? byName.get(names[0]) : null
      const note = names.length > 1 ? "同框多种鸟，请选主鸟种" : !target ? "未唯一匹配，请手选" : ""
      const suggestions = names.length > 1 ? [...new Set(names.map(n=>byName.get(n)).filter(Boolean))] : []
      const row = {file, type, full, target, note, suggestions, checked:false}
      if (target) {
        const used = selected.get(target.code) || 0
        if (!target.input) row.note = "网页暂不可添加"
        else if (target.count + used < limit) {
          row.checked = true
          selected.set(target.code,used+1)
        }
      }
      rows.push(row)
    }
    return {rows,skipped}
  }

  // The browser may re-render the entire list after each change. Resolve
  // the species control afresh and compare against the original preview.
  function deliver(id, target, group, pending) {
    const now = scan()
    if (now.id !== id) throw Error("清单已切换，已停止。请重新打开扩展。")
    const current = now.targets.get(target.code)
    if (!current?.input || current.name !== target.name) throw Error("鸟种或上传入口已变化，请重新预览。")
    const input = current.input
    const batch = group.filter(row => !now.uploaded.has(row.full) && !pending.has(row.full))
    if (!batch.length) return []
    if (current.count + batch.length > limit || (batch.length > 1 && !input.multiple)) {
      throw Error(target.name + " 的可添加数量已变化，请重新预览。")
    }
    const transfer = new DataTransfer()
    for (const {file,type} of batch) {
      // Strip webkitRelativePath. Preserve file name, bytes and metadata.
      transfer.items.add(new File([file],file.name,{type,lastModified:file.lastModified}))
    }
    input.files = transfer.files
    if (input.files.length !== batch.length) throw Error("网页未接收所选照片，请检查上传入口。")
    for (const row of batch) pending.add(row.full)
    input.dispatchEvent(new Event("change",{bubbles:true}))
    return batch
  }

  function displayed(id, target, batch) {
    if (checklistID(location.href) !== id) throw Error("清单已切换，已停止。")
    for (const row of document.querySelectorAll(".Observation")) {
      const {code,name} = species(row)
      if (name !== target.name || code !== target.code) continue
      const names = new Set(Array.from(row.querySelectorAll(".MediaUpload-mediaFileName"), n=>key(n.textContent)))
      return batch.every(item=>names.has(item.full))
    }
    return false
  }

  return { scan, collect, deliver, displayed, limit, checklistID }
})()
