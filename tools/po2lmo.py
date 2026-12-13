#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Minimal PO -> LMO compiler compatible with LuCI's lmo loader
# (independent re-implementation of the format used by luci-base po2lmo).
# Supports plain msgid/msgstr pairs and msgctxt; plural forms are not used here.
import re, struct, sys

def sfh_hash(data: bytes, init: int) -> int:
    M = 0xFFFFFFFF
    h = init & M
    n = len(data)
    if n == 0:
        return 0
    rem = n & 3
    i = 0
    get16 = lambda k: data[k] | (data[k + 1] << 8)
    sc = lambda b: b - 256 if b > 127 else b      # (signed char)
    for _ in range(n >> 2):
        h = (h + get16(i)) & M
        tmp = ((get16(i + 2) << 11) ^ h) & M
        h = ((h << 16) ^ tmp) & M
        i += 4
        h = (h + (h >> 11)) & M
    if rem == 3:
        h = (h + get16(i)) & M
        h ^= (h << 16) & M
        h ^= (sc(data[i + 2]) << 18) & M
        h = (h + (h >> 11)) & M
    elif rem == 2:
        h = (h + get16(i)) & M
        h ^= (h << 11) & M
        h = (h + (h >> 17)) & M
    elif rem == 1:
        h = (h + sc(data[i])) & M
        h ^= (h << 10) & M
        h = (h + (h >> 1)) & M
    h ^= (h << 3) & M
    h = (h + (h >> 5)) & M
    h ^= (h << 4) & M
    h = (h + (h >> 17)) & M
    h ^= (h << 25) & M
    h = (h + (h >> 6)) & M
    return h

def unquote(s):
    # po2lmo keeps escapes except \" and \\ ; we only allow those two in sources
    return s.replace('\\"', '"').replace('\\\\', '\\')

def parse_po(path):
    entries, cur, field = [], {}, None
    def flush():
        if cur.get('msgid') and cur.get('msgstr'):
            entries.append(dict(cur))
    for line in open(path, encoding='utf-8'):
        line = line.rstrip('\n')
        if not line or line.startswith('#'):
            continue
        m = re.match(r'^(msgctxt|msgid|msgid_plural|msgstr)\s+"(.*)"$', line)
        if m:
            key = m.group(1)
            if key in ('msgctxt',) or (key == 'msgid' and 'msgctxt' not in cur):
                flush(); cur.clear()
            field = key
            cur[field] = unquote(m.group(2))
        elif line.startswith('"') and field:
            cur[field] += unquote(line[1:-1])
    flush()
    return entries

def compile_po(src, dst):
    data, index, off = b'', [], 0
    for e in parse_po(src):
        canon = lambda x: re.sub(r'[ \t\n]+', ' ', x.strip())   # same as LuCI trimws()
        key = canon(e['msgid']) if 'msgctxt' not in e else canon(e['msgctxt']) + '\1' + canon(e['msgid'])
        k, v = key.encode(), e['msgstr'].encode()
        kid, vid = sfh_hash(k, len(k)), sfh_hash(v, len(v))
        if kid == vid:
            continue
        pad = (4 - len(v) % 4) % 4
        data += v + b'\0' * pad
        index.append((kid, 0, off, len(v)))    # val_id = plural_num + 1 = 0 for singular
        off += len(v) + pad
    index.sort()
    out = data + b''.join(struct.pack('>IIII', *e) for e in index) + struct.pack('>I', off)
    open(dst, 'wb').write(out)
    return len(index)

if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit('usage: po2lmo.py input.po output.lmo')
    print(compile_po(sys.argv[1], sys.argv[2]), 'strings')
