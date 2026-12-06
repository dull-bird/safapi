import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]

class FriendlyCopyTests(unittest.TestCase):
    def test_primary_card_is_compact_with_only_conditional_failure_retry(self):
        source = (ROOT / 'Sources/SafariPiApp/ReadingCompanionCard.swift').read_text().split('struct CompanionPrivacySettings')[0]
        self.assertEqual(source.count('Button('), 1)
        self.assertIn('if companion.readingFailure != nil || (companion.waitingForPage && companion.preparationFollowupDelay == nil)', source)
        self.assertIn('action: onRetry)', source)
        self.assertIn('重新读取', source)
        self.assertIn('lineLimit(2)', source)
        for unwanted in ('Toggle(', '讨论当前页', '重新预读', '排除本站', '本地', '章节', '字符', '不自动上传'):
            self.assertNotIn(unwanted, source)
        self.assertIn('friendlyStatus', source)
    def test_application_copy_has_no_middle_dot_separators(self):
        forbidden = ('·', '•', '贴题的开场', '陪我一起看', '暂时休息', '我在这里，随时可以聊聊')
        for folder in ('Sources/SafariPiApp', 'Sources/SafariPiCore'):
            for path in (ROOT / folder).glob('*.swift'):
                text = path.read_text()
                for token in forbidden:
                    self.assertNotIn(token, text, f'{token} in {path}')
    def test_titlebar_is_native_single_row_and_diagnostics_are_optional(self):
        titlebar = (ROOT / 'Sources/SafariPiApp/CompactTitlebar.swift').read_text()
        controller = (ROOT / 'Sources/SafariPiApp/CompanionPanelController.swift').read_text()
        body = (ROOT / 'Sources/SafariPiApp/CompanionView.swift').read_text()
        self.assertIn('NSTitlebarAccessoryViewController()', titlebar)
        self.assertIn('Attribute.left', titlebar)
        self.assertIn('.right, actionsWidth', titlebar)
        self.assertIn('CompactTitlebar.install(on: panel', controller)
        self.assertNotIn('headerBar', body)
        self.assertNotIn('Spacer().frame(width: 58)', body)
        self.assertIn('if showProcessRecords { Divider(); footerBar }', body)
        main = (ROOT / 'Sources/SafariPiApp/main.swift').read_text()
        self.assertIn('normal app launch was not attempted', main)
        client = (ROOT / 'Sources/SafariPiApp/PiRpcClient.swift').read_text().split('func newSession() async {', 1)[1].split('func selectModel(', 1)[0]
        self.assertLess(client.index('if result.cancelled { return }'), client.index('self.transcript.reset()'))
        self.assertLess(client.index('decodeNewSessionResult'), client.index('self.nativeScopeBound = false'))

    def test_native_conversation_boundary_is_visible_and_history_takes_precedence(self):
        source = (ROOT / 'Sources/SafariPiApp/TopicConversationBar.swift').read_text()
        self.assertIn('Text(contextBoundaryText)', source)
        self.assertIn('同组标签共享对话', source)
        self.assertIn('本页专属对话', source)
        for old_jargon in ('按组名匹配，身份未核实', '按网页地址匹配，非标签身份', '已自动跟随 Safari 原生标签页组'):
            self.assertNotIn(old_jargon, source)
        help_body = source.split('private var contextHelpText: String {', 1)[1]
        self.assertLess(help_body.index('if workspace.isViewingHistoricalOverride'), help_body.index('if let group'))

    def test_teaching_style_is_explicit(self):
        prompt = (ROOT / 'Resources/safari-system-prompt.md').read_text()
        for instruction in ('第一性原理', '因果关系', '避免“不是', '避免防御性', '具体的话说明', '“·”“•”'):
            self.assertIn(instruction, prompt)
