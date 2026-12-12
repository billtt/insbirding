import test from "node:test"
import assert from "node:assert/strict"
import { readFile } from "node:fs/promises"
import { runInNewContext } from "node:vm"
import { parseDraft, readDate, matchEntries, checklistPage } from "../BrowserExtension/checklist.mjs"

const entry = { name: "演示鸟", english: "Example bird", scientific: "Example species", count: 3, code: "demo1", estimated: true }
const field = { label: entry.name, code: "demo1", value: "", editable: true }
const sample = { format: "InsBirding/eBird-1", date: "2000-01-02", entries: [entry] }

test("only an explicit active tab grant, no background or remote access", async () => {
  const manifest = JSON.parse(await readFile(new URL("../BrowserExtension/manifest.json",import.meta.url)))
  assert.deepEqual(manifest.permissions, ["activeTab","scripting"])
  for (const key of ["background","host_permissions","content_scripts"]) assert.equal(manifest[key], undefined)
})
test("clipboard rejects full photo exports, missing names, invalid counts and dates", () => {
  assert.deepEqual(parseDraft(JSON.stringify(sample)),sample)
  for (const value of ["{}", "bad", '{"schemaVersion":2,"batches":[]}', JSON.stringify({...sample,date:"2000-02-30"})]) {
    assert.throws(() => parseDraft(value))
  }
  for (const changes of [{count:0},{count:-2},{count:"2"},{count:3.5},{name:""},{code:"xxx[]"}]) {
    assert.throws(() => parseDraft(JSON.stringify({...sample,entries:[{...entry,...changes}]})))
  }
})
test("edit page dates are interpreted as local dates, including English and Chinese", () => {
  for (const value of ["Sun Jan 2, 2000 10:00 AM", "Sun 2 Jan 2000", "2000年1月2日", "2000/01/02"]) {
    assert.equal(readDate([value]), sample.date)
  }
  assert.equal(readDate(["01/02/2000"]), null)
})

test("prefer eBird codes, use exact names only for missing codes and reject ambiguity", () => {
  const status = (bird, ...fields) => matchEntries([bird], fields)[0].status
  const manual = {...entry, code:undefined}
  assert.equal(status(entry, {...field,label:"Another language"}), "code")
  assert.equal(status(entry, {...field,code:"other"}), "missing")
  assert.equal(status(manual, {...field,label:"Example Bird"}), "name")
  assert.equal(status(manual, {...field,label:"Example Bird (juvenile)"}), "missing")
  assert.equal(status(manual, field, field), "duplicate")
  assert.deepEqual(matchEntries([entry,manual],[field]).map(row=>row.status), ["duplicate","duplicate"])
  assert.equal(status(entry, {...field,value:"3"}), "same")
  assert.equal(status(entry, {...field,editable:false}), "locked")
  for (const value of ["2","X","0","x"]) {
    assert.equal(status(entry, {...field,value}), "replace")
    assert.equal(status(entry, {...field,value,editable:false}), "locked")
    assert.equal(status(manual, {...field,value}), "replace")
  }
  for (const value of [" ","?","2+"]) assert.equal(status(entry, {...field,value}), "conflict")
})

// Test the exact function that Chrome serializes in an isolated synthetic document.
function fakeRow(code, value = "") {
  const label = { innerText: "Example " + code }
  return {
    id:code, value, name:"sp['" + code + "']['count'].count", type:"tel", maxLength:6,
    events:[], isConnected:true, getClientRects:()=>[{}], matches:()=>false,
    closest: selector => selector === ".SubmitChecklist-species" && {
      querySelector: name => name === ".SubmitChecklist-species-name" ? label : null
    },
    focus(){ this.events.push("focus") }, blur(){ this.events.push("blur") },
    dispatchEvent(event){ this.events.push(event.type) }
  }
}
function run(inputs, request, href = "https://ebird.org/edit/checklist?subID=S123") {
  const page = {
    URL, location:{href}, Event, request, getComputedStyle:()=>({visibility:"visible"}),
    document: {
      querySelectorAll(selector) {
        if (selector === ".SubmitPageHeading-meta-item") return [{innerText:"Sun Jan 2, 2000",getClientRects:()=>[{}]}]
        assert.equal(selector,".SubmitChecklist-species input.sc")
        return inputs
      }
    }
  }
  return JSON.parse(JSON.stringify(runInNewContext("(" + checklistPage.toString() + ")(request)",page)))
}

