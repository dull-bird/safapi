import pathlib, plistlib, subprocess, sys, tempfile, unittest
ROOT=pathlib.Path(__file__).resolve().parents[2]
APP=ROOT/'dist/SafaPi.app'

@unittest.skipUnless(sys.platform=='darwin' and APP.is_dir(),'requires a built macOS app')
class InstallerTests(unittest.TestCase):
    def call(self,destination,backup):
        return subprocess.run([sys.executable,str(ROOT/'scripts/install-app.py'),'--no-launch','--destination',str(destination),'--backup-root',str(backup)],capture_output=True,text=True)
    def test_install_and_replace_preserve_signed_payload_and_previous_app(self):
        with tempfile.TemporaryDirectory(prefix='safapi-install-test-') as work:
            root=pathlib.Path(work);dest=root/'Applications';backup=root/'Backups'
            first=self.call(dest,backup);self.assertEqual(first.returncode,0,first.stderr)
            self.assertTrue((dest/'SafaPi.app/Contents/MacOS/SafaPi').is_file())
            second=self.call(dest,backup);self.assertEqual(second.returncode,0,second.stderr)
            self.assertEqual(len(list(backup.glob('*/SafaPi.app'))),1)
            self.assertEqual((dest/'SafaPi.app/Contents/MacOS/SafaPi').read_bytes(),(APP/'Contents/MacOS/SafaPi').read_bytes())
    def test_never_overwrite_unrelated_application(self):
        with tempfile.TemporaryDirectory(prefix='safapi-install-test-') as work:
            root=pathlib.Path(work);dest=root/'Applications';contents=dest/'SafaPi.app/Contents';contents.mkdir(parents=True)
            marker=contents/'Info.plist';data=plistlib.dumps({'CFBundleIdentifier':'example.unrelated'});marker.write_bytes(data)
            result=self.call(dest,root/'Backups');self.assertNotEqual(result.returncode,0)
            self.assertIn('Refusing to overwrite another app',result.stderr);self.assertEqual(marker.read_bytes(),data)
    def test_never_replace_symlink_destination(self):
        with tempfile.TemporaryDirectory(prefix='safapi-install-test-') as work:
            root=pathlib.Path(work);dest=root/'Applications';dest.mkdir();(dest/'SafaPi.app').symlink_to(APP,target_is_directory=True)
            result=self.call(dest,root/'Backups');self.assertNotEqual(result.returncode,0)
            self.assertIn('Refusing to replace a symlink',result.stderr)

if __name__=='__main__': unittest.main()
