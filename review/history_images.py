"""Only copy three historical evidence images, never update the test suite."""
from pathlib import Path
from hashlib import sha256, file_digest
import io, zipfile, json, sys, csv

D = Path(__file__).resolve().parent
FIX = Path(sys.argv[1])
f = FIX / 'FIX-002-ORIGINALS.zip'
with f.open('rb') as src:
    assert file_digest(src, 'sha256').hexdigest() == '8625a69a149ebeb616daa822baaea5469bcb37d16c44008503cfdac8620f0b3d'
ids = {'18399308935': '2c7a6471923fb1fc2d38ba5a1d2c9467857ed0b2b049972df05c74d25930e4dd',
       '18402896735': 'c5ce0230cc5c99f1218801ed303987eef5b8ff17963cf82cf26c4fd5e547ab74'}
images = {'auto_approve_dark': '259e554ce6992691da45a1d1cec29a0a72eb9422faa10013f90298d78f1773d7',
          'auto_approve_light': '3bca3a1480cc7cb495d3b331837cb5a9231de8cc30fee7200d9052b83df8ae62',
          'en_pet_settings_light': '242d2e985e679f0861a47ffba867b5662b27575efc75e23a0bcea39e551721e7'}
with (FIX/'53133190166-1/comparison/golden/index.csv').open(encoding='utf-8-sig', newline='') as stream:
    rows = [r for r in csv.DictReader(stream) if r['side']=='head' and Path(r['name']).stem in images]
report = {}
for key, h in images.items():
    rr = [r for r in rows if Path(r['name']).stem == key]
    assert sorted(r['attempt'] for r in rr) == ['primary','repeat1','repeat2','repeat3']
    assert {r['testImage'] for r in rr} == {f'golden/{h}.png'}
    primary = next(r for r in rr if r['attempt']=='primary')
    assert primary['artifact'] in ids
    report[key] = {'artifact': primary['artifact'], 'sha256': h, 'four_same_index_entries': True,
                   'reference': Path(primary['masterImage']).stem, 'count': int(primary['pixels'])}
folder = D/'formal-H'
folder.mkdir(exist_ok=False)
with zipfile.ZipFile(f) as z:
    for e in json.loads(z.read('archives.json')):
        key = str(e['id'])
        if key not in ids: continue
        data = io.BytesIO()
        for digest in e['blocks']:
            chunk = z.read('blocks/'+digest)
            assert sha256(chunk).hexdigest()==digest
            data.write(chunk)
        assert data.tell()==e['bytes'] and sha256(data.getbuffer()).hexdigest() == e['sha256'] == ids[key]
        with zipfile.ZipFile(data) as inner:
            for name, row in report.items():
                if row['artifact'] != key: continue
                for member in ['reference','sha256']:
                    h = row[member]; b = inner.read('golden/'+h+'.png'); assert sha256(b).hexdigest()==h
                    if member=='sha256':
                        with (folder/(name+'_testImage.png')).open('xb') as out: out.write(b)
for key in images: assert (folder/(key+'_testImage.png')).exists()
print(json.dumps({'source':'53133190166-1 (historical GitHub Actions, NOT the current patch)', 'archives':ids, 'images':report}, ensure_ascii=False,indent=2))
