from pathlib import Path
import onnxruntime as rt
import numpy as np
from PIL import Image,ImageOps
import csv, hashlib, sys
root = Path('output/vision')
assets = Path('android/app/src/main/assets')
names = (assets/'produce.txt').read_text().splitlines()
model = rt.InferenceSession(str(assets/'produce.onnx'))
blind = '--blind' in sys.argv
fresh = '--holdout' in sys.argv
photos = sorted((root/('blind' if blind else 'holdout' if fresh else 'images')).glob('*.jpg'))
assert len(photos) >= (60 if fresh else 116)
def fingerprint(path): return hashlib.sha256(path.read_bytes()).digest()
known={fingerprint(p) for p in (root/'training').glob('*.jpg')}
if blind: known.update(fingerprint(p) for p in (root/'holdout').glob('*.jpg'))
if fresh or blind: known.update(fingerprint(p) for p in (root/'images').glob('*.jpg'))
assert not any(fingerprint(p) in known for p in photos), 'Duplicate image across splits'
rows=[]
for path in photos:
    image=ImageOps.exif_transpose(Image.open(path)).convert('RGB')
    image=ImageOps.fit(image,(224,224),method=Image.Resampling.BILINEAR)
    x=np.asarray(image,dtype=np.float32)/255
    x=(x-[.48145466,.4578275,.40821073])/[.26862954,.26130258,.27577711]
    scores=model.run(None,{'pixel_values':x.transpose(2,0,1)[None].astype('float32')})[0][0]
    order=scores.argsort()[::-1]
    expected=path.name.split('_')[0]
    best=[names[i] for i in order if names[i]!='-'][:4]
    suggestions=[] if names[order[0]]=='-' or scores.max()<.38 else best
    rows.append([path.name,expected,round(float(scores.max()),3),int(expected in suggestions[:1] if expected!='-' else not suggestions),int(expected in suggestions if expected!='-' else not suggestions),*suggestions])
with (root/('blind.csv' if blind else 'holdout.csv' if fresh else 'results.csv')).open('w',newline='') as out:
    w=csv.writer(out)
    w.writerow(['photo','expected','score','first','top4','choice1','choice2','choice3','choice4'])
    w.writerows(rows)
for label in sorted(set(r[1] for r in rows))+['ALL']:
    group=[r for r in rows if (label=='ALL' and r[1]!='-') or r[1]==label]
    print(label,len(group),sum(r[3] for r in group),sum(r[4] for r in group),[r[5:6] for r in group if not r[3]][:5])
