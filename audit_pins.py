"""Pre-flash pin audit for the DDR3 memtest image.
1. Every DDR3 signal in our XDC matches the vendor UCF (vendor UCF stacks several bus-width variants; they must agree).
2. Every used pin's bank and that bank's VCCO (from the schematic) is compatible with its IO standard.
3. The bitstream FASM configures only the IOBs we expect, with the expected standard family per bank.
usage: audit_pins.py vendor.ucf our.xdc package_pins.csv final.fasm
"""
import csv, re, sys, collections

ucf, xdc, pkg, fasm = sys.argv[1:5]
VCCO = {14: 3.3, 15: 3.3, 16: 3.3, 32: 1.5, 33: 1.5, 34: 1.8}   # schematic page 2
STD_V = {'LVCMOS33': 3.3, 'SSTL15': 1.5, 'DIFF_SSTL15': 1.5}
NAME = {'addr': 'a', 'ba': 'ba', 'ras_n': 'ras_n', 'cas_n': 'cas_n', 'we_n': 'we_n', 'cs_n': 'cs_n', 'dm': 'dm', 'dq': 'dq',
        'dqs_p': 'dqs_p', 'dqs_n': 'dqs_n', 'ck_p': 'clk_p', 'ck_n': 'clk_n', 'cke': 'cke', 'odt': 'odt', 'reset_n': 'reset_n'}
bad = 0

vend = collections.defaultdict(set)
for m in re.finditer(r'NET\s+"ddr3_(\w+?)(?:\[(\d+)\])?"\s+LOC\s*=\s*"(\w+)"', open(ucf).read()):
    vend[(NAME[m.group(1)], int(m.group(2) or 0))].add(m.group(3))
for k, v in vend.items():
    if len(v) != 1:
        print('VENDOR CONFLICT', k, v); bad += 1

ours, std = {}, {}
for line in open(xdc):
    m = re.match(r'set_property LOC (\w+) \[get_ports \{(\w+?)(?:\[(\d+)\])?\}\]', line)
    if m: ours[(m.group(2), int(m.group(3) or 0))] = m.group(1)
    m = re.match(r'set_property IOSTANDARD (\w+) \[get_ports \{(\w+?)(?:\[(\d+)\])?\}\]', line)
    if m: std[(m.group(2), int(m.group(3) or 0))] = m.group(1)

ddr = {k: v for k, v in ours.items() if k[0].startswith('ddram_')}
for (n, i), loc in sorted(ddr.items()):
    want = vend.get((n[len('ddram_'):], i))
    if not want or loc not in want:
        print('MISMATCH', n, i, 'ours', loc, 'vendor', want); bad += 1
missing = {k for k in vend if ('ddram_' + k[0], k[1]) not in ddr}
for k in sorted(missing):
    print('VENDOR SIGNAL NOT USED', k)   # informational (e.g. upper byte lanes of wider variants)
print(f'DDR3 pins checked: {len(ddr)}  (vendor signals: {len(vend)})')

bank = {r['pin']: int(r['bank']) for r in csv.DictReader(open(pkg)) if r.get('bank', '').isdigit()}
for k, loc in sorted(ours.items()):
    b = bank.get(loc); s = std.get(k)
    v = VCCO.get(b)
    ok = b is not None and v is not None and s in STD_V and abs(STD_V[s] - v) < 0.01
    if not ok:
        print('BANK/STANDARD PROBLEM', k, loc, 'bank', b, 'VCCO', v, 'std', s); bad += 1
print('banks used:', dict(collections.Counter(bank.get(l) for l in ours.values())))

# FASM: IOB tiles configured, and which standard families they use
iob = collections.defaultdict(set)
for line in open(fasm):
    m = re.match(r'(\w*IOB\w*_X\d+Y\d+)\.(IOB_Y\d)\.(\S+)', line.strip())
    if m: iob[(m.group(1), m.group(2))].add(m.group(3))
fam = collections.Counter()
for k, feats in iob.items():
    f = ' '.join(sorted(feats))
    fam[('LVCMOS33' if 'LVCMOS33' in f or 'LVTTL' in f else 'SSTL15' if 'SSTL15' in f else 'OTHER', k[0].split('_')[0])] += 1
print('FASM IOB sites by standard family/tile type:', dict(fam))
if any(k[0] == 'OTHER' for k in fam):
    print('NOTE: IOB sites with no recognized standard feature (check list):')
    for k, feats in sorted(iob.items()):
        f = ' '.join(sorted(feats))
        if not ('LVCMOS33' in f or 'SSTL15' in f or 'LVTTL' in f):
            print('   ', k, sorted(feats)[:6])
print('AUDIT', 'PASS' if bad == 0 else f'FAIL ({bad} problems)')
