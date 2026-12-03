"""Offline policy/static tests, not Safari or signing acceptance."""
import importlib.util
import os
from pathlib import Path
import plistlib
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("safapi_check_dmg", ROOT / "scripts/check-dmg.py")
CHECK = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CHECK)
NATIVE = {"com.apple.security.automation.apple-events": True}
GROUP = [os.environ.get("SAFAPI_APP_GROUP", "YOUR_TEAM_ID.com.dullbird.safari-pi")]


class PluginFreeTests(unittest.TestCase):
    def setUp(self):
        self.work = tempfile.TemporaryDirectory()
        self.addCleanup(self.work.cleanup)
        self.app = Path(self.work.name) / "SafaPi.app"
        (self.app / "Contents").mkdir(parents=True)
        self.info = {"SafaPiSafariExtensionBundled": False, "CFBundleShortVersionString": "fixture"}
        self.save_info()

    def save_info(self):
        (self.app / "Contents/Info.plist").write_bytes(plistlib.dumps(self.info))

    def test_default_policy_accepts_native_without_group(self):
        self.assertFalse(CHECK.check_bundle_mode(self.app, entitlements=NATIVE))

    def test_default_rejects_plugins_or_group_entitlement(self):
        with self.assertRaises(AssertionError):
            CHECK.check_bundle_mode(self.app, entitlements={**NATIVE, "com.apple.security.application-groups": GROUP})
        (self.app / "Contents/PlugIns").mkdir()
        with self.assertRaises(AssertionError):
            CHECK.check_bundle_mode(self.app, entitlements=NATIVE)

    def test_mode_marker_must_be_explicit_boolean(self):
        for marker in (None, "false", 0):
            self.info["SafaPiSafariExtensionBundled"] = marker if marker is not None else ""
            self.save_info()
            with self.assertRaises(AssertionError):
                CHECK.check_bundle_mode(self.app, entitlements=NATIVE)

    def test_research_requires_explicit_permission_and_preserves_checks(self):
        self.info["SafaPiSafariExtensionBundled"] = True
        self.save_info()
        entitlements = {**NATIVE, "com.apple.security.application-groups": GROUP}
        with self.assertRaises(AssertionError):
            CHECK.check_bundle_mode(self.app, entitlements=entitlements)
        ext = self.app / "Contents/PlugIns/SafaPiExtension.appex/Contents"
        (ext / "Resources").mkdir(parents=True)
        (ext / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "com.dullbird.safari-pi.extension",
            "CFBundleShortVersionString": "fixture",
            "NSExtension": {"NSExtensionPointIdentifier": "com.apple.Safari.web-extension"},
        }))
        for name in ("manifest.json", "background.js"):
            (ext / "Resources" / name).write_text("fixture")
        self.assertTrue(CHECK.check_bundle_mode(self.app, allow_research_extension=True, entitlements=entitlements))
        (ext / "Resources/background.js").unlink()
        with self.assertRaises(AssertionError):
            CHECK.check_bundle_mode(self.app, allow_research_extension=True, entitlements=entitlements)

    def test_default_build_native_entitlements_and_no_registration(self):
        build = (ROOT / "scripts/build-app.sh").read_text()
        self.assertIn('WITH_SAFARI_EXTENSION="${WITH_SAFARI_EXTENSION:-0}"', build)
        call = build.index('bash "$ROOT_DIR/scripts/build-safari-extension.sh"')
        gate = build.rfind('if [[ "$WITH_SAFARI_EXTENSION" == 1 ]]; then', 0, call)
        self.assertGreater(gate, 0)
        native = plistlib.loads((ROOT / "Resources/SafaPi.entitlements").read_bytes())
        self.assertEqual(native, NATIVE)
        research = plistlib.loads((ROOT / "Extension/SafaPiExtension/SafaPiHost.entitlements").read_bytes())
        self.assertEqual(research["com.apple.security.application-groups"], GROUP)
        for name in ("build-app.sh", "build-safari-extension.sh", "package-dmg.sh", "install-app.py"):
            self.assertNotIn("pluginkit", (ROOT / "scripts" / name).read_text())

    def test_runtime_and_copy_preserve_native_route_and_refusal(self):
        monitor = (ROOT / "Sources/SafariPiApp/SafariTabMonitor.swift").read_text()
        self.assertIn("workspace.update(registry, nativeTabGroup: tracker.activeTabGroupName)", monitor)
        self.assertIn("if extensionBridge.isResearchExtensionBundled { extensionBridge.start() }", monitor)
        self.assertNotIn("extensionBridge.matchActiveTab", monitor)
        settings = (ROOT / "Sources/SafariPiApp/CompanionSettingsView.swift").read_text()
        self.assertNotIn("打开 Safari 扩展设置", settings)
        self.assertIn("无需扩展", settings)
        tools = (ROOT / "Resources/safari-pi-bridge.ts").read_text()
        self.assertIn("no Safari extension required", tools)
        self.assertNotIn("Records verified ownership", tools)
        capabilities = (ROOT / "Sources/SafariPiApp/RuntimeCapabilitiesView.swift").read_text()
        self.assertIn('case "safari_close_temp_tabs": return "自动清理不可用', capabilities)

    def test_disabled_direct_methods_gate_before_container_or_safari_api(self):
        bridge = (ROOT / "Sources/SafariPiApp/SafariExtensionBridge.swift").read_text()
        self.assertIn("guard researchOrFixtureEnabled else { return nil }", bridge)
        self.assertIn("guard researchOrFixtureEnabled, enableNotifications else { return }", bridge)
        self.assertIn("guard isResearchExtensionBundled else { return }", bridge)
        self.assertIn('object(forInfoDictionaryKey: "SafaPiSafariExtensionBundled")', bridge)


if __name__ == "__main__":
    unittest.main()
