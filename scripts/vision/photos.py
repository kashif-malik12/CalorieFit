"""Download a fixed sample of held-out photos locally, never packaged with the app."""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
from urllib.request import urlopen, Request
from urllib.parse import quote
import json, time

root = Path('output/vision')
images = root/'images'
images.mkdir(parents=True, exist_ok=True)
def get(url):
    for attempt in range(3):
        try:
            with urlopen(Request(url, headers={'User-Agent':'CalorieFit-test'}), timeout=20) as r:
                return r.read()
        except OSError:
            if attempt == 2: raise
            time.sleep(2)

grocery = 'https://raw.githubusercontent.com/marcusklasson/GroceryStoreDataset/master/dataset/'
paths = get(grocery+'test.txt').decode().splitlines()
jobs = []
for name in 'Apple Avocado Banana Cabbage Carrots Cucumber Kiwi Lemon Mango Mushroom Onion Orange Papaya Peach Pear Pepper Pineapple Pomegranate Potato Satsumas Tomato Zucchini Aubergine Garlic Lime'.split():
    subset = [p.split(',')[0] for p in paths if p.split('/')[2]==name]
    label = {'Carrots':'Carrot','Pepper':'Bell pepper','Satsumas':'Mandarin','Aubergine':'Eggplant'}.get(name,name)
    for i,p in enumerate([subset[0],subset[len(subset)//2],subset[-1]]):
        jobs.append((grocery+quote(p), images/f'{label}_store{i}.jpg'))
for name in ['Papaya 1','Mandarine 1','Carrot 1','Corn 1','Orange 1','Corn Husk 1','Papaya 2']:
    url = 'https://api.github.com/repos/fruits-360/fruits-360-100x100/contents/Test/'+quote(name)
    subset = [item['download_url'] for item in json.loads(get(url)) if item['name'].endswith('.jpg')]
    label = name.split()[0].replace('Mandarine','Mandarin')
    for i,p in enumerate([subset[0],subset[len(subset)//2],subset[-1]]):
        jobs.append((p, images/f'{label}_{name}{i}.jpg'))
def download(job):
    url,dest=job
    if not dest.exists(): dest.write_bytes(get(url))
with ThreadPoolExecutor(8) as pool:
    list(pool.map(download,jobs))
print(len(jobs),'test photos')
