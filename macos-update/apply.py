from pathlib import Path
import hashlib,shutil,re,sys,datetime,plistlib
root=Path(__file__).resolve().parent
target=Path(sys.argv[1]).expanduser().resolve()
main=target/'lib/main.dart'
pub=target/'pubspec.yaml'
window=target/'macos/Runner/MainFlutterWindow.swift'
wave=target/'lib/waveform.dart'
entitlements=[target/'macos/Runner'/name for name in ('DebugProfile.entitlements','Release.entitlements')]
helpers=[target/'lib'/name for name in ('downloads_io.dart','downloads_stub.dart')]
if not all(f.is_file() for f in (main,pub,window,*entitlements)):
    sys.exit('Progetto Foxtrot non trovato o incompleto.')
supported={
    '5c48dffeb61911bcab35bf7ac9ed7ac0f4a400c2853de9c35fd016e7cbe8b35b':'1.0.19+33',
    'c5ba78bba9a78299047291d5270f15dbc407fd8bc322b64b789fafbf915917c2':'1.0.16+30',
    'f622956686064e82eff754c7cfaebab477963d0d4a0f2f1ceffa77d7a3ccd110':'1.0.15+29',
    'e27f6487b65e6f28aa74e6acf6585cae9dfeaaef0d2cf7eb088d4ba79ccd3fe4':'1.0.14+28',
    '67c09be0646e589a17dd5251439bb5447e890e1f108a225ff13e943accb1f61c':'1.0.13+27',
    'bae3602a4e18a7fbac6b89228531a290f1f5ded1fa148d757e5409c6e7fd7a5a':'1.0.13+27',
    '9b609cead4642be0e8f8d6f9986e5aff708b337baa4e22bd5d43f7a7be210e43':'1.0.12+26',
    '56a27016c1769c0272179ec3ec32f01d89f771a61769b84ab68f35535e7d4a50':'1.0.11+25',
    'f426795626d2009200814e6466df6322e6232cd0a272da744372e2aa072456a8':'1.0.9+23',
    '4cb7aa02949399844dfd6df0c14968d891e59d0a503cab28865f8c8f0c43580a':'1.0.10+24'}
previous=supported.get(hashlib.sha256(main.read_bytes()).hexdigest())
if previous is None:
    sys.exit('Sorgente non riconosciuta (1.0.9–1.0.19): nessun file modificato.')
if wave.exists() or any(p.is_symlink() for p in helpers):
    sys.exit('Moduli inattesi: nessun file modificato.')
if previous in ('1.0.14+28','1.0.15+29','1.0.16+30','1.0.19+33'):
    if not all(p.is_file() and p.read_bytes()==(root/p.name).read_bytes() for p in helpers):
        sys.exit('Moduli download diversi dalla versione attesa: nessun file modificato.')
elif any(p.exists() for p in helpers):
    sys.exit('Moduli download inattesi: nessun file modificato.')
updated,n=re.subn(r'^version:[ \t]*'+re.escape(previous)+r'[ \t]*$', 'version: 1.0.20+34',pub.read_text(),count=1,flags=re.M)
if n!=1:sys.exit('Versione pubspec non corrispondente alla sorgente.')
if not re.search(r'^  url_launcher:',updated,re.M):
    updated,count=re.subn(r'^dependencies:[ \t]*$', 'dependencies:\n  url_launcher: ^6.3.2',updated,count=1,flags=re.M)
    if count!=1:sys.exit('Sezione dependencies non trovata.')
swift=window.read_text()
if 'foxtrotPressureSource' not in swift or 'FoxtrotMediaBridge' not in swift:
    sys.exit('Configurazione macOS 0.1.8 non presente.')
configs={}
for f in entitlements:
    data=plistlib.loads(f.read_bytes())
    # Only the sandbox's user-selected file access changes. No full disk access.
    if data.get('com.apple.security.app-sandbox'):
        data.pop('com.apple.security.files.user-selected.read-only',None)
        data['com.apple.security.files.user-selected.read-write']=True
    configs[f]=plistlib.dumps(data,sort_keys=False)
backup=target/('.foxtrot-backup-'+datetime.datetime.now().strftime('%Y%m%d-%H%M%S-%f'))
backup.mkdir()
for f in [main,pub,window,*entitlements,*helpers,target/'pubspec.lock']:
    if f.is_file():shutil.copy2(f,backup/f.name)
try:
    shutil.copy2(root/'main.dart',main)
    pub.write_text(updated)
    for f in helpers:shutil.copy2(root/f.name,f)
    for f,data in configs.items():f.write_bytes(data)
except Exception:
    for f in [main,pub,*entitlements]:shutil.copy2(backup/f.name,f)
    for f in helpers:
        if (backup/f.name).is_file():shutil.copy2(backup/f.name,f)
        else:f.unlink(missing_ok=True)
    raise
print(backup)
