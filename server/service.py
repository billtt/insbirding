"""LAN-only development service. Real BioCLIP 2.5 + previously evaluated detector.
No photos are uploaded to a cloud service. Never scans photo directories.
"""
import argparse, hashlib, hmac, io, json, os, re, subprocess, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

DETECTION_REVISION = 2


def suppress_nested_birds(birds):
    """Merge strongly nested, same-species detections without renumbering birds.

    Prefer a tighter box when its detector confidence is comparable. A much
    weaker inner box may be only a head/wing, so retain the complete outer box.
    Ordinary overlap and different-species predictions are left alone.
    """
    active = list(birds)
    aliases = {}
    while True:
        duplicate = None
        for i, first in enumerate(active):
            for second in active[i+1:]:
                if not first['candidates'] or not second['candidates']:
                    continue
                if first['candidates'][0]['scientificName'] != second['candidates'][0]['scientificName']:
                    continue
                small, large = sorted((first, second), key=lambda b: b['box']['width'] * b['box']['height'])
                s, l = small['box'], large['box']
                small_area, large_area = s['width'] * s['height'], l['width'] * l['height']
                if small_area <= 0 or large_area <= 0:
                    continue
                intersection = max(0, min(s['x']+s['width'], l['x']+l['width'])-max(s['x'], l['x'])) * max(0, min(s['y']+s['height'], l['y']+l['height'])-max(s['y'], l['y']))
                if intersection / small_area < 0.9:
                    continue
                small_score, large_score = small.get('detectionScore', 0), large.get('detectionScore', 0)
                if small_area < large_area * 0.9 and small_score >= large_score * 0.7:
                    winner, loser = small, large
                elif small_score > large_score:
                    winner, loser = small, large
                else:
                    winner, loser = large, small
                duplicate = loser['id'], winner['id']
                break
            if duplicate:
                break
        if not duplicate:
            break
        loser_id, winner_id = duplicate
        aliases[loser_id] = winner_id
        active = [bird for bird in active if bird['id'] != loser_id]
    for loser_id in aliases:
        target = aliases[loser_id]
        while target in aliases:
            target = aliases[target]
        aliases[loser_id] = target
    return active, aliases


def metadata(path, filename):
    r = subprocess.run(['exiftool','-j','-n','-DateTimeOriginal','-SubSecTimeOriginal','-OffsetTimeOriginal',
        '-GPSLatitude','-GPSLongitude','-GPSLatitudeRef','-GPSLongitudeRef','-SequenceNumber','-SequenceFileNumber','-SequenceImageNumber',
        '-Model','-SerialNumber','-ReleaseMode',str(path)],capture_output=True,text=True,check=True)
    m = json.loads(r.stdout)[0]
    stamp = m.get('DateTimeOriginal')
    if stamp:
        stamp = stamp[:10].replace(':','-')+'T'+stamp[11:]
        sub = str(m.get('SubSecTimeOriginal','')).strip()
        if sub.isdigit(): stamp += '.'+sub
    # Do not invent a timezone or use the reception location for an older photo.
    seq = m.get('SequenceFileNumber') or m.get('SequenceNumber')
    key = None
    match = re.fullmatch(r'([A-Za-z_]+)(\d{4,5})(?:_\d+)?\.[Jj][Pp][Ee]?[Gg]',filename)
    if isinstance(seq,int) and seq > 0 and match and stamp and 'ILCE' in m.get('Model',''):
        # Sony frame-within-sequence + original camera file counter. Needs camera validation.
        base = (int(match[2])-seq) % (10**len(match[2]))
        key = f"{m.get('SerialNumber',m.get('Model'))}|{stamp[:10]}|{match[1]}|{base}"
    lat, lon = m.get('GPSLatitude'), m.get('GPSLongitude')
    if lat is not None and m.get('GPSLatitudeRef') == 'S': lat = -abs(lat)
    if lon is not None and m.get('GPSLongitudeRef') == 'W': lon = -abs(lon)
    if lat is None or lon is None or not (-90 <= lat <= 90 and -180 <= lon <= 180): lat = lon = None
    return dict(capturedAt=stamp,captureTimeZone=m.get('OffsetTimeOriginal'),latitude=lat,longitude=lon,
        locationSource='photo_exif' if lat is not None and lon is not None else None,
        burstKey=key,sequenceNumber=seq if isinstance(seq,int) else None,
        groupingEvidence='sony_sequence_counter_provisional' if key else 'missing_burst_metadata')


