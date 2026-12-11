from pathlib import Path
import json,hashlib,os
from PIL import Image
from torchvision import transforms
root=Path(os.environ.get('INSBIRDING_ASSETS',str(Path(__file__).resolve().parents[1])));out=root/'work/coreml/device-assets/Benchmark';out.mkdir(parents=True,exist_ok=True)
labels=json.loads((root/'outputs/reproduction/reference_labels.json').read_text())
results=json.loads((root/'outputs/precision_comparison/fp16_results.json').read_text())
pre=transforms.Compose([transforms.ToTensor(),transforms.Resize((224,224),antialias=True),transforms.Normalize((.48145466,.4578275,.40821073),(.26862954,.26130258,.27577711))])
samples=[]
for r in results:
 if r['mode']!='auto' or not r.get('primary') or str(r['id']) not in labels:continue
 data=pre(Image.open(r['path']).convert('RGB')).numpy().astype('<f4').tobytes()
 tensor=f"{r['id']:03d}.f32";(out/tensor).write_bytes(data)
 samples.append(dict(id=str(r['id']),filename=r['file'],tensorFile=tensor,expectedName=labels[str(r['id'])]['scientific_name'],macTop5=r['top5']))
assert len(samples)==56,len(samples)
(out/'manifest.json').write_text(json.dumps(samples,ensure_ascii=False,indent=2))
(root/'work/coreml/device-assets/Models/bird_labels.json').write_bytes((root/'work/coreml/bird_labels.json').read_bytes())
print('Prepared',len(samples),'existing labeled crop inputs, no new photo-directory scan')
