"""Extracts ACF Customs engine/gearbox ids and duplicator class signatures into JSON.

usage: python extract_customs.py
Reads the clone at E:/GMODDS/research/cm, writes
E:/GMODDS/ace-worktrees/engines-p1/docs/engines/research/acf_customs_ids.json
"""
import re, json, io, os

root = 'E:/GMODDS/research/cm'
out = {}

KV = re.compile(r'''(\w+)\s*=\s*("(?:[^"\\]|\\.)*"|-?[\d.]+|true|false)''')

def parse_defs(path, funcname):
    src = io.open(path, encoding='utf8', errors='replace').read()
    defs = {}
    pattern = re.compile(funcname + r'\(\s*"([^"]+)"\s*,\s*\{(.*?)\}\s*\)', re.S)
    for m in pattern.finditer(src):
        eid, body = m.group(1), m.group(2)
        fields = {}
        for k, v in KV.findall(body):
            if v.startswith('"'):
                fields[k] = v[1:-1]
            elif v in ('true', 'false'):
                fields[k] = v == 'true'
            else:
                try:
                    fields[k] = float(v) if '.' in v else int(v)
                except ValueError:
                    fields[k] = v
        defs[eid] = fields
    return defs

shared = os.path.join(root, 'lua/acf/shared/customs')
out['engines_custom'] = parse_defs(os.path.join(shared, 'enginecustom.lua'), 'ACF_DefineEngine')
print('custom engines:', len(out['engines_custom']))

for f, key, fn in [('manual-gearbox.lua', 'gearbox_manual', 'ACF_DefineGearboxManual'),
               ('auto-gearbox.lua', 'gearbox_auto', 'ACF_DefineAutomatic'),
               ('cvt-custom.lua', 'gearbox_cvt', 'ACF_DefineCvt'),
               ('air-gearbox.lua', 'gearbox_air', 'ACF_DefineGearboxAir')]:
    d = parse_defs(os.path.join(shared, f), fn)
    out[key] = d
    print(key, len(d), 'via ' + fn)

sigs = {}
entdir = os.path.join(root, 'lua/entities')
for f in sorted(os.listdir(entdir)):
    if not f.endswith('.lua'):
        continue
    src = io.open(os.path.join(entdir, f), encoding='utf8', errors='replace').read()
    for m in re.finditer(r'duplicator\.RegisterEntityClass\(\s*"([^"]+)"\s*,\s*([^,]+?)((?:\s*,\s*"[^"]+")*)\s*\)', src):
        fields = re.findall(r'"([^"]+)"', m.group(3))
        sigs[m.group(1)] = {'factory': m.group(2).strip(), 'fields': fields, 'file': f}
out['entity_classes'] = sigs
print('entity classes:', len(sigs))
for cls, s in sorted(sigs.items()):
    print(' ', cls, '->', len(s['fields']), 'fields')

dst = 'E:/GMODDS/ace-worktrees/engines-p1/docs/engines/research/acf_customs_ids.json'
io.open(dst, 'w', encoding='utf8', newline='\n').write(json.dumps(out, indent=1, sort_keys=True))
print('written', dst)
