#!/usr/bin/env python3
"""Read-only DMG verification. Default artifacts must be plugin-free."""
import argparse
import hashlib
import os
import pathlib
import plistlib
import stat
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
EXPECTED_APP_GROUP = os.environ.get('SAFAPI_APP_GROUP', 'YOUR_TEAM_ID.com.dullbird.safari-pi')


def run(*cmd):
    return subprocess.run(cmd, check=True, capture_output=True, text=True).stdout


def check_bundle_mode(app, *, allow_research_extension=False, entitlements):
    """Pure filesystem/policy checks; granting optional mode is explicit, not inferred."""
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    research = info.get('SafaPiSafariExtensionBundled')
    assert type(research) is bool, 'Missing explicit bundle-mode marker'
    assert entitlements.get('com.apple.security.automation.apple-events') is True
    ext = app / 'Contents/PlugIns/SafaPiExtension.appex'
    if research:
        assert allow_research_extension, 'Research extension is not allowed in a default artifact'
        assert entitlements.get('com.apple.security.application-groups') == [EXPECTED_APP_GROUP]
        ext_info = plistlib.loads((ext / 'Contents/Info.plist').read_bytes())
        assert ext_info['CFBundleIdentifier'] == 'com.dullbird.safari-pi.extension'
        assert ext_info['CFBundleShortVersionString'] == info['CFBundleShortVersionString']
        assert ext_info['NSExtension']['NSExtensionPointIdentifier'] == 'com.apple.Safari.web-extension'
        for name in ('manifest.json', 'background.js'):
            assert (ext / 'Contents/Resources' / name).is_file()
    else:
        assert not (app / 'Contents/PlugIns').exists(), 'Default bundle must contain no plugins'
        assert 'com.apple.security.application-groups' not in entitlements, 'Default host must not require an App Group'
    return research


def payload(folder):
    entries = {}
    for item in folder.rglob('*'):
        assert not item.is_symlink(), 'Unexpected symlink in application'
        mode = stat.S_IMODE(item.stat().st_mode)
        relative = str(item.relative_to(folder))
        if item.is_dir():
            assert mode == 0o755, f'Unexpected directory mode: {relative}'
            entries[relative] = ('directory', mode)
        else:
            executable = relative in ('Contents/MacOS/SafaPi', 'Contents/PlugIns/SafaPiExtension.appex/Contents/MacOS/SafaPiExtension')
            assert mode == (0o755 if executable else 0o644), f'Unexpected file mode: {relative}'
            entries[relative] = (hashlib.sha256(item.read_bytes()).hexdigest(), mode)
    return entries


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('dmg', type=pathlib.Path)
    parser.add_argument('--allow-research-extension', action='store_true', help='Explicitly permit a non-default research artifact; not enablement')
    args = parser.parse_args()
    source = ROOT / 'dist/SafaPi.app'
    with tempfile.TemporaryDirectory(prefix='safapi-dmg-check-') as work:
        mount = pathlib.Path(work) / 'volume'
        mount.mkdir()
        attached = False
        try:
            run('hdiutil', 'attach', '-readonly', '-nobrowse', '-mountpoint', str(mount), str(args.dmg.resolve()))
            attached = True
            app = mount / 'SafaPi.app'
            info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
            assert info['CFBundleName'] == info['CFBundleExecutable'] == 'SafaPi'
            assert info['CFBundleIdentifier'] == 'com.dullbird.safari-pi'
            assert info['CFBundleShortVersionString'] == (ROOT / 'VERSION').read_text().strip()
            assert (mount / 'Applications').is_symlink() and (mount / 'Applications').readlink() == pathlib.Path('/Applications')
            assert (mount / 'Read Me.txt').is_file()
            for name in ('SafaPi.icns', 'safari-page.js', 'safari-runtime.mjs', 'safari-pi-bridge.ts', 'safari-profile.json', 'safari-system-prompt.md'):
                assert (app / 'Contents/Resources' / name).is_file(), f'Missing native resource: {name}'
            run('codesign', '--verify', '--deep', '--strict', str(app))
            signed = subprocess.run(['codesign', '-d', '--entitlements', ':-', str(app)], check=True, capture_output=True)
            research = check_bundle_mode(app, allow_research_extension=args.allow_research_extension, entitlements=plistlib.loads(signed.stdout))
            assert payload(app) == payload(source), 'DMG payload or modes differ from built app'
            forbidden_names = {'auth.json', 'settings.json', 'models-store.json', 'provider-openai-hkrc.ts', '.env'}
            forbidden_dirs = {'runtimes', 'profiles', 'sessions', 'conversations', 'Backups'}
            for item in mount.rglob('*'):
                assert item.name not in forbidden_names, f'Private runtime/auth file in DMG: {item}'
                assert item.suffix.lower() not in {'.pem', '.key', '.p12'}, f'Private key file in DMG: {item}'
                if item.is_dir():
                    assert item.name not in forbidden_dirs, f'Private runtime/user directory in DMG: {item}'
            arch = run('lipo', '-archs', str(app / 'Contents/MacOS/SafaPi')).strip()
            assert set(arch.split()) <= {'arm64', 'x86_64'} and arch
            if research:
                ext = app / 'Contents/PlugIns/SafaPiExtension.appex'
                assert set(arch.split()) == set(run('lipo', '-archs', str(ext / 'Contents/MacOS/SafaPiExtension')).split())
                ext_signed = subprocess.run(['codesign', '-d', '--entitlements', ':-', str(ext)], check=True, capture_output=True)
                ext_entitlements = plistlib.loads(ext_signed.stdout)
                assert ext_entitlements.get('com.apple.security.app-sandbox') is True
                assert ext_entitlements.get('com.apple.security.application-groups') == [EXPECTED_APP_GROUP]
            print('DMG_OK', info['CFBundleShortVersionString'], arch, 'explicit-extension-research' if research else 'plugin-free', 'Applications link, entitlements, modes and exact signed payload')
        finally:
            if attached or mount.is_mount():
                run('hdiutil', 'detach', str(mount))


if __name__ == '__main__':
    main()
