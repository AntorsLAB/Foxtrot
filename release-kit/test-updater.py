import importlib.util, pathlib, tempfile, subprocess, zipfile, json, shutil
spec=importlib.util.spec_from_file_location('updater',pathlib.Path(__file__).with_name('update-web.py'))
u=importlib.util.module_from_spec(spec);spec.loader.exec_module(u)
with tempfile.TemporaryDirectory() as t:
    t=pathlib.Path(t);root=t/'content';old=root/'versions'/'1.0.19';old.mkdir(parents=True)
    (old/'version.json').write_text('{"version":"1.0.19"}')
    (root/'current').symlink_to('versions/1.0.19')
    assets=t/'assets';assets.mkdir();key=t/'private.pem';pub=t/'public.pem'
    subprocess.run(['openssl','genpkey','-algorithm','RSA','-pkeyopt','rsa_keygen_bits:2048','-out',str(key)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    subprocess.run(['openssl','pkey','-in',str(key),'-pubout','-out',str(pub)],check=True)
    bundle=assets/'Foxtrot-1.0.20-Web-site.zip'
    with zipfile.ZipFile(bundle,'w') as z:
        for name in ('index.html','main.dart.js','flutter_bootstrap.js'):z.writestr(name,'valid fixture')
        z.writestr('version.json','{"version":"1.0.20"}')
    subprocess.run(['python3',str(pathlib.Path(__file__).with_name('sign-release.py')),'1.0.20',str(assets),'--key',str(key)],check=True)
    rel={'draft':False,'prerelease':False,'tag_name':'v1.0.20','assets':[{'name':p.name,'state':'uploaded'} for p in assets.iterdir()]}
    def fake(url,dest,limit):
        if url==u.API:dest.write_text(json.dumps(rel))
        else:shutil.copyfile(assets/url.rsplit('/',1)[1],dest)
        assert dest.stat().st_size<=limit
    u.fetch=fake
    sig=assets/'release-manifest.sig';data=sig.read_bytes();sig.write_bytes(b'bad')
    try:u.update(root,pub)
    except subprocess.CalledProcessError:pass
    else:raise AssertionError('invalid signature accepted')
    assert (root/'current').resolve()==old
    sig.write_bytes(data);u.update(root,pub)
    assert (root/'current').resolve()==root/'versions'/'1.0.20'
    assert old.exists();u.update(root,pub)
    with zipfile.ZipFile(t/'bad.zip','w') as z:z.writestr('../outside','bad')
    try:u.extract(t/'bad.zip',t/'bad','1.0.20')
    except ValueError:pass
    else:raise AssertionError('unsafe path accepted')
print('OK: signature rejection, signed update, rollback retention, no downgrade, traversal rejected')
