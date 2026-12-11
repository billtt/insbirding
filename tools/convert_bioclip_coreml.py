from pathlib import Path
import os,json,time,sys
os.environ['HF_HUB_OFFLINE']='1'
import torch,numpy as np,coremltools as ct
from safetensors import safe_open
from open_clip.model import _build_vision_tower,CLIPVisionCfg
root=Path(os.environ.get('INSBIRDING_ASSETS',str(Path(__file__).resolve().parents[1])));out=root/'work/coreml';out.mkdir(parents=True,exist_ok=True)
torch.set_num_threads(6)
cfg=json.loads((root/'work/model/open_clip_config.json').read_text())['model_cfg']
print('Constructing official BioCLIP 2.5 vision encoder',flush=True)
visual=_build_vision_tower(cfg['embed_dim'],CLIPVisionCfg(**cfg['vision_cfg'])).eval()
with safe_open(str(root/'work/model/open_clip_model.safetensors'),framework='pt') as f:
 state={k[7:]:f.get_tensor(k).float() for k in f.keys() if k.startswith('visual.')}
 scale=f.get_tensor('logit_scale').float().exp()
visual.load_state_dict(state,strict=True);del state
class BirdClassifier(torch.nn.Module):
 def __init__(self):
  super().__init__();self.visual=visual
  self.register_buffer('vectors',torch.from_numpy(np.load(root/'work/bird_embeddings.npy')))
  self.register_buffer('logit_scale',scale)
 def forward(self,pixels):
  features=self.visual(pixels)
  features=features/features.norm(dim=-1,keepdim=True)
  return (features@self.vectors)*self.logit_scale
model=BirdClassifier().eval()
print('parameters',sum(p.numel() for p in visual.parameters()),'scale',float(scale),'vectors',list(model.vectors.shape),flush=True)
example=torch.zeros(1,3,224,224)
with torch.inference_mode():
 print('Tracing',flush=True)
 traced=torch.jit.trace(model,example,check_trace=False)
 print('Converting to Core ML FP16',flush=True)
 ml=ct.convert(traced,inputs=[ct.TensorType(name='pixels',shape=example.shape,dtype=np.float32)],outputs=[ct.TensorType(name='logits',dtype=np.float32)],convert_to='mlprogram',minimum_deployment_target=ct.target.iOS17,compute_precision=ct.precision.FLOAT16,skip_model_load=True)
 ml.author='Imageomics; converted locally for InsBirding'
 ml.short_description='Real BioCLIP 2.5 ViT-H/14 image encoder with 10785 global bird embeddings. Input is normalized RGB, 224x224.'
 ml.user_defined_metadata['source_model']='imageomics/bioclip-2.5-vith14'
 ml.user_defined_metadata['source_revision']='6e3d04e3d6522012c88181085c5ae666e14c45cd'
 ml.user_defined_metadata['precision']='float16'
 ml.save(str(out/'BioCLIPBirds.mlpackage'))
 names=json.loads((root/'work/bird_names.json').read_text());cross=json.loads((root/'outputs/name_crosswalk.json').read_text())
 en={x['sciName']:x for x in json.loads((root/'work/ebird-en.json').read_text())};zh={x['sciName']:x for x in json.loads((root/'work/ebird-zh.json').read_text())}
 labels=[]
 for name in names:
  sci=' '.join(name[0][-2:]);n=cross.get(sci,{})
  labels.append(dict(scientificName=sci,chineseName=n.get('chinese_name') or zh.get(sci,{}).get('comName',sci),englishName=n.get('english_name') or en.get(sci,{}).get('comName',name[1]),ebirdCode=en.get(sci,{}).get('speciesCode')))
 (out/'bird_labels.json').write_text(json.dumps(labels,ensure_ascii=False))
 print('Saved',out/'BioCLIPBirds.mlpackage',flush=True)
