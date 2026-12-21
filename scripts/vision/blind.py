"""Additional evaluation images, disjoint from the initial benchmark."""
from pathlib import Path
from urllib.request import urlopen
from concurrent.futures import ThreadPoolExecutor
root=Path('output/vision')
folder=root/'blind'
folder.mkdir(exist_ok=True)
store='https://raw.githubusercontent.com/marcusklasson/GroceryStoreDataset/master/dataset/'
paths=urlopen(store+'test.txt').read().decode().splitlines()
jobs=[]
for name in 'Apple Avocado Banana Cabbage Carrots Cucumber Kiwi Lemon Mango Mushroom Onion Orange Papaya Peach Pear Pepper Pineapple Pomegranate Potato Satsumas Tomato Zucchini Aubergine Garlic Lime Asparagus Ginger Leek Melon Nectarine Passion-Fruit Plum Red-Beet Red-Grapefruit'.split():
    subset=[p.split(',')[0] for p in paths if p.split('/')[2]==name]
    label={'Carrots':'Carrot','Pepper':'Bell pepper','Satsumas':'Mandarin','Aubergine':'Eggplant','Red-Beet':'Beetroot','Red-Grapefruit':'Grapefruit','Passion-Fruit':'Passion fruit'}.get(name,name)
    import random
    unused=sorted(set(range(len(subset)))-{0,len(subset)//4,len(subset)//2,3*len(subset)//4,len(subset)-1})
    for i in random.Random(37).sample(unused,min(len(unused),4)):
        jobs.append((store+subset[i],folder/f'{label}_{i}.jpg'))
def download(job):
    url,dest=job
    if not dest.exists(): dest.write_bytes(urlopen(url,timeout=25).read())
with ThreadPoolExecutor(6) as pool: list(pool.map(download,jobs))
print(len(jobs),'fresh test photos')
