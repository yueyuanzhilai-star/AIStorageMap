import Foundation

public enum L10n {
    /// macOS chooses the localization from the app's bundled language resources.
    /// The English source text is a readable fallback when no resource is present.
    public static func text(_ key: String, _ arguments: CVarArg...) -> String {
        let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
        guard !arguments.isEmpty else { return format }
        return String(format: format, locale: Locale.current, arguments: arguments)
    }
}
