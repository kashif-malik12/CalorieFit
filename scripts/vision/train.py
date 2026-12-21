"""Collect training split only and cache single-photo features for the food head."""
from pathlib import Path
import numpy as np
from PIL import Image,ImageOps
import onnxruntime as rt
from concurrent.futures import ThreadPoolExecutor
from urllib.parse import quote
from urllib.request import urlopen
import json,time

root=Path('output/vision')
folder=root/'training'
folder.mkdir(exist_ok=True)
def fetch(url):
    for i in range(4):
        try:
            with urlopen(url,timeout=25) as f: return f.read()
        except OSError:
            if i==3: raise
            time.sleep(2)

store='https://raw.githubusercontent.com/marcusklasson/GroceryStoreDataset/master/dataset/'
paths=fetch(store+'train.txt').decode().splitlines()
jobs=[]
def select(label,source,paths,n):
    for i in np.linspace(0,len(paths)-1,n,dtype=int):
        jobs.append((paths[i],folder/f'{label}_{source}{i}.jpg'))
for name in 'Apple Avocado Banana Cabbage Carrots Cucumber Kiwi Lemon Mango Brown-Cap-Mushroom Onion Orange Papaya Peach Pear Pepper Pineapple Pomegranate Potato Satsumas Tomato Zucchini Aubergine Garlic Lime Asparagus Leek Melon Nectarine Red-Beet Red-Grapefruit Passion-Fruit Ginger Plum Juice Milk Yoghurt'.split():
    subset=[store+quote(p.split(',')[0]) for p in paths if p.split('/')[2]==name]
    label={'Carrots':'Carrot','Pepper':'Bell pepper','Satsumas':'Mandarin','Aubergine':'Eggplant','Brown-Cap-Mushroom':'Mushroom','Red-Beet':'Beetroot','Red-Grapefruit':'Grapefruit','Passion-Fruit':'Passion fruit'}.get(name,name)
    select(label,'store',subset,min(24,len(subset)))
for name in ['Papaya 1','Mandarine 1','Carrot 1','Corn 1','Orange 1','Corn Husk 1','Papaya 2','Clementine 1','Kiwi 1','Mango 1','Eggplant 1','Cauliflower 1','Cucumber 1','Banana 1','Pineapple 1','Strawberry 1','Watermelon 1','Grape 1','Blueberry 1','Cherry 1','Raspberry 1','Cocos 1','Fig 1','Pitahaya Red 1','Bean pod 1']:
    listing=folder/(name+'.json')
    if not listing.exists():
        listing.write_bytes(fetch('https://api.github.com/repos/fruits-360/fruits-360-100x100/contents/Training/'+quote(name)))
    subset=[p['download_url'] for p in json.loads(listing.read_bytes()) if p['name'].endswith('.jpg')]
    label = name.split()[0]
    select({'Grape':'Grapes','Cocos':'Coconut','Pitahaya':'Dragon fruit','Bean':'Green beans','Mandarine':'Mandarin','Clementine':'Mandarin'}.get(label,label),name,subset,6)
def download(job):
    url,dest=job
    if not dest.exists(): dest.write_bytes(fetch(url))
    return dest
(root/'training-files.txt').write_text('\n'.join(path.stem for _,path in jobs))
options=rt.SessionOptions()
options.intra_op_num_threads=4
model=rt.InferenceSession(str(root/'vision_model_quantized.onnx'),options)
with ThreadPoolExecutor(10) as pool:
    for i,path in enumerate(pool.map(download,jobs)):
        cache=path.with_suffix('.npy')
        if cache.exists(): continue
        image=ImageOps.exif_transpose(Image.open(path)).convert('RGB')
        x=np.asarray(ImageOps.fit(image,(224,224),method=Image.Resampling.BILINEAR),dtype=np.float32)/255
        x=(x-[.48145466,.4578275,.40821073])/[.26862954,.26130258,.27577711]
        e=model.run(None,{'pixel_values':x.transpose(2,0,1)[None].astype('float32')})[0][0]
        np.save(cache,e/np.linalg.norm(e))
        if i%100==0: print(i,flush=True)
print(len(jobs),'training photos')
