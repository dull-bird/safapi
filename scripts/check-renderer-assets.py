#!/usr/bin/env python3
"""Verify exact bundled local renderer assets and forbid extra files."""
import hashlib,json,pathlib,sys
root=pathlib.Path(sys.argv[1]) if len(sys.argv)>1 else pathlib.Path(__file__).resolve().parents[1]/'Resources/Markdown'
manifest=json.loads((root/'manifest.json').read_text())
actual={str(p.relative_to(root)) for p in root.rglob('*') if p.is_file()}
if actual!=set(manifest)|{'manifest.json'}: raise SystemExit('Renderer asset set mismatch')
for name,digest in manifest.items():
    path=root/name
    if pathlib.PurePosixPath(name).is_absolute() or '..' in pathlib.PurePosixPath(name).parts or path.is_symlink() or hashlib.sha256(path.read_bytes()).hexdigest()!=digest: raise SystemExit('Renderer integrity mismatch: '+name)
if len(list((root/'fonts').glob('*.woff2')))!=20: raise SystemExit('Missing local fonts')
print('RENDER_ASSETS_OK',len(manifest),'pinned files, 20 local fonts')
