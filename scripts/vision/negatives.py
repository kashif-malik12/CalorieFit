from urllib.request import urlopen
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
root=Path('output/vision')
urls=['https://raw.githubusercontent.com/scikit-image/scikit-image/v0.22.0/skimage/data/'+s for s in ['astronaut.png','camera.png','coffee.png','chelsea.png','rocket.jpg','grass.png','brick.png','clock_motion.png']]
paths=urlopen('https://raw.githubusercontent.com/marcusklasson/GroceryStoreDataset/master/dataset/test.txt', timeout=20).read().decode().splitlines()
for name in ['Juice','Milk','Yoghurt']:
    sub=[p.split(',')[0] for p in paths if p.split('/')[2]==name]
    urls.extend('https://raw.githubusercontent.com/marcusklasson/GroceryStoreDataset/master/dataset/'+s for s in sub[::max(1,len(sub)//4)][:4])
def save(pair):
    i,url=pair
    try: (root/'images'/f'-_other{i}.jpg').write_bytes(urlopen(url,timeout=20).read())
    except OSError as e: print(e)
with ThreadPoolExecutor(5) as pool: list(pool.map(save,enumerate(urls)))
