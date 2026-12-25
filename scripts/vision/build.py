"""Compile a fixed food classifier with a normalized CLIP text projection."""
from pathlib import Path
import numpy as np
import onnx
from onnx import helper, numpy_helper
import onnxruntime as rt
from tokenizers import Tokenizer

work = Path('output/vision')
assets = Path('android/app/src/main/assets')
assets.mkdir(parents=True,exist_ok=True)
foods = ('Apple|Pear|Peach|Plum|Nectarine|Orange|Mandarin|Papaya|Banana|Mango|Pineapple|'
         'Watermelon|Melon|Grapes|Avocado|Lemon|Lime|Grapefruit|Pomegranate|Kiwi|'
         'Strawberry|Blueberry|Raspberry|Cherry|Coconut|Passion fruit|Fig|Dragon fruit|'
         'Carrot|Corn|Sweet potato|Potato|Tomato|Bell pepper|Cucumber|Broccoli|Spinach|'
         'Lettuce|Cabbage|Cauliflower|Onion|Mushroom|Zucchini|Eggplant|Garlic|'
         'Asparagus|Radish|Green beans|Pumpkin|Peas|Beetroot|Leek|Ginger').split('|')
aliases = {'Orange':['orange fruit','navel orange'], 'Mandarin':['mandarin orange','clementine fruit','satsuma tangerine'],
           'Corn':['sweet corn on the cob','corn kernels'], 'Kiwi':['kiwifruit'],
           'Eggplant':['eggplant','aubergine'], 'Melon':['cantaloupe melon','honeydew melon']}
other = ['Juice','Milk','Yoghurt','a cooked meal','a salad','a plate of different foods','a packaged food product',
         'a drink','dessert','a sandwich','bread','meat','a bowl of soup','pizza','rice','pasta',
         'a room','furniture','an empty plate','a person','an animal','a hand','a phone','a floor',
         'a plant','a computer','an everyday object','a kitchen countertop']
tok = Tokenizer.from_file(str(work/'tokenizer.json'))
tok.enable_padding(pad_id=49407,pad_token='<|endoftext|>')
text = rt.InferenceSession(str(work/'text_model_quantized.onnx'))
def unit(x):
    return x/np.linalg.norm(x,axis=-1,keepdims=True)
def encode(names):
    prompts = [template.format(n.lower()) for n in names for template in
               ['a photo of {}','a close up photo of {}','a photo of fresh {}','a photo of sliced {}']]
    tokens = np.array([t.ids for t in tok.encode_batch(prompts)],dtype=np.int64)
    return unit(unit(text.run(None,{'input_ids':tokens})[0]).mean(0))
weights = np.stack([encode(aliases.get(f,[f])) for f in foods+other],axis=1)
model=onnx.load(work/'vision_model_quantized.onnx')
g=model.graph
g.initializer.append(numpy_helper.from_array(weights,'food_weights'))
# Learn per-category visual templates from independent training images.
# Multiple templates keep grocery photos and plain backgrounds distinct.
training=[work/'training'/(stem+'.npy') for stem in (work/'training-files.txt').read_text().splitlines()]
assert len(training)>=630
samples=[[np.load(p) for p in training if p.stem.split('_')[0]==food] for food in foods+other]
width=max(map(len,samples))
bank=np.zeros((len(samples),width,512),dtype=np.float32)
for i,group in enumerate(samples):
    if group: bank[i,:len(group)]=group
def constant(name,value):
    g.initializer.append(numpy_helper.from_array(np.asarray(value),name))
constant('examples',bank.reshape(-1,512).T)
constant('shape',np.array([1,len(samples),width],dtype=np.int64))
constant('threshold',np.float32(.70))
constant('gain',np.float32(.86))
# A regularized least squares head learns to distinguish neighbors such as
# potatoes and kiwis. Retain the semantic branch for low-data categories.
features=np.stack([np.load(p) for p in training])
targets=np.eye(len(samples),dtype=np.float32)[[(foods+other).index(p.stem.split('_')[0]) for p in training]]
center=features.mean(0)
x=features-center
ridge=np.linalg.solve(x.T@x + .55*np.eye(x.shape[1],dtype=np.float32), x.T@targets)
constant('center',center)
constant('classifier',ridge)
constant('blend',np.float32(.38))
g.node.extend([helper.make_node('LpNormalization',['image_embeds'],['unit_image'],axis=-1,p=2),
               helper.make_node('MatMul',['unit_image','food_weights'],['semantic']),
               helper.make_node('MatMul',['unit_image','examples'],['similarities']),
               helper.make_node('Reshape',['similarities','shape'],['by_food']),
               helper.make_node('ReduceMax',['by_food'],['nearest'],axes=[2],keepdims=0),
               helper.make_node('Sub',['nearest','threshold'],['excess']),
               helper.make_node('Relu',['excess'],['matches']),
               helper.make_node('Mul',['matches','gain'],['bonus']),
               helper.make_node('Add',['semantic','bonus'],['prior']),
               helper.make_node('Sub',['unit_image','center'],['centered']),
               helper.make_node('MatMul',['centered','classifier'],['logits']),
               helper.make_node('Mul',['logits','blend'],['adjustment']),
               helper.make_node('Add',['prior','adjustment'],['scores'])])
del g.output[:]
g.output.append(helper.make_tensor_value_info('scores',onnx.TensorProto.FLOAT,[1,len(foods+other)]))
g.output.append(helper.make_tensor_value_info('unit_image',onnx.TensorProto.FLOAT,[1,512]))
for dim,size in zip(g.input[0].type.tensor_type.shape.dim,[1,3,224,224]):
    dim.dim_value=size
onnx.checker.check_model(model)
onnx.save(model,assets/'produce.onnx')
(assets/'produce.txt').write_text('\n'.join(foods+['-']*len(other))+'\n',encoding='utf8')
print(len(foods),'produce classes',len(other),'rejection classes')
