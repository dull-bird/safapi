"""UI wiring only; model grouping behavior is covered by Swift unit tests."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]


class ModelMenuTests(unittest.TestCase):
    def test_menu_uses_provider_submenus_and_qualified_selection(self):
        source = (ROOT / 'Sources/SafariPiApp/PiChatView.swift').read_text()
        self.assertIn('PiModelProviderGroup.grouped(', source)
        self.assertIn('ForEach(group.models)', source)
        self.assertNotIn('ForEach(piBackend.availableModels)', source)
        self.assertIn('selectModel(model)', source)
        self.assertIn('qualifiedKey == model.qualifiedKey', source)


if __name__ == '__main__':
    unittest.main()