def load_primary_image(data):
    from PIL import Image, ImageOps
    with Image.open(io.BytesIO(data)) as source:
        # Sony MPF JPEGs include an auxiliary frame and are identified as MPO.
        if source.format not in ('JPEG', 'PNG', 'MPO'):
            raise ValueError('Unsupported image format: '+str(source.format))
        source.seek(0)
        return ImageOps.exif_transpose(source).convert('RGB')


class Engine:
    def __init__(self, root):
        os.environ['HF_HUB_OFFLINE']='1'
        os.environ['TORCH_HOME']=str(root/'work/torch-cache')
        import torch, numpy as np
        from safetensors import safe_open
        from open_clip.model import _build_vision_tower, CLIPVisionCfg
        from torchvision import transforms
        from torchvision.models.detection import fasterrcnn_resnet50_fpn_v2, FasterRCNN_ResNet50_FPN_V2_Weights
        torch.set_num_threads(6)
        self.torch=torch; self.device='mps' if torch.backends.mps.is_available() else 'cpu'
        self.dtype=torch.float16 if self.device=='mps' else torch.float32
        cfg=json.loads((root/'work/model/open_clip_config.json').read_text())['model_cfg']
        self.visual=_build_vision_tower(cfg['embed_dim'],CLIPVisionCfg(**cfg['vision_cfg'])).eval().to(dtype=self.dtype)
        with safe_open(str(root/'work/model/open_clip_model.safetensors'),framework='pt') as f:
            state={k[7:]:f.get_tensor(k).to(dtype=self.dtype) for k in f.keys() if k.startswith('visual.')}
            self.scale=f.get_tensor('logit_scale').float().exp().to(self.device)
        self.visual.load_state_dict(state,strict=True); del state
        self.visual.to(self.device)
        self.vectors=torch.from_numpy(np.load(root/'work/bird_embeddings.npy')).to(self.device,self.dtype)
        self.names=json.loads((root/'work/bird_names.json').read_text())
        self.cross=json.loads((root/'outputs/name_crosswalk.json').read_text())
        self.en={x['sciName']:x for x in json.loads((root/'work/ebird-en.json').read_text())}
        self.zh={x['sciName']:x for x in json.loads((root/'work/ebird-zh.json').read_text())}
        self.pre=transforms.Compose([transforms.ToTensor(),transforms.Resize((224,224),antialias=True),transforms.Normalize((.48145466,.4578275,.40821073),(.26862954,.26130258,.27577711))])
        self.to_tensor=transforms.ToTensor()
        self.detector=fasterrcnn_resnet50_fpn_v2(weights=FasterRCNN_ResNet50_FPN_V2_Weights.DEFAULT).eval().to(self.device)
        print('Ready: real BioCLIP 2.5, 10,785 bird labels, '+self.device,flush=True)

    def predict(self, data, filename):
        from PIL import Image, ImageOps
        torch=self.torch; started=time.perf_counter()
        with tempfile.NamedTemporaryFile(suffix='.jpg') as f:
            f.write(data); f.flush(); meta=metadata(f.name,filename)
        im=load_primary_image(data)
        w,h=im.size
        with torch.inference_mode():
            pred=self.detector([self.to_tensor(im).to(self.device)])[0]
            keep=((pred['labels']==16)&(pred['scores']>=.35)).nonzero().flatten().tolist()
            birds=[]
            for detection in keep:
                x1,y1,x2,y2=pred['boxes'][detection].cpu().tolist()
                px,py=(x2-x1)*.15,(y2-y1)*.15
                x1,y1,x2,y2=max(0,int(x1-px)),max(0,int(y1-py)),min(w,int(x2+px)),min(h,int(y2+py))
                if x2 <= x1 or y2 <= y1: continue
                box=dict(x=x1/w,y=y1/h,width=(x2-x1)/w,height=(y2-y1)/h)
                # Classify each crop independently; one bird's species never substitutes for another.
                feat=self.visual(self.pre(im.crop((x1,y1,x2,y2))).unsqueeze(0).to(self.device,self.dtype))
                feat=feat/feat.norm(dim=-1,keepdim=True)
                probs=(self.scale*feat@self.vectors).float()[0].softmax(dim=0)
                if not torch.isfinite(probs).all(): raise ValueError('Non-finite model output')
                values,indices=probs.topk(5)
                candidates=[]
                for val,idx in zip(values.cpu().tolist(),indices.cpu().tolist()):
                    sci=' '.join(self.names[idx][0][-2:]); n=self.cross.get(sci,{})
                    candidates.append(dict(scientificName=sci,chineseName=n.get('chinese_name') or self.zh.get(sci,{}).get('comName',sci),
                        englishName=n.get('english_name') or self.en.get(sci,{}).get('comName',self.names[idx][1]),score=val,ebirdCode=self.en.get(sci,{}).get('speciesCode')))
                birds.append(dict(id=f'bird-{len(birds)+1}',box=box,candidates=candidates,
                    detectionScore=float(pred['scores'][detection].cpu())))
        raw_count=len(birds)
        birds, aliases=suppress_nested_birds(birds)
        # Keep IDs stable so confirmed targets can be remapped when a duplicate is removed.
        primary=birds[0] if birds else dict(box=None,candidates=[])
        return dict(sha256=hashlib.sha256(data).hexdigest(),**meta,box=primary['box'],candidates=primary['candidates'],
            birds=birds,detectionCount=len(birds),rawDetectionCount=raw_count,birdAliases=aliases,detectionRevision=DETECTION_REVISION,
            model='imageomics/bioclip-2.5-vith14@6e3d04e3; FP16 image encoder; global Aves 10785',
            seconds=time.perf_counter()-started)


