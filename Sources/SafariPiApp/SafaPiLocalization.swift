import Foundation
import SafariPiCore
import SwiftUI

enum L10n {
    static func resolved(defaults: UserDefaults = .standard) -> ResolvedAppLanguage {
        AppLanguage.from(raw: defaults.string(forKey: AppLanguage.defaultsKey)).resolved()
    }

    static func t(_ zh: String, _ en: String, _ lang: ResolvedAppLanguage) -> String {
        lang == .en ? en : zh
    }

    static func t(_ zh: String, _ en: String, defaults: UserDefaults = .standard) -> String {
        resolved(defaults: defaults) == .en ? en : zh
    }
}
