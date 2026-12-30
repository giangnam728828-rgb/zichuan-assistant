"""Independent B registration/graph audit from freshly captured plans."""
import collections, csv, json, sys
from pathlib import Path

def load(path):
    return json.loads(Path(path).read_text())

def dup(items):
    return sorted(k for k, n in collections.Counter(items).items() if n > 1)

def audit_plan(name, plan):
    rows = plan['rows']
    labels = [r['label'] for r in rows]
    raw = [(r['label'], need) for r in rows for need in r['needs']]
    edges = set(raw)
    ix = {label: i for i, label in enumerate(labels)}
    mapping = {r['label']: list(r['needs']) for r in rows}
    missing = sorted((c, p) for c, p in edges if p not in ix)
    self_edges = sorted(c for c, p in edges if c == p)
    # Kahn topological order, producers before consumers; leftover nodes mean cycle.
    offspring = {label: [] for label in labels}
    remaining = {}
    for consumer, deps in mapping.items():
        remaining[consumer] = len(deps)
        for producer in deps:
            if producer in offspring:
                offspring[producer].append(consumer)
    ready = sorted(label for label, count in remaining.items() if count == 0)
    topo = []
    while ready:
        producer = ready.pop(0)
        topo.append(producer)
        for consumer in offspring[producer]:
            remaining[consumer] -= 1
            if remaining[consumer] == 0:
                ready.append(consumer)
                ready.sort()
    cycles = [] if len(topo) == len(labels) else ['TOPOLOGICAL_REMAINING', sorted(label for label in labels if label not in topo)]
    pos = {label: i for i, label in enumerate(topo)}
    nonprior = sorted((c, p) for c, p in edges if p in pos and c in pos and pos[p] >= pos[c])
    order = [r['label'] for r in rows]
    formal = sum(r['kind'] != 'internal' for r in rows)
    internal = sum(r['kind'] == 'internal' for r in rows)
    direct = sorted(label for label in mapping if 'android-targets' in mapping[label])
    summary = {
        'commit': plan.get('commit'), 'commitTree': plan.get('commitTree'),
        'workingChanges': plan.get('workingChanges'), 'sourceSha256': plan.get('sha256'),
        'rows': len(rows), 'formal': formal, 'internal': internal,
        'uniqueLabels': len(ix), 'duplicateLabels': dup(labels),
        'rawEdges': len(raw), 'uniqueEdges': len(edges),
        'duplicateEdges': dup(raw), 'missingDependencies': missing,
        'selfEdges': self_edges, 'cycles': cycles,
        'topologicalCount': len(topo), 'nonPriorEdges': nonprior,
        'androidTargetsDirect': len(direct), 'androidTargetsDirectLabels': direct,
        'registrationOrderUnchanged': None
    }
    return summary, mapping, edges, direct, topo, order

def write_edges(path, edges):
    with Path(path).open('w', newline='', encoding='utf-8-sig') as f:
        w = csv.DictWriter(f, fieldnames=['consumer', 'producer'])
        w.writeheader()
        w.writerows([dict(consumer=c, producer=p) for c, p in sorted(edges)])

def write_diff(path, added, removed, unchanged):
    with Path(path).open('w', newline='', encoding='utf-8-sig') as f:
        w = csv.DictWriter(f, fieldnames=['change', 'consumer', 'producer'])
        w.writeheader()
        rows = []
        for tag, pairs in [('ADDED', added), ('REMOVED', removed), ('UNCHANGED', unchanged)]:
            for c, p in sorted(pairs):
                rows.append(dict(change=tag, consumer=c, producer=p))
        w.writerows(rows)

def write_133(path, orig_labels, plans, maps):
    fields = ['label', 'original_scope', 'mode', 'kind', 'site',
              'baseNeeds', 'beforeNeeds', 'fixedNeeds',
              'addedBefore', 'removedBefore', 'addedFixed', 'removedFixed',
              'fixedDirectAndroidTargets', 'declaredClass', 'review_status']
    rows = []
    for label in orig_labels:
        row = {'label': label, 'original_scope': 'declared 133',
               'review_status': 'PENDING_SEMANTIC_AUDIT'}
        for name in ('base', 'before', 'fixed'):
            p = maps[name].get(label)
            if p is None:
                row[name + 'Needs'] = '<MISSING_LABEL>'
            else:
                row[name + 'Needs'] = ';'.join(p['needs'])
                if name == 'fixed':
                    row['mode'] = p.get('mode') or ''
                    row['kind'] = p['kind']
                    row['site'] = p['site']
                    row['fixedDirectAndroidTargets'] = 'YES' if 'android-targets' in p['needs'] else 'NO'
        row['addedBefore'] = ';'.join(sorted(set(maps['before'][label]['needs']) - set(maps['base'][label]['needs']))) if label in maps['before'] and label in maps['base'] else ''
        row['removedBefore'] = ';'.join(sorted(set(maps['base'][label]['needs']) - set(maps['before'][label]['needs']))) if label in maps['before'] and label in maps['base'] else ''
        row['addedFixed'] = ';'.join(sorted(set(maps['fixed'][label]['needs']) - set(maps['before'][label]['needs']))) if label in maps['fixed'] and label in maps['before'] else ''
        row['removedFixed'] = ';'.join(sorted(set(maps['before'][label]['needs']) - set(maps['fixed'][label]['needs']))) if label in maps['fixed'] and label in maps['before'] else ''
        rows.append(row)
    with Path(path).open('w', newline='', encoding='utf-8-sig') as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader(); w.writerows(rows)

