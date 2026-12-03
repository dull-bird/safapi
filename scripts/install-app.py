#!/usr/bin/env python3
"""Install only the built SafaPi bundle; preserve settings and backup prior app."""
import argparse, pathlib, plistlib, shutil, subprocess, tempfile, time
ROOT=pathlib.Path(__file__).resolve().parents[1]
ID='com.dullbird.safari-pi'
p=argparse.ArgumentParser();p.add_argument('--source',type=pathlib.Path,default=ROOT/'dist/SafaPi.app');p.add_argument('--destination',type=pathlib.Path,default=pathlib.Path('/Applications'));p.add_argument('--no-launch',action='store_true',help='Verification mode: do not stop or launch apps');p.add_argument('--backup-root',type=pathlib.Path,default=pathlib.Path.home()/'Library/Application Support/SafariPi/Backups');args=p.parse_args()
def run(*cmd): return subprocess.run(cmd,check=True,capture_output=True,text=True).stdout
def info(app): return plistlib.loads((app/'Contents/Info.plist').read_bytes())
def running():
    ids=subprocess.run(['pgrep','-x','SafariPi|SafaPi'],capture_output=True,text=True).stdout.split()
    found=[]
    for pid in ids:
        process=subprocess.run(['ps','-p',pid,'-o','comm='],capture_output=True,text=True)
        if process.returncode or not process.stdout.strip(): continue
        path=pathlib.Path(process.stdout.strip())
        try:
            if info(path.parents[2])['CFBundleIdentifier']==ID: found.append(pid)
        except (OSError,ValueError,KeyError,IndexError): pass
    return found
source=args.source.expanduser().resolve();metadata=info(source)
assert metadata['CFBundleIdentifier']==ID and metadata['CFBundleName']=='SafaPi' and metadata['CFBundleExecutable']=='SafaPi', 'Not the SafaPi app'
run('codesign','--verify','--deep','--strict',str(source))
destination=args.destination.expanduser();destination.mkdir(parents=True,exist_ok=True);destination=destination.resolve()
target=destination/'SafaPi.app'
if target.is_symlink(): raise RuntimeError('Refusing to replace a symlink destination')
if target.exists() and info(target)['CFBundleIdentifier']!=ID: raise RuntimeError('Refusing to overwrite another app')
if source==target: raise RuntimeError('Source is already installed')
if not args.no_launch:
    if running():
        run('osascript','-e','if application id "com.dullbird.safari-pi" is running then tell application id "com.dullbird.safari-pi" to quit')
        deadline=time.monotonic()+10
        while running():
            if time.monotonic()>deadline: raise RuntimeError('Old app is still running; installation stopped without killing it')
            time.sleep(0.15)
stage=pathlib.Path(tempfile.mkdtemp(prefix='.SafaPi-install-',dir=destination))
previous=stage/'previous.app';incoming=stage/'SafaPi.app';installed=False;success=False
try:
    run('ditto',str(source),str(incoming));run('codesign','--verify','--deep','--strict',str(incoming))
    if target.exists(): target.rename(previous)
    try:
        incoming.rename(target);installed=True
        run('codesign','--verify','--deep','--strict',str(target))
        assert info(target)==metadata
        if previous.exists():
            backup_root=args.backup_root.expanduser();backup_root.mkdir(parents=True,exist_ok=True,mode=0o700)
            backup=pathlib.Path(tempfile.mkdtemp(prefix='SafaPi-',dir=backup_root))/'SafaPi.app'
            run('ditto',str(previous),str(backup));print('PREVIOUS_APP_BACKUP',backup)
        success=True
    except Exception:
        if installed: target.rename(stage/'failed-new.app')
        if previous.exists(): previous.rename(target)
        raise
finally:
    # Preserve the only old copy if rollback failed; otherwise remove our stage.
    if not previous.exists() or success: shutil.rmtree(stage)
    else: print('INSTALL_STAGE_RETAINED',stage)
print('INSTALLED',metadata['CFBundleShortVersionString'],target)
if not args.no_launch:
    register='/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister'
    run(register,'-f',str(target))
    pbs=pathlib.Path('/System/Library/CoreServices/pbs')
    if pbs.is_file():
        subprocess.run([str(pbs),'-update'],check=False,capture_output=True,text=True)
    run('open','-n',str(target))
    print('LAUNCHED',target)
