"""Reproduce the published A01 address checks and selected analogue reductions."""
from fractions import Fraction
from hashlib import sha256
from pathlib import Path
from statistics import mean, stdev, linear_regression
import json
import struct
import zipfile

ROOT = Path(__file__).resolve().parents[2]


def check(condition, message):
    if not condition:
        raise ValueError(message)


def firmware():
    with zipfile.ZipFile(next((ROOT/'evidence/archives').glob('*u17*'))) as z:
        image = z.read(next(n for n in z.namelist() if n.endswith('wordswap16.bin')))
    check(sha256(image).hexdigest() == 'a3afb8541b332b82bfd7213661a45c8d6816c2251dbf9915bbaeb64a30dd9f03', 'A01')
    total = sum(image[:0x3ffe]) + sum(image[0x8000:0xfffe])
    total += sum(sum(image[i:i+0xfffe]) for i in range(0x10000,0x70000,0x10000))
    check(total == 0x035ecb07 and total & 65535 == int.from_bytes(image[0x6fffe:0x70000], 'big'), 'sum')
    check(sha256(image[0x35962:0x35a5c]).hexdigest() ==
          '1548d52c92ab676698978a6abdec9fc02626dcadcde38e3ee2226882e2f5a880', 'transform')
    for caller, target in [(0x16958,0x116748), (0x29cae,0x129d74)]:
        check(image[caller:caller+4] == bytes([0x5e])+target.to_bytes(3, 'big'), 'caller')
    for selector, code in [(9, 210), (10, 0), (0x14, 0xcd), (0x17, 0xd7), (0x21, 0xfa)]:
        check(struct.unpack_from('>H', image, 0x5b100 + 28 * selector)[0] == code, 'descriptor')
    table = json.loads((ROOT/'machine/A01_CALIBRATION_MAP.json').read_bytes())
    check(len(table['dispatch']) == 11, 'dispatch entries')
    formulas = [r for group in table['groups'].values() for r in group]
    check((len(formulas),len(table['zero']),len(table['cid'])) == (23,40,34), 'catalogue')
    for rows, size in [(formulas,74), (table['zero'],34)]:
        for record in rows:
            start = int(record['runtime_address'],16)-0x100000
            check(sha256(image[start:start+size]).hexdigest().upper() == record['sha256'], start)
    writes = [struct.unpack_from('>HH',image,i+6) for i in range(0,len(image)-13,2)
              if image[i:i+7] == bytes.fromhex('00000020218611')]
    check(len(writes)==261 and writes.count((0x1180,0))==132 and
          sum(mask==0x80 for _,mask in writes)==129, 'family 11')
    print('A01 checksum, callers, transform, U1 and 63 record hashes OK')


def composite(slots, first=0):
    means = []
    for i in range(first,first+4):
        values = slots['S'+str(i)]
        check(len(values)==10 and all(0<=v<=0x7fffffff for v in values), 'slot')
        means.append(Fraction(sum(sorted(values)[1:-1]),8))
    return means[0]-means[1]-means[2]+means[3]


def observations():
    data = json.loads((ROOT/'evidence/ANALOG_OBSERVATIONS.json').read_bytes())
    check(len(data)==76, 'series count')
    for key, row in data.items():
        if 'words' in row:
            check(len(row['words'])==len(row['edge_samples']),key)
            if 'delay_ms' in row:
                check(len(row['delay_ms'])==len(row['words'])-1,key)
        if 'rows' in row:
            check(all(len(x)==len(row['fields']) for x in row['rows']),key)
    for gate in range(140,152):
        words = [int(x,16) for x in data[str(gate)]['words']]
        d = [y-x for x,y in zip(words[::2],words[1::2])]
        first,last = d[0]-d[1],d[2]-d[1]
        if gate in (141,145,147,150,151):
            first,last = last,first
        ppm = (last/first/(2 if gate<148 else 1)-1)*1e6
        print(gate,'ratio residual ppm',round(ppm,3))
    c = {k:Fraction(v) for k,v in data['213']['historical'].items()}
    d = data['212']
    c['C1'] = composite(d['C1'],4)/composite(d['C1'])*Fraction(d['C24'])
    check(abs(float(c['C1'])-9999.471502561385)<1e-9, 'external ratio')
    for gate, name, parent, scale in [(213,'C10','C1','C2'),(213,'C14','C10','C3'),
                                      (214,'C11','C14','C2'),(214,'C13','C11','C3'),
                                      (215,'C12','C13','C3')]:
        c[name] = composite(data[str(gate)][name])*c[scale]/c[parent]
        print(gate, name, float(c[name]), 'mixed lineage')
    check(abs(float(c['C13'])-99.98573472056)<1e-8, 'ladder')
    az = [int(v,16) for v in data['219']['P9_P8']]
    diff = [b-a for a,b in zip(az[::2],az[1::2])]
    check(len(diff)==375 and round(stdev(diff),3)==36.768, 'paired spread')
    print('219 P8-P9',mean(diff),stdev(diff))
    for gate, expected in [('221',33.139),('222',22.432)]:
        raw = [int(v,16) for v in data[gate]['P8']]
        check(len(raw)==47*29, gate)
        residual = []
        for i in range(0,len(raw),29):
            y = raw[i+1:i+29]
            m,b = linear_regression(range(28),y)
            residual.extend(v-b-m*j for j,v in enumerate(y))
        print(gate, 'local SD', stdev(residual))
        check(round(stdev(residual),3)==expected, gate)


if __name__ == '__main__':
    firmware()
    observations()
