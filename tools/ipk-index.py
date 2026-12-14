#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Writes an opkg feed index (Packages, Packages.gz) for the .ipk files in a
# directory, like OpenWrt's ipkg-make-index.sh. Sign Packages with usign
# afterwards (tools/publish-feed.sh does).
#   tools/ipk-index.py <dir>
import gzip, hashlib, io, os, sys, tarfile

def control(path):
    with tarfile.open(path, 'r:gz') as outer:
        member = next(m for m in outer.getmembers() if os.path.basename(m.name) == 'control.tar.gz')
        inner = tarfile.open(fileobj=io.BytesIO(outer.extractfile(member).read()), mode='r:gz')
        member = next(m for m in inner.getmembers() if os.path.basename(m.name) == 'control')
        return inner.extractfile(member).read().decode('utf-8').strip('\n')

def main(d):
    out = []
    for name in sorted(f for f in os.listdir(d) if f.endswith('.ipk')):
        path = os.path.join(d, name)
        data = open(path, 'rb').read()
        fields = [l for l in control(path).split('\n') if not l.startswith(('Filename:', 'Size:', 'SHA256sum:'))]
        # keep "Description" (possibly multi-line) last, as opkg expects
        desc = [i for i, l in enumerate(fields) if l.startswith('Description:')]
        head, tail = (fields[:desc[0]], fields[desc[0]:]) if desc else (fields, [])
        out.append('\n'.join(head + ['Filename: ' + name, 'Size: %d' % len(data),
                                     'SHA256sum: ' + hashlib.sha256(data).hexdigest()] + tail))
    text = '\n\n'.join(out) + '\n'
    open(os.path.join(d, 'Packages'), 'w', encoding='utf-8').write(text)
    with gzip.GzipFile(os.path.join(d, 'Packages.gz'), 'wb', mtime=0) as f:
        f.write(text.encode('utf-8'))
    print('%d packages' % len(out))

main(sys.argv[1])
