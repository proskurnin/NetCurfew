#!/usr/bin/env python3
# Extracts _('...') strings from views and menu titles into po/templates/netcurfew.pot
import glob, json, re, os
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
msgs = []
for f in sorted(glob.glob(root + '/htdocs/**/*.js', recursive=True)):
    for m in re.finditer(r"_\('((?:[^'\\]|\\.)*)'\)", open(f, encoding='utf-8').read()):
        s = m.group(1).replace("\\'", "'")
        if s not in msgs: msgs.append(s)
for f in glob.glob(root + '/root/usr/share/luci/menu.d/*.json'):
    for node in json.load(open(f)).values():
        if node.get('title') and node['title'] not in msgs: msgs.append(node['title'])
for f in glob.glob(root + '/root/usr/share/rpcd/acl.d/*.json'):
    for node in json.load(open(f)).values():
        if node.get('description') and node['description'] not in msgs: msgs.append(node['description'])
esc = lambda s: s.replace('\\', '\\\\').replace('"', '\\"')
with open(root + '/po/templates/netcurfew.pot', 'w', encoding='utf-8') as out:
    out.write('msgid ""\nmsgstr "Content-Type: text/plain; charset=UTF-8"\n')
    for s in msgs:
        out.write('\nmsgid "%s"\nmsgstr ""\n' % esc(s))
print(len(msgs), 'strings')
