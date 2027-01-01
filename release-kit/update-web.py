#!/usr/bin/env python3
"""Update static Foxtrot assets. No docker socket, no server credentials."""
import argparse, hashlib, json, os, pathlib, re, shutil, stat, subprocess, tempfile, time, urllib.request, zipfile
import fcntl
REPO='AntorsLAB/Foxtrot'
API=f'https://api.github.com/repos/{REPO}/releases/latest'
MAX=256*1024*1024

def version(s):
    if not isinstance(s,str) or not re.fullmatch(r'[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}',s): raise ValueError('invalid version')
    return tuple(map(int,s.split('.')))

def fetch(url, dest, limit):
    req=urllib.request.Request(url,headers={'User-Agent':'Foxtrot-Web-Updater/1','Accept':'application/vnd.github+json' if url==API else 'application/octet-stream'})
    with urllib.request.urlopen(req,timeout=30) as r, dest.open('wb') as f:
        size=0
        while chunk:=r.read(65536):
            size+=len(chunk)
            if size>limit: raise ValueError('download too large')
            f.write(chunk)

def extract(archive, dest, expected):
    with zipfile.ZipFile(archive) as z:
        names=set(); total=0
        for item in z.infolist():
            name=item.filename; path=pathlib.PurePosixPath(name)
            if (not name or path.is_absolute() or '..' in path.parts or '\\' in name or ':' in name or name in names
                or any(part.startswith('.') for part in path.parts)
                or stat.S_ISLNK(item.external_attr>>16)):
                raise ValueError('unsafe archive entry')
            if path.parts[0] in ('rest','api','auth','current','versions'): raise ValueError('reserved path')
            names.add(name);total+=item.file_size
            if total>MAX: raise ValueError('expanded archive too large')
        z.extractall(dest)
    for name in ('index.html','main.dart.js','flutter_bootstrap.js','version.json'):
        if not (dest/name).is_file() or not (dest/name).stat().st_size: raise ValueError(f'missing {name}')
    if json.loads((dest/'version.json').read_text())['version']!=expected: raise ValueError('version mismatch')

def update(root, key):
    # A missing public key is a hard stop, not an unsigned update.
    if not key.is_file(): raise ValueError('public verification key missing')
    current=root/'current'
    if not current.is_symlink(): raise ValueError('current must be a version symlink')
    local=json.loads((current/'version.json').read_text())['version']
    with tempfile.TemporaryDirectory(dir=root/'versions',prefix='.update-') as tmp:
        tmp=pathlib.Path(tmp)
        fetch(API,tmp/'release.json',1024*1024)
        rel=json.loads((tmp/'release.json').read_text())
        if rel.get('draft') is not False or rel.get('prerelease') is not False: return
        tag=rel['tag_name']; remote=tag.removeprefix('v')
        if version(remote)<=version(local): print('Already up to date',flush=True);return
        asset=f'Foxtrot-{remote}-Web-site.zip'
        expected={asset,'release-manifest.json','release-manifest.sig'}
        if not expected <= {a['name'] for a in rel['assets'] if a.get('state')=='uploaded'}: raise ValueError('release assets incomplete')
        base=f'https://github.com/{REPO}/releases/download/{tag}/'
        fetch(base+'release-manifest.json',tmp/'manifest',1024*1024)
        fetch(base+'release-manifest.sig',tmp/'signature',8192)
        subprocess.run(['openssl','dgst','-sha256','-verify',str(key),'-signature',str(tmp/'signature'),str(tmp/'manifest')],check=True)
        manifest=json.loads((tmp/'manifest').read_text())
        if manifest['version']!=remote: raise ValueError('manifest version mismatch')
        entry=manifest['files'][asset];size=entry['size']
        if type(size) is not int or not 1<=size<=MAX: raise ValueError('invalid size')
        fetch(base+asset,tmp/'bundle.zip',size)
        with (tmp/'bundle.zip').open('rb') as f: digest=hashlib.file_digest(f,'sha256').hexdigest()
        if (tmp/'bundle.zip').stat().st_size!=size or digest!=entry['sha256']: raise ValueError('asset hash/size mismatch')
        staged=tmp/'site';staged.mkdir();extract(tmp/'bundle.zip',staged,remote)
        target=root/'versions'/remote
        if target.exists(): raise ValueError('target already exists; inspect before retrying')
        staged.rename(target)
        nextlink=root/'.current-next'
        if nextlink.is_symlink(): nextlink.unlink()
        nextlink.symlink_to('versions/'+remote)
        os.replace(nextlink,current)
        print(f'Foxtrot Web updated: {local} -> {remote}; prior version retained.',flush=True)

def main():
    p=argparse.ArgumentParser();p.add_argument('--root',type=pathlib.Path,default=pathlib.Path('/content'));p.add_argument('--key',type=pathlib.Path,default=pathlib.Path('/keys/release-public.pem'));p.add_argument('--interval',type=int,default=0);a=p.parse_args()
    while True:
        try:
            with (a.root/'.update.lock').open('a') as lock:
                fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB);update(a.root,a.key)
        except Exception as e:
            print(f'Update not applied: {e}',flush=True)
            if not a.interval:raise
        if not a.interval: break
        time.sleep(max(a.interval,3600))
if __name__=='__main__':main()