if __name__ == '__main__':
    base_path, before_path, fixed_path, lists_path, csv133_path, out = sys.argv[1:7]
    paths = dict(base=base_path, before=before_path, fixed=fixed_path)
    plans = {k: load(v) for k, v in paths.items()}
    lists = load(lists_path)
    with Path(csv133_path).open(encoding='utf-8-sig') as f:
        orig = list(csv.DictReader(f))
    orig_labels = [r['label'] for r in orig]
    assert len(orig_labels) == len(set(orig_labels)) == 133
    prefix = lists['STAGE2_PREFIX_CONSUMER_GROUPS']
    non = lists['STAGE2_NON_CONSUMER_GROUPS']
    artifact = lists['STAGE2_ARTIFACT_CONSUMER_GROUPS']
    original_edges = lists['STAGE2_ORIGINAL_EDGE_GROUPS']
    extra = lists['STAGE2_EXTRA_PREFIX_READERS']
    assert set(orig_labels) == set(prefix) | set(non)
    assert not (set(prefix) & set(non))
    assert len(extra) == 20 and not (set(extra) & (set(prefix) | set(non) | set(artifact)))
    outdir = Path(out).resolve(); outdir.mkdir(parents=True, exist_ok=True)
    graphsummary = {}; maps = {}; edge_sets = {}; directs = {}
    for name in ('base', 'before', 'fixed'):
        s, mapping, edges, direct, topo, order = audit_plan(name, plans[name])
        graphsummary[name] = s; maps[name] = {r['label']: r for r in plans[name]['rows']}
        edge_sets[name] = edges; directs[name] = set(direct)
        write_edges(outdir / (name + '-edges.csv'), edges)
        (outdir / (name + '-topological.json')).write_text(json.dumps(topo, indent=2, ensure_ascii=False) + '\n')
        (outdir / (name + '-direct.json')).write_text(json.dumps(direct, indent=2, ensure_ascii=False) + '\n')
        assert len(mapping) == 460 and s['uniqueLabels'] == 460
        assert not s['duplicateLabels'] and not s['duplicateEdges']
        assert not s['missingDependencies'] and not s['selfEdges']
        assert not s['cycles'] and not s['nonPriorEdges'] and s['topologicalCount'] == 460
    assert set(maps['base']) == set(maps['before']) == set(maps['fixed'])
    assert [r for r in maps['base']] == [r for r in maps['before']] == [r for r in maps['fixed']]
    diffs = {}
    for x, y in [('base', 'before'), ('before', 'fixed'), ('base', 'fixed')]:
        added = edge_sets[y] - edge_sets[x]; removed = edge_sets[x] - edge_sets[y]; unchanged = edge_sets[x] & edge_sets[y]
        write_diff(outdir / (x + '-to-' + y + '-edges.csv'), added, removed, unchanged)
        changed = sorted(k for k in maps[x] if maps[x][k]['needs'] != maps[y][k]['needs'])
        diffs[x + '-to-' + y] = dict(added=len(added), removed=len(removed), unchanged=len(unchanged),
            changedLabels=changed, changedLabelCount=len(changed),
            addedEdges=sorted([c, p] for c, p in added),
            removedEdges=sorted([c, p] for c, p in removed),
            addedDirect=sorted(directs[y] - directs[x]), removedDirect=sorted(directs[x] - directs[y]))
    # Every source plan must match its fixed tree file hashes recorded below by caller.
    expected_orig_direct = set(original_edges)
    assert directs['base'] == expected_orig_direct
    before_declared_direct = expected_orig_direct | set(prefix) | set(artifact) | {'rg-inputs'}
    fixed_declared_direct = before_declared_direct | set(extra)
    assert directs['before'] == before_declared_direct, sorted(directs['before'] ^ before_declared_direct)
    assert directs['fixed'] == fixed_declared_direct, sorted(directs['fixed'] ^ fixed_declared_direct)
    assert not (set(non) & directs['fixed'])
    assert 'android-targets' in maps['fixed']['rg-inputs']['needs']
    assert all('android-targets' in maps['fixed'][k]['needs'] for k in prefix)
    assert all('android-targets' in maps['fixed'][k]['needs'] for k in artifact)
    assert all('android-targets' in maps['fixed'][k]['needs'] for k in extra)
    write_133(outdir / 'common-env-closure-preliminary.csv', orig_labels, plans, maps)
    check = dict(
        orig133=dict(count=len(orig_labels), distinct=len(set(orig_labels)),
            matchesPrefixNon=(set(orig_labels) == set(prefix) | set(non)),
            prefix=len(prefix), non=len(non), extra=len(extra),
            overlapPrefixNon=len(set(prefix) & set(non))),
        direct=dict(base=len(directs['base']), before=len(directs['before']), fixed=len(directs['fixed']),
            declaredBefore=len(before_declared_direct), declaredFixed=len(fixed_declared_direct),
            beforeSymDiff=sorted(directs['before'] ^ before_declared_direct),
            fixedSymDiff=sorted(directs['fixed'] ^ fixed_declared_direct),
            nonConsumersWithEdge=sorted(set(non) & directs['fixed']),
            artifactDirect=sorted(set(artifact) & directs['fixed']),
            rgInputsDirect=('android-targets' in maps['fixed']['rg-inputs']['needs']),
            original73=len(original_edges), fixedExtraDirect=sorted(directs['fixed'] - directs['before'])),
        diffs=diffs,
        summary=graphsummary)
    (outdir / 'graph-independent.json').write_text(json.dumps(check, indent=2, ensure_ascii=False) + '\n')
    print(json.dumps(check, indent=2, ensure_ascii=False))
