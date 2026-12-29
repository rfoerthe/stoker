import Foundation
import Observation
import os

enum AppLanguage: String, CaseIterable {
    case system, german = "de", english = "en"

    static let preferenceKey = "interfaceLanguage"
    static let didChange = Notification.Name("Stoker.interfaceLanguageDidChange")

    var title: String {
        switch self {
        case .system: return L("Systemstandard", "System Default")
        case .german: return "Deutsch"
        case .english: return "English"
        }
    }

    func resolved(preferred: [String]) -> AppLanguage {
        guard self == .system else { return self }
        for identifier in preferred {
            switch Locale(identifier: identifier).language.languageCode?.identifier {
            case "de": return .german
            case "en": return .english
            default: continue
            }
        }
        return .english
    }

    private static func resolve(_ choice: AppLanguage) -> AppLanguage {
        // The bundle includes both localizations. Its preference also honors a
        // language set specifically for Stoker in macOS System Settings.
        let bundle = Bundle.main
        let languages = bundle.bundleURL.pathExtension == "app"
            ? bundle.preferredLocalizations : Locale.preferredLanguages
        return choice.resolved(preferred: languages)
    }

    static func preference(in defaults: UserDefaults = .standard) -> AppLanguage {
        AppLanguage(rawValue: defaults.string(forKey: preferenceKey) ?? "") ?? .system
    }

    private static let state = LanguageState(resolve(preference()))
    static var isEnglish: Bool { state.current == .english }
    static var locale: Locale {
        Locale(identifier: state.current.rawValue + "_" + (Locale.current.region?.identifier ?? (isEnglish ? "US" : "DE")))
    }

    @MainActor static func apply(_ choice: AppLanguage) {
        let language = resolve(choice)
        guard language != state.current else { return }
        state.current = language
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}

// SwiftUI tracks language reads without recreating the editor or losing a
// draft. Background validation and file operations also read this value.
@Observable private final class LanguageState {
    @ObservationIgnored private let storage: OSAllocatedUnfairLock<AppLanguage>

    init(_ initial: AppLanguage) { storage = OSAllocatedUnfairLock(initialState: initial) }

    var current: AppLanguage {
        get {
            access(keyPath: \.current)
            return storage.withLock { $0 }
        }
        set {
            withMutation(keyPath: \.current) { storage.withLock { $0 = newValue } }
        }
    }
}

func L(_ german: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
    AppLanguage.isEnglish ? english() : german()
}