test("preview is read-only, wrong checklist or site blocked, form changes rechecked before filling", () => {
  const controls = ["a","b","c","d","e"].map(k=>fakeRow(k))
  controls[1].value = "X"
  controls[3].readOnly = true
  controls[4].getClientRects = () => []
  const { id, dates, fields } = run(controls, null)
  assert.equal(fields.length, 4)
  assert.equal(controls[0].value, "")
  assert.deepEqual(controls[0].events, [])
  const request = {id, dates, items:fields.map(f=>({...f,count:7}))}
  assert.ok(run(controls, request, "https://example.invalid/edit/checklist?subID=S123").error)
  assert.ok(run(controls, {...request, id:"S124"}).error)
  assert.ok(run(controls, {...request, dates:[]}).error)
  controls[2].value = "4"
  assert.deepEqual(run(controls, request).filled, ["a"])
  assert.deepEqual(controls.map(v=>v.value),["7","X","4","",""])
  assert.deepEqual(controls[0].events,["focus","input","change","blur"])
  assert.deepEqual(run(controls,request).filled,[])
})

test("replace only explicitly requested, unchanged counts after preview and focus", () => {
  const controls = ["2","X","1","4","5","6","7","8","9"].map((value,i) => fakeRow("bird"+i,value))
  const { id, dates, fields } = run(controls, null)
  const items = fields.map(({code,label,value}) => ({code,label,replaceValue:value,count:12}))
  delete items[2].replaceValue
  controls[3].value = "40"
  controls[4].value = ""
  controls[5].focus = function() { this.value = "55" }
  controls[6].readOnly = true
  controls[7].maxLength = 1
  controls[8].getClientRects = () => []
  const request = {id,dates,items}
  assert.deepEqual(run(controls,request).filled,["bird0","bird1"])
  assert.deepEqual(controls.map(input=>input.value),["12","12","1","40","","55","7","8","9"])
  assert.deepEqual(controls[0].events,["focus","input","change","blur"])
  assert.deepEqual(run(controls,request).filled,[])
})

test("popup allows replacement-only previews and keeps existing values opt-in across bulk selection", async t => {
  const node = tag => ({
    tag, children: [], checked: false, hidden: false,
    addEventListener(event, listener) { this["on"+event] = listener },
    append(...items) { this.children.push(...items) },
    replaceChildren(...items) { this.children = items }
  })
  const ui = {}
  globalThis.document = {
    getElementById: id => ui[id] ??= node("element"),
    createElement: node
  }
  const controls = [fakeRow("demo1","2"),fakeRow("demo2"),fakeRow("demo3","X")]
  globalThis.chrome = {
    tabs: { query: async () => [{url:"https://ebird.org/edit/checklist?subID=S123",id:1}] },
    scripting: { executeScript: async ({args}) => [{result:run(controls,args[0]),documentId:"synthetic"}] }
  }
  t.after(() => { delete globalThis.chrome; delete globalThis.document })
  await import("../BrowserExtension/popup.mjs")
  const preview = async entries => {
    document.getElementById("source").value = JSON.stringify({...sample,entries})
    await ui.preview.onclick()
    assert.equal(ui.error.textContent,"")
  }
  const boxes = () => ui.rows.children.map(row=>row.children[0])
  await preview([entry])
  assert.equal(ui.confirm.hidden,false)
  assert.equal(ui.select.hidden,true)
  assert.equal(boxes()[0].type,"checkbox")
  assert.equal(boxes()[0].checked,false)
  assert.match(ui.rows.children[0].children.at(-1).textContent,/2 → 估 3/)
  boxes()[0].checked = true
  boxes()[0].onchange()
  assert.equal(ui.fill.disabled,true)
  ui.check.checked = true
  ui.check.onchange()
  assert.equal(ui.fill.disabled,false)
  assert.match(ui.fill.textContent,/替换 1 种/)
  await preview([entry,{...entry,code:"demo2"},{...entry,code:"demo3"}])
  assert.deepEqual(boxes().map(b=>b.checked),[false,true,false])
  boxes()[0].checked = true
  boxes()[0].onchange()
  ui.select.onclick()
  assert.deepEqual(boxes().map(b=>b.checked),[true,false,false])
  ui.select.onclick()
  assert.deepEqual(boxes().map(b=>b.checked),[true,true,false])
  ui.check.checked = true
  ui.check.onchange()
  await ui.fill.onclick()
  assert.equal(ui.error.textContent,"")
  assert.deepEqual(controls.map(input=>input.value),["3","3","X"])
  assert.match(ui.summary.textContent,/已补填 1 种，已替换 1 种/)
})
