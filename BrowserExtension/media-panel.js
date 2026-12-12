// Keep File objects in this tab, in a closed shadow root, so the extension
// popup can close while the user chooses a folder and reviews the matches.
;(() => {
  const media = globalThis.insBirdingMedia
  const prior = globalThis.insBirdingPanel
  if (prior?.host?.isConnected && prior.id === media.checklistID(location.href)) {
    prior.host.scrollIntoView({block:"nearest"})
    return {opened:true}
  }
  prior?.host?.remove()
  let page
  try { page = media.scan() }
  catch (error) { return {error:error.message} }

  const id = page.id
  const pending = prior?.id === id ? prior.pending : new Set()
  const host = document.createElement("div")
  const root = host.attachShadow({mode:"closed"})
  const style = new CSSStyleSheet()
  style.replaceSync('\
    :host{all:initial;position:fixed;z-index:2147483647;right:14px;top:14px;width:min(490px,96vw);color-scheme:light;font:14px/1.5 system-ui,sans-serif;color:#183337}\
    *{box-sizing:border-box} [hidden]{display:none!important}\
    section{background:#f6f9f8;border:1px solid #daebe5;border-radius:17px;box-shadow:0 10px 40px #00191855;display:flex;flex-direction:column;max-height:calc(100vh - 28px);overflow:auto;padding:17px;gap:12px}\
    header,.bar,.entry,label{display:flex;align-items:center;gap:10px}header,.bar{justify-content:space-between}\
    h2{font-size:17px;margin:0}small,p{display:block;font-size:12px;color:#4b6260;margin:0;overflow-wrap:anywhere}\
    strong{display:block;font-weight:600;font-size:13px;overflow-wrap:anywhere}\
    button,select{font:inherit;border-radius:9px;cursor:pointer;color:#075d53;background:#e0f1ec;padding:8px 12px;border:0;font-weight:600}\
    select{background:white;border:1px solid #c8d9d4;max-width:155px;font-size:13px;padding:5px;font-weight:500;color:#183337}\
    button:disabled,select:disabled{opacity:.5;cursor:default}button:not(:disabled):hover{filter:brightness(.94)}\
    button.main{background:#007568;color:white}button.subtle{padding:5px 8px;background:transparent;font-size:13px}\
    .list{overflow:auto;min-height:72px;border:1px solid #d9e6e1;background:white;border-radius:10px}\
    .entry{padding:9px 10px}.entry+.entry{border-top:1px solid #e5edeb}.entry>div{flex:1;min-width:0}\
    .choice{margin:4px 5px 0 0;padding:3px 8px;font-size:12px;border-radius:6px}\
    input[type=checkbox]{accent-color:#007568;width:17px;height:17px;flex:none;margin:0}label{font-size:13px;cursor:pointer}\
    .notice{font-size:13px;background:#e2f2ec;color:#005547;border-radius:8px;padding:9px 11px}.warn{color:#935008}\
    .notice.warn{background:#fff0dc}.notice:empty{display:none}\
  ')
  root.adoptedStyleSheets = [style]

  const element = (tag, text="", className="") => {
    const node = document.createElement(tag)
    node.className = className
    node.textContent = text
    return node
  }
  function button(text, className, fn) {
    const node = element("button",text,className)
    node.type = "button"
    node.onclick = event => { if (event.isTrusted) fn() }
    return node
  }
  function checkbox() {
    const node = element("input")
    node.type = "checkbox"
    return node
  }
  const panel = element("section")
  panel.setAttribute("aria-label","InsBirding 照片匹配")
  const header = element("header")
  const headline = element("div")
  headline.append(element("h2","InsBirding · 添加照片"),element("small","清单 " + id + " · " + page.targets.size + " 种鸟"))
  let rows = [], busy = false, stopping = false
  const close = button("关闭","subtle",()=>{
    if (busy) return
    rows = []
    host.remove()
    globalThis.insBirdingPanel = {id,pending}
  })
  header.append(headline, close)
  const picker = element("input")
  picker.type = "file"
  picker.multiple = true
  picker.webkitdirectory = true
  picker.hidden = true
  const fileBar = element("div","","bar")
  const folder = button("选择照片文件夹…","main",()=>picker.click())
  const summary = element("strong","仅处理第一层")
  fileBar.append(folder, summary)
  const hint = element("p","按「鸟名_原文件名」匹配 JPEG、PNG、TIFF。自动跳过已添加的同名文件、-2 等虚拟副本及超过 10 MB 的照片。")
  const options = element("div","","bar")
  const counts = element("strong")
  const toggle = button("取消全选","subtle",()=>{
    const clear = rows.some(row=>row.checked)
    for (const row of rows) row.checked = false
    if (!clear) {
      const used = new Map()
      for (const row of rows) {
        const target = row.target
        if (!target?.input) continue
        const total = used.get(target.code) ?? target.count
        if (total >= media.limit) continue
        row.checked = true
        used.set(target.code,total+1)
      }
    }
    update(true)
  })
  options.append(counts, toggle)
  const list = element("div","","list")
  const notice = element("p","","notice")
  notice.setAttribute("role","status")
  const consent = element("label")
  const check = checkbox()
  consent.append(check,element("span","我已核对清单、照片及鸟种。点击上传后，eBird 会立即接收照片并归档。"))
  check.onchange = ()=>update(false)
  const submit = button("上传所选照片","main",send)
  const stop = button("停止后续上传","",()=>{
    stopping = true
    stop.disabled = true
  })
  panel.append(header,fileBar,picker,hint,options,list,notice,consent,submit,stop)
  root.append(panel)
  document.body.append(host)
  globalThis.insBirdingPanel = {host,id,pending}
  const message = (text,warning=false)=>{
    notice.textContent = text
    notice.className = warning ? "notice warn" : "notice"
  }

  function update(reset) {
    if (reset) check.checked = false
    const totals = new Map()
    let total = 0
    for (const row of rows) if (row.checked) {
      total++
      const t = row.target
      totals.set(t.code,(totals.get(t.code) ?? t.count)+1)
    }
    for (const row of rows) {
      const t = row.target
      const full = t && (totals.get(t.code) ?? t.count) >= media.limit
      row.box.checked = row.checked
      row.box.disabled = busy || !t?.input || (!row.checked && full)
      row.select.disabled = busy
      row.shortcuts.hidden = busy || !!t
      row.caption.textContent = row.result || (!t ? row.note : !t.input ? "网页暂不可添加" :
        !row.checked && full ? "该鸟种已选满 10 个媒体" :
        (row.manual ? "手动指定" : "鸟名匹配") + " · 网页已有 " + t.count + " 个媒体")
      row.caption.className = row.box.disabled && !row.checked ? "warn" : ""
    }
    counts.textContent = "已选 " + total + " 张 · " + totals.size + " 种鸟"
    toggle.textContent = total ? "取消全选" : "全选可上传"
    toggle.disabled = busy
    folder.disabled = close.disabled = busy
    options.hidden = list.hidden = !rows.length
    consent.hidden = submit.hidden = busy || !rows.length
    stop.hidden = !busy
    submit.textContent = "上传 " + total + " 张照片到 eBird"
    submit.disabled = !total || !check.checked || busy
  }

  function render(row) {
    const line = element("div","","entry")
    row.box = checkbox()
    row.box.setAttribute("aria-label","选择 " + row.file.name)
    row.box.onchange = ()=>{
      row.checked = row.box.checked
      update(true)
    }
    const info = element("div")
    row.caption = element("small")
    info.append(element("strong",row.file.name),row.caption)
    row.shortcuts = element("div")
    for (const t of row.suggestions) {
      const choose = button(t.name,"choice",()=>{
        row.select.value = t.code
        row.select.onchange()
      })
      choose.disabled = !t.input || t.count >= media.limit
      row.shortcuts.append(choose)
    }
    info.append(row.shortcuts)
    row.select = element("select")
    row.select.setAttribute("aria-label",row.file.name + " 的主鸟种")
    row.select.add(new Option("选择鸟种…",""))
    for (const target of page.targets.values()) {
      const opt = new Option(target.name,target.code)
      opt.disabled = !target.input || target.count >= media.limit
      row.select.add(opt)
    }
    row.select.value = row.target?.code || ""
    row.select.onchange = ()=>{
      row.target = page.targets.get(row.select.value)
      row.manual = true
      row.checked = false
      row.note = "请选择主鸟种"
      update(true)
      if (!row.box.disabled) { row.checked = true; update(true) }
    }
    line.append(row.box,info,row.select)
    return line
  }

  picker.onchange = ()=>{
    if (busy || !picker.files.length) return
    rows = []
    list.replaceChildren()
    message("")
    try {
      page = media.scan()
      if (page.id !== id) throw Error("清单已切换，请关闭面板后重新打开。")
      const result = media.collect(picker.files,page,pending)
      const s = result.skipped
      rows = result.rows
      summary.textContent = rows.length + " 张待核对"
      hint.textContent = "已跳过同名 " + (s.existing+s.repeated) + " 张、副本 " + s.copies +
        " 张、大小或格式不符 " + (s.size+s.unsupported) + " 个。每种最多 10 个媒体。"
      if (!rows.length) message("这个文件夹没有需要添加的新照片。")
      if (rows.some(row=>row.suggestions.length || row.file.name.split("_")[0].includes("+"))) {
        message("同框照片只上传一次。请选择主鸟种，其他鸟种可在网页的 Additional Species 中标记。")
      }
      list.replaceChildren(...rows.map(render))
    } catch (error) { message(error.message,true) }
    picker.value = ""
    update(true)
  }

  async function send() {
    if (!check.checked || busy) return
    const groups = new Map()
    for (const row of rows) if (row.checked) {
      if (!groups.has(row.target)) groups.set(row.target,[])
      groups.get(row.target).push(row)
    }
    if (!groups.size) return
    busy = true
    stopping = stop.disabled = false
    update(true)
    let sent = 0, skipped = 0
    try {
      for (const [target, group] of groups) {
        if (stopping || !host.isConnected) break
        message("正在添加 " + target.name + " · 已交给网页 " + sent + " 张")
        const batch = media.deliver(id,target,group,pending)
        sent += batch.length
        skipped += group.length-batch.length
        for (const row of group) row.result = batch.includes(row) ? "已交给网页" : "已存在，已跳过"
        update(false)
        // Never resend a change event if the page is slow or rejects a file.
        const deadline = Date.now() + 30000
        while (batch.length && !media.displayed(id,target,batch) && !stopping) {
          if (Date.now() > deadline) throw Error("尚未确认网页显示全部文件名，已停止后续上传。请在网页核对进度。")
          await new Promise(resolve=>setTimeout(resolve,250))
        }
      }
      message((stopping ? "已停止。" : "") + "已交给网页 " + sent + " 张，新增重名跳过 " + skipped +
        " 张。请在 eBird 核对上传结果及进度。")
    } catch (error) {
      message("已交给网页 " + sent + " 张。" + error.message,true)
    } finally {
      busy = false
      stop.hidden = consent.hidden = submit.hidden = options.hidden = true
      folder.disabled = close.disabled = false
      folder.textContent = "重新选择文件夹…"
      summary.textContent = "已交给网页 " + sent + " 张"
      for (const row of rows) if (!row.result) row.caption.textContent = row.checked ? "未发送" : "未选择"
    }
  }
  update(true)
  return {opened:true}
})()
