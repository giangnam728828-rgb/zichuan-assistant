"""List Flutter VM test outcomes without counting setup/loader or repeat twice."""
from pathlib import Path
import collections, csv, json, sys
D=Path(__file__).resolve().parent
summary={}; outcomes=[]
for spec in ['main','golden','viewport-final']:
    path=D/'logs'/(spec+'.jsonl'); suites={}; starts={}; completed=set(); counts=collections.Counter(); failed=[]
    for lineno,line in enumerate(path.read_text().splitlines(),1):
        event=json.loads(line); kind=event['type']
        if kind=='suite':
            s=event['suite']; suites[s['id']]=s['path'].split('/app/',1)[1]
        elif kind=='testStart':
            t=event['test']; assert t['id'] not in starts; starts[t['id']]=t
        elif kind=='testDone':
            key=event['testID']; t=starts[key]; assert key not in completed; completed.add(key)
            result=event['result']; f=suites[t['suiteID']]
            if event.get('hidden'):
                assert result=='success', (spec,f,t['name']); continue
            if event['skipped']: result='skip'
            counts[result]+=1
            row=[spec,f,t['name'],result,lineno]
            outcomes.append(row)
            if result!='success': failed.append(row[1:])
    assert kind=='done' and set(starts)==completed
    assert event['success']==(not failed)
    summary[spec]=dict(suites=len(suites), starts=len(starts), ends=len(completed), counts=dict(counts), other_than_pass=failed)
with (D/'logs/tests.csv').open('w',newline='',encoding='utf-8-sig') as out:
    w=csv.writer(out);w.writerow(['run','suite','test','result','testDone_line']);w.writerows(outcomes)
print(json.dumps(summary,ensure_ascii=False,indent=2))
