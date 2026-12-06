# SafaPi Declarative Site Packs

Site Packs let contributors adapt any website for SafaPi without editing Swift code, rebuilding the app, or executing arbitrary JavaScript.

## Locations

- Built-in packs: `Resources/SitePacks/*.json` (bundled into `SafaPi.app/Contents/Resources/SitePacks/`)
- User / community packs (hot-reloaded via Settings): `~/Library/Application Support/SafariPi/SitePacks/`
  - Supports either `<id>.json` or `<pack-folder>/manifest.json`.
  - A user pack sharing the same `id` overrides the built-in pack cleanly.

## Manifest Schema (`schemaVersion: 1`)

```json
{
  "schemaVersion": 1,
  "id": "my-site-pack",
  "version": "1.0.0",
  "name": { "zh": "站点中文名", "en": "English Name" },
  "description": { "zh": "一句话说明", "en": "Short description" },
  "author": "your-handle",
  "priority": 60,
  "category": "general",
  "match": {
    "hosts": ["example.com"],
    "hostPrefixes": ["docs."],
    "pathPatterns": ["^/items/[^/]+"],
    "excludePathPatterns": ["^/search(?:/|$)"],
    "pageKinds": ["pdf"],
    "requiresVideo": false
  },
  "proactive": {
    "enabled": true,
    "introGuidance": { "zh": "...", "en": "..." },
    "highlightGuidance": { "zh": "...", "en": "..." },
    "chatGuidance": { "zh": "...", "en": "..." },
    "a2uiGuidance": { "zh": "...", "en": "..." }
  },
  "extract": {
    "rootSelector": "main article",
    "excludeSelectors": [".ads", ".recommended"],
    "fields": {
      "price": "[data-testid='price']"
    }
  },
  "quickActions": [
    {
      "id": "ask-key",
      "label": { "zh": "提炼要点", "en": "Key Takeaways" },
      "icon": "sparkles",
      "requiresClarification": false,
      "prompt": { "zh": "...", "en": "..." },
      "a2uiSurface": {
        "action": "render",
        "surfaceId": "starter_card",
        "title": "Starter Card",
        "root": "root",
        "components": [
          { "id": "root", "component": "Column", "children": ["txt"] },
          { "id": "txt", "component": "Text", "text": "Ready" }
        ]
      }
    }
  ]
}
```

## Security Invariants

1. No arbitrary JS, HTML, or CSS execution: `match.hosts` rejects wildcards (`*`), `localhost`, `.local`, and IPs.
2. `extract` uses read-only CSS selectors bounded to 200 chars, never reading inputs, textareas, password fields, or `contenteditable` elements.
3. Embedded `a2uiSurface` cards are validated at load time against SafaPi's declarative SwiftUI component catalog (`Column`, `Row`, `Card`, `Tabs`, `List`, `Divider`, `Text`, `Badge`, `Button`, `TextField`, `CheckBox`, `ChoicePicker`, `Slider`) and `SafariBrowserPolicy.publicWebURL`.
4. Privacy gates (`CompanionPrivacy` exclusions, login/sensitive host protections, and automatic-read toggles) always take precedence over Site Packs.
