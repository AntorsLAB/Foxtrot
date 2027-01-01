#!/usr/bin/env python3
"""Sign release asset hashes offline. Private key never belongs in the repo."""
import argparse, hashlib, json, pathlib, re, subprocess
p=argparse.ArgumentParser()
p.add_argument('version'); p.add_argument('assets', type=pathlib.Path)
p.add_argument('--key', required=True, type=pathlib.Path)
a=p.parse_args()
if not re.fullmatch(r'[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}',a.version): p.error('invalid version')
suffixes=('macOS.dmg','Windows-x64-Setup.exe','Windows-x64.zip','Web-site.zip','Web-NAS.zip')
files={}
for suffix in suffixes:
    name=f'Foxtrot-{a.version}-{suffix}'; path=a.assets/name
    if not path.is_file(): continue
    with path.open('rb') as f: digest=hashlib.file_digest(f,'sha256').hexdigest()
    files[name]={'sha256':digest,'size':path.stat().st_size}
if not files:p.error('no release assets found')
manifest=a.assets/'release-manifest.json'
manifest.write_bytes((json.dumps({'version':a.version,'files':files},sort_keys=True,indent=2)+'\n').encode())
subprocess.run(['openssl','dgst','-sha256','-sign',str(a.key),'-out',str(a.assets/'release-manifest.sig'),str(manifest)],check=True)
print('Signed assets:',*files,sep='\n')
