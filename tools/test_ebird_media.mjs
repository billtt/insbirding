import test from "node:test"
import assert from "node:assert/strict"
import { readFile } from "node:fs/promises"
import { runInNewContext } from "node:vm"

const source = await readFile(new URL("../BrowserExtension/media-core.js",import.meta.url),"utf8")
const photo = (name, extra={}) => ({name, size:500, type:"image/jpeg", webkitRelativePath:"exports/"+name, ...extra})
const saved = name => ({
  querySelector: s=>s === ".MediaUpload-mediaFileName" && name ? {textContent:name} : null
})

function observation(code,name,files=[]) {
  const button = {getClientRects:()=>[{}],matches:()=>false}
  const input = {
    multiple:true, isConnected:true, matches:()=>false, closest:()=>({querySelector:()=>button}),
    events:[], dispatchEvent(event){ this.events.push(event.type) }
  }
  const names = [...files]
  const link = { getAttribute:()=>"/species/"+code, querySelector:()=>({textContent:name}) }
  return {
    input,names,
    querySelector(selector){
      if (selector === ".Observation-species a.Species") return code ? link : null
      if (selector === ".Observation-tools strong") return {textContent:String(names.length)}
      assert.fail("Unexpected selector "+selector)
    },
    querySelectorAll(selector){
      if (selector === ".MediaUpload") return names.map(saved)
      if (selector === ".MediaUpload-mediaFileName") return names.map(textContent=>({textContent}))
      assert.equal(selector,'.Observation-tools form input[type="file"]')
      return [input]
    }
  }
}

function fixture(...rows) {
  const location = {href:"https://ebird.org/checklist/S123/media"}
  const document = {
    querySelectorAll(selector){
      if (selector === ".Observation") return rows
      assert.equal(selector,".MediaUpload")
      return rows.flatMap(row=>row.querySelectorAll(selector))
    }
  }
  class DataTransfer {
    files = []
    items = { add:file=>this.files.push(file) }
  }
  const context = {location,document,URL,DataTransfer,File,Event,getComputedStyle:()=>({visibility:"visible"})}
  const media = runInNewContext(source,context)
  const page = media.scan(), pending = new Set()
  const plan = (...files)=>media.collect(files,page,pending)
  return {media,location,page,pending,plan,rows}
}

test("only media pages and observation rows with a unique upload control qualify",()=>{
  const {media,page,location,rows} = fixture(observation(null,"Habitat"),observation("test","白鹭"))
  assert.equal(page.targets.size,1)
  assert.equal(page.targets.get("test").input,rows[1].input)
  for (const url of ["https://example.invalid/checklist/S123/media","https://ebird.org/checklist/S123","http://ebird.org/checklist/S123/media"]) {
    location.href = url
    assert.throws(()=>media.scan())
  }
  assert.throws(()=>fixture(observation("test","白鹭",[null])),/文件名/)
})

test("exclude existing names checklist-wide, virtual copies even when alone, nested folders and invalid files",()=>{
  const {plan} = fixture(observation("a","白鹭"),observation("b","苍鹭",["白鹭_é.JPG"]))
  const {rows,skipped} = plan(photo("白鹭_e\u0301.jpg"), photo("白鹭_x.jpg"), photo("白鹭_X.JPG"),
    photo("白鹭_x-2.jpg"),photo("苍鹭_y-2.JPG"),photo("苍鹭_y-13.TIF",{type:"image/tiff"}),
    photo("白鹭_z.jpeg",{webkitRelativePath:"root/nested/白鹭_z.jpeg"}),photo("白鹭_a.arw"),
    photo("白鹭_a.jpg",{size:10*1024*1024+1}),photo("白鹭_b.png",{type:"image/png"}))
  assert.equal(rows.length,2)
  assert.ok(rows.every(r=>r.checked && r.target.code==="a"))
  assert.equal(skipped.existing,1)
  assert.equal(skipped.repeated,1)
  assert.equal(skipped.copies,3)
  assert.equal(skipped.unsupported,1)
  assert.equal(skipped.size,1)
})

test("do not guess the primary species, resolve ambiguous names or exceed remaining slots",()=>{
  const {plan} = fixture(observation("a","白鹭",Array.from({length:9},(_,i)=>i+".jpg")),
    observation("b","苍鹭"),observation("c","苍鹭"))
  const {rows} = plan(...["白鹭_1.jpg","白鹭_2.jpg","白鹭+苍鹭_x.jpg","苍鹭_x.jpg","大白鹭_x.jpg","unknown.jpg"].map(n=>photo(n)))
  assert.equal(rows.filter(r=>r.checked).length,1)
  assert.equal(rows.filter(r=>r.target).length,2)
  assert.ok(rows.find(r=>r.file.name==="白鹭_1.jpg").checked)
  const mixed = rows.find(r=>r.file.name.includes("+"))
  assert.equal(mixed.checked,false)
  assert.deepEqual(Array.from(mixed.suggestions,t=>t.name),["白鹭"])
})

test("re-check existing names immediately, send each remaining file once and preserve bytes without directory paths",async()=>{
  const first = observation("a","白鹭"), second = observation("b","苍鹭")
  const {media,plan,page,pending} = fixture(first,second)
  const file = new File(["synthetic"],"白鹭_2.jpg",{type:"image/jpeg"})
  Object.defineProperty(file,"webkitRelativePath",{value:"private/白鹭_2.jpg"})
  const {rows} = plan(photo("白鹭_1.jpg"),file)
  second.names.push("白鹭_1.JPG")
  const target = page.targets.get("a")
  const batch = media.deliver(page.id,target,rows,pending)
  assert.equal(batch.length,1)
  assert.deepEqual(second.input.events,[])
  assert.deepEqual(first.input.events,["change"])
  assert.equal(first.input.files[0].name,file.name)
  assert.equal(await first.input.files[0].text(),"synthetic")
  assert.ok(!first.input.files[0].webkitRelativePath)
  assert.equal(media.displayed(page.id,target,batch),false)
  assert.equal(media.deliver(page.id,target,rows,pending).length,0)
  assert.equal(plan(file).skipped.existing,1)
  first.names.push(file.name)
  assert.equal(media.displayed(page.id,target,batch),true)
})

test("changing checklist, disabled or duplicate targets and newly exhausted capacity all block upload",()=>{
  const row = observation("a","白鹭")
  const {media,plan,page,location,pending,rows} = fixture(row)
  const group = plan(photo("白鹭_a.jpg")).rows
  const send = ()=>media.deliver(page.id,page.targets.get("a"),group,pending)
  const original = location.href
  location.href = original.replace("123","456")
  assert.throws(send,/清单/)
  location.href = original
  row.input.matches = ()=>true
  assert.throws(send,/入口/)
  row.input.matches = ()=>false
  rows.push(observation("a","白鹭"))
  assert.throws(send,/入口/)
  rows.pop()
  row.names.push(...Array.from({length:10},(_,i)=>i+".jpg"))
  assert.throws(send,/可添加/)
  assert.deepEqual(row.input.events,[])
})
