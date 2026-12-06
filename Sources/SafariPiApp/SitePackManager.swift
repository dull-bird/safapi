import AppKit
import Foundation
import SafariPiCore

@MainActor
final class SitePackManager: ObservableObject {
    static let disabledIDsDefaultsKey = "SafaPi.disabledSitePacks"

    @Published private(set) var registry: SitePackRegistry

    var packs: [SitePack] { registry.packs }
    var loadErrors: [SitePackLoadError] { registry.loadErrors }
    let userDirectoryURL: URL
    let builtInDirectoryURL: URL?
    private let defaults: UserDefaults

    init(
        defaults: UserDefaults = .standard,
        builtInDirectoryURL: URL? = SitePackManager.resolveBuiltInDirectory(),
        userDirectoryURL: URL = SitePackManager.defaultUserDirectory()
    ) {
        self.defaults = defaults
        self.builtInDirectoryURL = builtInDirectoryURL
        self.userDirectoryURL = userDirectoryURL
        let disabled = Set(defaults.stringArray(forKey: Self.disabledIDsDefaultsKey) ?? [])
        self.registry = SitePackRegistry.load(
            builtInDirectory: builtInDirectoryURL,
            userDirectory: userDirectoryURL,
            disabledPackIDs: disabled
        )
    }

    static func resolveBuiltInDirectory(bundle: Bundle = .main, fileManager: FileManager = .default) -> URL? {
        if let bundled = bundle.resourceURL?.appendingPathComponent("SitePacks", isDirectory: true),
           fileManager.fileExists(atPath: bundled.path) {
            return bundled
        }
        let cwd = URL(fileURLWithPath: fileManager.currentDirectoryPath).appendingPathComponent("Resources/SitePacks", isDirectory: true)
        if fileManager.fileExists(atPath: cwd.path) {
            return cwd
        }
        return nil
    }

    static func defaultUserDirectory(fileManager: FileManager = .default) -> URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SafariPi/SitePacks", isDirectory: true)
    }

    func reload() {
        let disabled = Set(defaults.stringArray(forKey: Self.disabledIDsDefaultsKey) ?? [])
        registry = SitePackRegistry.load(
            builtInDirectory: builtInDirectoryURL,
            userDirectory: userDirectoryURL,
            disabledPackIDs: disabled
        )
    }

    func isEnabled(_ id: String) -> Bool {
        registry.isEnabled(id)
    }

    func setEnabled(_ enabled: Bool, for id: String) {
        var disabled = registry.disabledPackIDs
        if enabled {
            disabled.remove(id)
        } else {
            disabled.insert(id)
        }
        defaults.set(Array(disabled).sorted(), forKey: Self.disabledIDsDefaultsKey)
        registry.disabledPackIDs = disabled
    }

    func matchedPack(
        for url: String,
        title: String = "",
        pageKind: String = "web",
        hasVideo: Bool = false
    ) -> SitePack? {
        registry.match(url: url, title: title, pageKind: pageKind, hasVideo: hasVideo)
    }

    func openUserDirectory() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: userDirectoryURL.path) {
            try? fm.createDirectory(at: userDirectoryURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let sampleURL = userDirectoryURL.appendingPathComponent("sample-pack.json.example")
        let readmeURL = userDirectoryURL.appendingPathComponent("README.txt")
        if !fm.fileExists(atPath: sampleURL.path) {
            let sample = """
            {
              "schemaVersion": 1,
              "id": "example-blog-pack",
              "version": "1.0.0",
              "name": { "zh": "示例博客伴读", "en": "Example Blog Pack" },
              "description": { "zh": "将此文件重命名为 .json 后在设置中点重新加载即可生效。", "en": "Rename to .json and click Reload in SafaPi Settings." },
              "author": "community",
              "priority": 60,
              "match": {
                "hosts": ["example.com"]
              },
              "proactive": {
                "enabled": true,
                "introGuidance": {
                  "zh": "直说文章的核心论点与最值得注意的限制。",
                  "en": "State the core thesis and key caveats directly."
                }
              },
              "extract": {
                "excludeSelectors": [".newsletter-box", "footer"],
                "fields": {
                  "author": ".author-name"
                }
              },
              "quickActions": [
                {
                  "id": "tldr",
                  "label": { "zh": "一句讲透", "en": "Core Insight" },
                  "icon": "lightbulb",
                  "prompt": {
                    "zh": "用大白话讲清这篇文章的核心观点与背后因果。",
                    "en": "Explain the core takeaway and reasoning plainly."
                  }
                }
              ]
            }
            """
            try? Data(sample.utf8).write(to: sampleURL)
        }
        if !fm.fileExists(atPath: readmeURL.path) {
            let note = """
            SafaPi Site Packs Directory
            Put declarative .json pack files (or <folder>/manifest.json) here and click Reload in Settings.
            """
            try? Data(note.utf8).write(to: readmeURL)
        }
        NSWorkspace.shared.open(userDirectoryURL)
    }
}
