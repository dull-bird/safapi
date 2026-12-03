"""Static regression guards, not Safari enablement or native messaging acceptance."""
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]


class ExtensionSafetyTests(unittest.TestCase):
    def test_no_browser_mutations_until_close_and_window_proofs_exist(self):
        background = (ROOT / "Extension/SafaPiExtension/Resources/background.js").read_text()
        self.assertNotIn("browser.tabs.remove(", background)
        self.assertNotIn("browser.tabs.create(", background)
        self.assertIn("selectionVerified: true", background)
        self.assertIn("func: captureSelectionEvidence", background)

    def test_selection_probe_has_no_all_sites_permission(self):
        manifest = json.loads((ROOT / "Extension/SafaPiExtension/Resources/manifest.json").read_text())
        self.assertIn("activeTab", manifest["permissions"])
        self.assertIn("scripting", manifest["permissions"])
        self.assertNotIn("host_permissions", manifest)
        self.assertNotIn("<all_urls>", json.dumps(manifest))
        self.assertNotIn("content_scripts", manifest)

    def test_ad_hoc_does_not_silently_drop_required_entitlements(self):
        build = (ROOT / "scripts/build-app.sh").read_text()
        research = (ROOT / "scripts/build-safari-extension.sh").read_text()
        ext = research.index('EXT_SIGN_OPTIONS=(--entitlements')
        app = build.index('APP_SIGN_OPTIONS=(--entitlements')
        self.assertLess(ext, research.index('if [[ "$SIGN_IDENTITY" != "-" ]]; then', ext))
        self.assertLess(app, build.index('if [[ "$SIGN_IDENTITY" != "-" ]]; then', app))
        self.assertIn("entitlements.get('com.apple.security.app-sandbox') is True", research)
        self.assertIn("entitlements.get('com.apple.security.application-groups') ==", research)
        self.assertIn("'com.apple.security.application-groups' not in entitlements", build)


if __name__ == "__main__":
    unittest.main()
