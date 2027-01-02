"""Recompute the same-host control table from packaged images, without a Git checkout.
Run `python3 -B compare.py` in the evidence directory (requires Pillow).
"""
import json, hashlib
from functools import reduce
from pathlib import Path
from PIL import Image, ImageChops
D=Path(__file__).resolve().parent
FORMAL=json.loads((D/'logs/formal-H.json').read_text())['images']
H=json.loads((D/'logs/history.json').read_text())['comparison']
refs={Path(row.split()[1]).stem:row.split()[0] for row in (D/'before/references.sha256').read_text().splitlines()}
assert len(refs)==5 and refs.keys()==H.keys()

def diff(a,b):
    assert a.size==b.size
    d=reduce(ImageChops.lighter,ImageChops.difference(a,b).split())
    return dict(px=d.width*d.height-d.histogram()[0], box=d.getbbox(), max_channel_delta=d.getextrema()[1])

def message_shift(b,f):
    def edges(a):
        a=a.convert('L')
        return ImageChops.difference(a,ImageChops.offset(a,1,0))
    target=edges(f).crop((12,165,370,675)); base=edges(b)
    errs={}
    for shift in range(-80,81):
        delta=ImageChops.difference(base.crop((12,165+shift,370,675+shift)),target)
        errs[shift]=sum(i*ct for i,ct in enumerate(delta.histogram()))
    s=min(errs,key=errs.get)
    return dict(best_up_px=s, error=errs[s], at_zero=errs[0],bottom_y721_plus=diff(b.crop((0,721,390,844)),f.crop((0,721,390,844)))['px'])

report={}
for key, refhash in refs.items():
    group='chat' if key.startswith('auto') else 'pets'
    row=report[key]={'hashes':{}}
    def read(folder, suffix='testImage', expected=None):
        path=D/folder/f'{key}_{suffix}.png'
        sha=hashlib.sha256(path.read_bytes()).hexdigest()
        if expected: assert sha==expected, str(path)
        row['hashes'][str(path.relative_to(D))]=sha
        with Image.open(path) as im: return im.convert('RGBA')
    ref=read(f'base/{group}','masterImage',refhash)
    b=read(f'base/{group}')
    h=read('local-H',expected=H[key]['before']['sha256']['testImage'])
    f=read(f'after/{group}')
    read(f'after/{group}','masterImage',refhash)
    row.update(size=ref.size, ref_B=diff(ref,b), ref_H=diff(ref,h), ref_final=diff(ref,f), B_H=diff(b,h), B_final=diff(b,f), H_final=diff(h,f))
    assert row['ref_H']['px']==H[key]['before']['pixels']
    if key in FORMAL:
        entry=FORMAL[key]; assert entry['reference']==refhash
        ci=read('formal-H',expected=entry['sha256'])
        row.update(ref_historical_CI=diff(ref,ci), historical_CI_final=diff(ci,f))
        assert row['ref_historical_CI']['px']==entry['count']
    if group=='chat':
        row['B_final_motion']=message_shift(b,f)
    else:
        old=read('before/pets'); read('before/pets','masterImage',refhash)
        row.update(ref_incoming=diff(ref,old),incoming_final=diff(old,f))
        if key.startswith('en_'):
            name=(75,542,255,566)
            row['B_final_name']=diff(b.crop(name), f.crop(name))
            row['B_final_outside_name']=row['B_final']['px']-row['B_final_name']['px']
            row['CI_final_name']=diff(ci.crop(name), f.crop(name))
print(json.dumps(report,ensure_ascii=False,indent=2))
