// Shared SafaPi tool definitions exposed via private MCP for ACP backends.
// Keep schemas aligned with Resources/safari-pi-bridge.ts.

const tabIdSchema = { type: 'string', minLength: 1, maxLength: 64 };
const reasonSchema = { type: 'string', minLength: 4, maxLength: 300 };
const boundedTextSchema = { type: 'string', minLength: 1, maxLength: 300 };
const docIdSchema = { type: 'string', minLength: 1, maxLength: 64 };
const offsetSchema = { type: 'integer', minimum: 0, maximum: 5000000 };
const lengthSchema = { type: 'integer', minimum: 200, maximum: 12000 };

export const SAFARI_TOOL_DEFS = [
  {
    name: 'safari_current_tab',
    operation: 'current_tab',
    readOnly: true,
    description: 'Fresh active tab metadata, related tabs, optionally bounded page text. Use safari_inspect_tab for paragraph citations, forms and video.',
    inputSchema: {
      type: 'object',
      properties: {
        includeContent: { type: 'boolean' },
        offset: offsetSchema,
        length: lengthSchema,
      },
      additionalProperties: false,
    },
  },
  {
    name: 'safari_list_tabs',
    operation: 'list_tabs',
    readOnly: true,
    description: 'List current conversation/group tabs, including pinned tabs; pin state may be unknown. Use safari_find_tabs with scope=all, query and reason for deliberate cross-context discovery.',
    inputSchema: {
      type: 'object',
      properties: {
        limit: { type: 'integer', minimum: 1, maximum: 100 },
      },
      additionalProperties: false,
    },
  },
  {
    name: 'safari_find_tabs',
    operation: 'find_tabs',
    readOnly: true,
    description: 'Find open tabs by title, domain, arXiv ID or repository.',
    inputSchema: {
      type: 'object',
      properties: {
        query: boundedTextSchema,
        reason: reasonSchema,
        scope: { type: 'string', enum: ['group', 'all'] },
        limit: { type: 'integer', minimum: 1, maximum: 30 },
      },
      required: ['query'],
      additionalProperties: false,
    },
  },
  {
    name: 'safari_read_tab',
    operation: 'read_tab',
    readOnly: true,
    description: 'Read bounded text/selection with pagination. For clickable exact paragraph citations use safari_inspect_tab.',
    inputSchema: {
      type: 'object',
      properties: {
        tabId: tabIdSchema,
        reason: reasonSchema,
        offset: offsetSchema,
        length: lengthSchema,
      },
      additionalProperties: false,
    },
  },
  {
    name: 'safari_focus_tab',
    operation: 'focus_tab',
    readOnly: false,
    description: 'Focus an existing tab when requested. Does not close anything.',
    inputSchema: {
      type: 'object',
      properties: {
        tabId: tabIdSchema,
      },
      required: ['tabId'],
      additionalProperties: false,
    },
  },
  {
    name: 'safari_inspect_tab',
    operation: 'inspect_tab',
    readOnly: true,
    description: 'Read fresh rendered page: documentId, paragraph and table-row blocks with citationURL, selection, visible editable fields/old values, interactive controls (buttons/menus/tabs/links with hazard flags), scroll metrics, video time and accessible captions. On supported Canvas e-book readers (WeRead Web), runs local on-device macOS Vision OCR for current-screen blocks (highlightable via safari_highlight_page) and bounded active-chapter reading. Must inspect before fill, click, highlight, or seek.',
    inputSchema: {
      type: 'object',
      properties: {
        tabId: tabIdSchema,
        reason: reasonSchema,
      },
      additionalProperties: false,
    },
  },
  {
    name: 'safari_open_url',
    operation: 'open_url',
    readOnly: false,
    description: 'Open public HTTP(S) URL as a NEW tab in the SAME current Safari window (never spawns extra windows when a window is open), automatically joining the current conversation. Uses native Safari operations; no Safari extension required.',
    inputSchema: {
      type: 'object',
      properties: {
        url: { type: 'string', minLength: 1, maxLength: 4000 },
        groupName: { type: 'string', minLength: 1, maxLength: 80 },
      },
      required: ['url'],
      additionalProperties: false,
    },
  },
  {
    name: 'safari_close_temp_tabs',
    operation: 'close_temp_tabs',
    readOnly: false,
    description: 'Automatic tab cleanup is currently unavailable. This endpoint returns an explicit refusal and never closes any tab. Do not claim cleanup succeeded.',
    inputSchema: {
      type: 'object',
      properties: {
        tabIds: { type: 'array', items: { type: 'integer', minimum: 1 }, minItems: 1, maxItems: 32 },
      },
      additionalProperties: false,
    },
  },
  {
    name: 'safari_fill_field',
    operation: 'fill_field',
    readOnly: false,
    description: 'Fill one freshly inspected non-sensitive field, only when user requests filling/drafting. Host checks same document, URL and old value. NEVER submits, sends or clicks buttons. Re-inspect after each fill.',
    inputSchema: {
      type: 'object',
      properties: {
        tabId: tabIdSchema,
        documentId: docIdSchema,
        elementId: docIdSchema,
        value: { type: 'string', maxLength: 16000 },
      },
      required: ['tabId', 'documentId', 'elementId', 'value'],
      additionalProperties: false,
    },
  },
  {
    name: 'safari_locate',
    operation: 'locate',
    readOnly: false,
    description: 'Scroll/highlight a previously read paragraph using the UUID from its host citationURL. Rejects stale document or quote.',
    inputSchema: {
      type: 'object',
      properties: {
        citationId: { type: 'string', minLength: 36, maxLength: 36 },
      },
      required: ['citationId'],
      additionalProperties: false,
    },
  },
  {
    name: 'safari_highlight_page',
    operation: 'highlight_page',
    readOnly: false,
    description: 'Apply or clear local read-only key-point highlights and brief note tooltips on a freshly inspected webpage. Proactively call when the user asks to highlight key points/caveats/takeaways or triggers the Highlight Page chip. Never modifies page forms or data. Requires documentId and exact elementId/quote from safari_inspect_tab.',
    inputSchema: {
      type: 'object',
      properties: {
        action: { type: 'string', enum: ['apply', 'clear'] },
        tabId: tabIdSchema,
        documentId: docIdSchema,
        highlights: {
          type: 'array',
          minItems: 1,
          maxItems: 6,
          items: {
            type: 'object',
            properties: {
              elementId: docIdSchema,
              quote: { type: 'string', minLength: 4, maxLength: 240 },
              note: { type: 'string', minLength: 1, maxLength: 140 },
              kind: { type: 'string', enum: ['key', 'caution', 'concept', 'takeaway'] },
            },
            required: ['elementId', 'quote', 'note'],
            additionalProperties: false,
          },
        },
      },
      required: ['action'],
      additionalProperties: false,
    },
  },
  {
    name: 'safari_seek_video',
    operation: 'seek_video',
    readOnly: false,
    description: 'Seek an inspected audio/video to a known time. Does not start playback or transcribe.',
    inputSchema: {
      type: 'object',
      properties: {
        tabId: tabIdSchema,
        documentId: docIdSchema,
        elementId: docIdSchema,
        seconds: { type: 'number', minimum: 0, maximum: 1000000 },
      },
      required: ['tabId', 'documentId', 'elementId', 'seconds'],
      additionalProperties: false,
    },
  },
  {
    name: 'safari_video_danmaku',
    operation: 'video_danmaku',
    readOnly: false,
    description: 'Send or clear pure local AI danmaku overlay on the current video player in Safari. Never submits real network danmaku or comments to any website. Requires verified documentId from safari_inspect_tab.',
    inputSchema: {
      type: 'object',
      properties: {
        action: { type: 'string', enum: ['send', 'clear'] },
        tabId: tabIdSchema,
        documentId: docIdSchema,
        items: {
          type: 'array',
          minItems: 1,
          maxItems: 6,
          items: {
            type: 'object',
            properties: {
              text: { type: 'string', minLength: 1, maxLength: 60 },
              style: { type: 'string', enum: ['insight', 'explain', 'vocab', 'question', 'react'] },
              mode: { type: 'string', enum: ['scroll', 'top'] },
            },
            required: ['text'],
            additionalProperties: false,
          },
        },
      },
      required: ['action'],
      additionalProperties: false,
    },
  },
  {
    name: 'safari_history',
    operation: 'history',
    readOnly: true,
    description: 'Search observed browsing this SafaPi session, or Safari on-disk history only when scope=safari. Read only, bounded; OS privacy permissions may deny disk history.',
    inputSchema: {
      type: 'object',
      properties: {
        query: { type: 'string', maxLength: 300 },
        scope: { type: 'string', enum: ['session', 'safari'] },
      },
      additionalProperties: false,
    },
  },
  {
    name: 'safari_topic',
    operation: 'topic',
    readOnly: true,
    description: 'List active Safari native Tab Group (when detected) and SafaPi linked conversation groups, or rename current automatic group.',
    inputSchema: {
      type: 'object',
      properties: {
        action: { type: 'string', enum: ['list', 'rename'] },
        name: { type: 'string', minLength: 1, maxLength: 80 },
      },
      required: ['action'],
      additionalProperties: false,
    },
  },
  {
    name: 'safari_pin_tab',
    operation: 'pin_tab',
    readOnly: false,
    description: 'Pin/unpin a specified tab using Safari accessibility menus; requires Accessibility permission and verified menu state.',
    inputSchema: {
      type: 'object',
      properties: {
        tabId: tabIdSchema,
        pinned: { type: 'boolean' },
      },
      required: ['tabId', 'pinned'],
      additionalProperties: false,
    },
  },
  {
    name: 'safari_a2ui',
    operation: 'a2ui',
    readOnly: false,
    description: 'Proactively render or update an interactive native SwiftUI card in SafaPi sidebar whenever clickable controls save the user typing or clarify choices better than plain text — e.g. comprehension quizzes ("quiz me" / "考考我" via ChoicePicker), multi-option clarifications before drafting or deep-diving (ChoicePicker/CheckBox/TextField), side-by-side comparisons (Tabs), actionable checklists (CheckBox), parameter tuning (Slider), or pre-fill form/mail review cards. Never wait for the user to mention "A2UI" and never put internal jargon like "A2UI" in user-facing titles. Skip for simple plain-text Q&A. Allowlisted components only: Column, Row, Card, Tabs, List, Divider, Text, Badge, Button, TextField, CheckBox, ChoicePicker, Slider (zero HTML/JS). Pass shorthand {action:"render"|"update_data"|"delete", surfaceId, title, subtitle, root, components, dataModel, path} or messages ([{createSurface}, {updateComponents}, {updateDataModel}, {deleteSurface}]).',
    inputSchema: {
      type: 'object',
      properties: {
        action: { type: 'string', enum: ['render', 'update_data', 'delete'] },
        surfaceId: { type: 'string', minLength: 1, maxLength: 64 },
        title: { type: 'string', minLength: 1, maxLength: 120 },
        subtitle: { type: 'string', minLength: 1, maxLength: 240 },
        root: { type: 'string', minLength: 1, maxLength: 64 },
        components: {
          type: 'array',
          minItems: 1,
          maxItems: 48,
          items: { type: 'object', additionalProperties: true },
        },
        dataModel: { type: 'object', additionalProperties: true },
        path: { type: 'string', minLength: 1, maxLength: 256 },
        messages: {
          type: 'array',
          minItems: 1,
          maxItems: 12,
          items: { type: 'object', additionalProperties: true },
        },
      },
      additionalProperties: false,
    },
  },
  {
    name: 'safari_translate_page',
    operation: 'translate_page',
    readOnly: false,
    description: 'Run plugin-free Immersive Translation on the active Safari webpage in bilingual (translation below each paragraph), replace (lossless in-place swap), or off (restore original) mode.',
    inputSchema: {
      type: 'object',
      properties: {
        action: { type: 'string', enum: ['bilingual', 'replace', 'off'] },
        targetLanguage: { type: 'string', enum: ['auto', 'zh-Hans', 'en', 'ja'] },
      },
      required: ['action'],
      additionalProperties: false,
    },
  },
  {
    name: 'safari_navigate_tab',
    operation: 'navigate_tab',
    readOnly: false,
    description: 'Navigate an existing Safari tab in the current workspace (goto public http/https URL, back, forward, or reload). Requires Browser Control permission mode; re-inspect page after navigation.',
    inputSchema: {
      type: 'object',
      properties: {
        tabId: tabIdSchema,
        action: { type: 'string', enum: ['goto', 'back', 'forward', 'reload'] },
        url: { type: 'string', minLength: 1, maxLength: 4000 },
        waitMs: { type: 'integer', minimum: 0, maximum: 3000 },
      },
      required: ['action'],
      additionalProperties: false,
    },
  },
  {
    name: 'safari_click_element',
    operation: 'click_element',
    readOnly: false,
    description: 'Click a visible non-hazardous interactive control (tab, menu item, filter/search button, pagination, link) verified from safari_inspect_tab interactive[]. Requires Browser Control permission mode and documentId + elementId. Hard-blocks payments, purchases, deletions, password/OTP controls, and non-search form submits.',
    inputSchema: {
      type: 'object',
      properties: {
        tabId: tabIdSchema,
        documentId: docIdSchema,
        elementId: docIdSchema,
        expectedText: { type: 'string', maxLength: 120 },
        waitMs: { type: 'integer', minimum: 0, maximum: 3000 },
      },
      required: ['tabId', 'documentId', 'elementId'],
      additionalProperties: false,
    },
  },
  {
    name: 'safari_scroll_page',
    operation: 'scroll_page',
    readOnly: false,
    description: 'Scroll the inspected Safari webpage or its main scrollable container (down, up, top, bottom, or scroll a specific elementId into view) to inspect further sections or tables. Requires documentId from safari_inspect_tab and Browser Control permission mode.',
    inputSchema: {
      type: 'object',
      properties: {
        tabId: tabIdSchema,
        documentId: docIdSchema,
        direction: { type: 'string', enum: ['down', 'up', 'top', 'bottom'] },
        amount: { type: 'number', minimum: 0.2, maximum: 3.0 },
        elementId: docIdSchema,
      },
      required: ['tabId', 'documentId'],
      additionalProperties: false,
    },
  },
  {
    name: 'web_search',
    operation: 'web_search',
    readOnly: true,
    description: 'Direct public search without opening browser tabs. Default Exa general search. Explicit Brave or news/images/videos/places uses the saved credential-safe Brave launcher. Minimal public topic queries only; returns at most 5 source links.',
    inputSchema: {
      type: 'object',
      properties: {
        query: { type: 'string', minLength: 1, maxLength: 500 },
        provider: { type: 'string', enum: ['exa', 'brave'] },
        index: { type: 'string', enum: ['web', 'news', 'images', 'videos', 'places'] },
      },
      required: ['query'],
      additionalProperties: false,
    },
  },
  {
    name: 'web_read',
    operation: 'web_read',
    readOnly: true,
    description: 'Extract a known public credential-free URL via Exa. Never send private/logged-in/signed URLs; use Safari tools for those pages.',
    inputSchema: {
      type: 'object',
      properties: {
        url: { type: 'string', minLength: 1, maxLength: 4000 },
      },
      required: ['url'],
      additionalProperties: false,
    },
  },
  {
    name: 'workspace_list',
    operation: 'workspace_list',
    readOnly: true,
    description: 'List files and subdirectories inside the bound local workspace folder for the active conversation. Fails if no workspace folder is bound.',
    inputSchema: {
      type: 'object',
      properties: {
        path: { type: 'string', maxLength: 1000 },
        depth: { type: 'integer', minimum: 1, maximum: 4 },
        limit: { type: 'integer', minimum: 1, maximum: 200 },
        includeHidden: { type: 'boolean' },
      },
      additionalProperties: false,
    },
  },
  {
    name: 'workspace_read',
    operation: 'workspace_read',
    readOnly: true,
    description: 'Read a UTF-8 file inside the bound local workspace folder (or a file staged via <attached_files> for the current chat) with optional line range.',
    inputSchema: {
      type: 'object',
      properties: {
        path: { type: 'string', minLength: 1, maxLength: 1000 },
        startLine: { type: 'integer', minimum: 1, maximum: 1000000 },
        endLine: { type: 'integer', minimum: 1, maximum: 1000000 },
        maxChars: { type: 'integer', minimum: 200, maximum: 40000 },
      },
      required: ['path'],
      additionalProperties: false,
    },
  },
  {
    name: 'workspace_search',
    operation: 'workspace_search',
    readOnly: true,
    description: 'Search text or regex matches across non-binary files inside the bound local workspace folder.',
    inputSchema: {
      type: 'object',
      properties: {
        query: { type: 'string', minLength: 1, maxLength: 500 },
        path: { type: 'string', maxLength: 1000 },
        isRegex: { type: 'boolean' },
        caseSensitive: { type: 'boolean' },
        limit: { type: 'integer', minimum: 1, maximum: 50 },
      },
      required: ['query'],
      additionalProperties: false,
    },
  },
  {
    name: 'workspace_write',
    operation: 'workspace_write',
    readOnly: false,
    description: 'Create, overwrite, or append a UTF-8 file strictly inside the bound local workspace folder. Requires Browser Control mode and a bound workspace.',
    inputSchema: {
      type: 'object',
      properties: {
        path: { type: 'string', minLength: 1, maxLength: 1000 },
        content: { type: 'string', maxLength: 524288 },
        mode: { type: 'string', enum: ['overwrite', 'create_only', 'append'] },
      },
      required: ['path', 'content'],
      additionalProperties: false,
    },
  },
  {
    name: 'workspace_edit',
    operation: 'workspace_edit',
    readOnly: false,
    description: 'Replace an exact text target in an existing file inside the bound local workspace folder. Fails on ambiguous multiple matches unless replaceAll is true.',
    inputSchema: {
      type: 'object',
      properties: {
        path: { type: 'string', minLength: 1, maxLength: 1000 },
        target: { type: 'string', minLength: 1, maxLength: 131072 },
        replacement: { type: 'string', maxLength: 131072 },
        replaceAll: { type: 'boolean' },
      },
      required: ['path', 'target', 'replacement'],
      additionalProperties: false,
    },
  },
  {
    name: 'workspace_delete',
    operation: 'workspace_delete',
    readOnly: false,
    description: 'Move a file or subdirectory inside the bound local workspace folder to macOS Trash after explicit inline user confirmation. Refuses deleting the workspace root.',
    inputSchema: {
      type: 'object',
      properties: {
        path: { type: 'string', minLength: 1, maxLength: 1000 },
        reason: { type: 'string', maxLength: 300 },
      },
      required: ['path'],
      additionalProperties: false,
    },
  },
  {
    name: 'workspace_run_command',
    operation: 'workspace_run_command',
    readOnly: false,
    description: 'Execute a bounded shell command inside the bound local workspace directory after explicit inline user confirmation.',
    inputSchema: {
      type: 'object',
      properties: {
        command: { type: 'string', minLength: 1, maxLength: 4000 },
        relativeCwd: { type: 'string', maxLength: 1000 },
        timeoutSeconds: { type: 'integer', minimum: 1, maximum: 120 },
        reason: { type: 'string', maxLength: 300 },
      },
      required: ['command'],
      additionalProperties: false,
    },
  },
];

export const SAFARI_TOOL_BY_NAME = new Map(SAFARI_TOOL_DEFS.map(t => [t.name, t]));
export const ALLOWED_SAFAPI_TOOL_NAMES = new Set(SAFARI_TOOL_DEFS.map(t => t.name));
