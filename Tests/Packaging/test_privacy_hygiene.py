"""Automated privacy, credential, and personal-data leak checks for public releases."""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]

PUBLIC_SCAN_ROOTS = [
    ROOT / "Sources",
    ROOT / "Resources",
    ROOT / "scripts",
    ROOT / "website",
    ROOT / ".github",
    ROOT / "README.md",
    ROOT / "README.zh-CN.md",
    ROOT / "CHANGELOG.md",
    ROOT / "CONTRIBUTING.md",
    ROOT / "SECURITY.md",
    ROOT / "docs/privacy-and-release-hygiene.md",
]

STRICT_PUBLIC_DOCS = [
    ROOT / "website",
    ROOT / "README.md",
    ROOT / "README.zh-CN.md",
    ROOT / "CHANGELOG.md",
    ROOT / "CONTRIBUTING.md",
    ROOT / "SECURITY.md",
    ROOT / "docs/privacy-and-release-hygiene.md",
]

FORBIDDEN_PATTERNS = [
    (re.compile(r"/Users/"), "Absolute macOS home directory path"),
    (re.compile(r"dull_bird"), "Local macOS username"),
    (re.compile(r"23N6TTDPZY"), "Personal Apple Team ID"),
    (re.compile(r"dullbirdzw\.workers\.dev"), "Personal workers domain"),
    (re.compile(r"h800-toolkit"), "Personal cluster repository reference"),
    (re.compile(r"@link\.cuhk\.edu\.hk", re.IGNORECASE), "Personal university email"),
    (re.compile(r"\bsk-[A-Za-z0-9]{20,}\b"), "Potential API secret key"),
    (re.compile(r"\bAIza[0-9A-Za-z_-]{20,}\b"), "Potential Google API key"),
    (re.compile(r"\bghp_[0-9A-Za-z]{20,}\b"), "Potential GitHub PAT"),
    (re.compile(r"\bgho_[0-9A-Za-z]{20,}\b"), "Potential GitHub OAuth token"),
]

BINARY_SUFFIXES = {".woff2", ".icns", ".png", ".jpg", ".jpeg", ".dmg", ".mp4", ".gif"}


def iter_files(targets):
    for target in targets:
        if target.is_file():
            yield target
        elif target.is_dir():
            for path in target.rglob("*"):
                if path.is_file() and path.suffix.lower() not in BINARY_SUFFIXES and "__pycache__" not in path.parts:
                    yield path


class PrivacyHygieneTests(unittest.TestCase):
    def test_public_code_and_docs_contain_no_personal_paths_team_ids_or_secrets(self):
        for path in iter_files(PUBLIC_SCAN_ROOTS):
            text = path.read_text(encoding="utf-8", errors="ignore")
            for pattern, label in FORBIDDEN_PATTERNS:
                self.assertIsNone(
                    pattern.search(text),
                    f"{label} found in {path.relative_to(ROOT)}",
                )

    def test_public_facing_docs_and_website_contain_no_local_handles(self):
        for path in iter_files(STRICT_PUBLIC_DOCS):
            text = path.read_text(encoding="utf-8", errors="ignore")
            self.assertNotIn("dull_bird", text, f"Local handle found in {path.relative_to(ROOT)}")

    def test_gitignore_excludes_private_and_build_artifacts(self):
        gitignore = (ROOT / ".gitignore").read_text(encoding="utf-8")
        for required in (".pi/", "TESTING.md", "docs/*", "!docs/privacy-and-release-hygiene.md", ".env", "dist/", "*.dmg"):
            self.assertIn(required, gitignore)


if __name__ == "__main__":
    unittest.main()