def main():
    parser=argparse.ArgumentParser(); parser.add_argument('--assets',type=Path,required=True)
    parser.add_argument('--host',default='127.0.0.1'); parser.add_argument('--port',type=int,default=8765)
    parser.add_argument('--token-file',type=Path,required=True); args=parser.parse_args()
    token=args.token_file.read_text().strip()
    if len(token)<16: raise ValueError('Use a random token with at least 16 characters')
    engine=Engine(args.assets); lock=threading.Lock()
    class Handler(BaseHTTPRequestHandler):
        def send_json(self,code,payload):
            raw=json.dumps(payload,ensure_ascii=False).encode(); self.send_response(code)
            self.send_header('Content-Type','application/json'); self.send_header('Content-Length',str(len(raw)))
            self.end_headers(); self.wfile.write(raw)
        def authorized(self):
            return hmac.compare_digest(self.headers.get('Authorization',''),'Bearer '+token)
        def do_GET(self):
            if not self.authorized(): return self.send_json(401,{'error':'Invalid token'})
            if self.path!='/health': return self.send_json(404,{'error':'Not found'})
            self.send_json(200,dict(ready=True,model='BioCLIP 2.5',device=engine.device,detectionRevision=DETECTION_REVISION,features=['per_bird_classification','nested_box_deduplication']))
        def do_POST(self):
            if not self.authorized(): return self.send_json(401,{'error':'Invalid token'})
            if self.path!='/recognize': return self.send_json(404,{'error':'Not found'})
            try: size=int(self.headers.get('Content-Length','0'))
            except ValueError: size=0
            if not 0<size<=128*1024*1024: return self.send_json(413,{'error':'Invalid image size'})
            if not lock.acquire(blocking=False): return self.send_json(503,{'error':'Busy; retry later'})
            try:
                from urllib.parse import unquote
                self.connection.settimeout(120)
                data=self.rfile.read(size)
                if len(data)!=size: raise ValueError('Incomplete upload')
                result=engine.predict(data,Path(unquote(self.headers.get('X-Filename','image.jpg'))).name)
                self.send_json(200,result)
            except Exception as error:
                self.send_json(422,{'error':str(error)[:300]})
            finally: lock.release()
    server=ThreadingHTTPServer((args.host,args.port),Handler)
    print(f'Listening {args.host}:{args.port}; token required; temporary image files deleted after inference',flush=True)
    server.serve_forever()
if __name__=='__main__': main()
