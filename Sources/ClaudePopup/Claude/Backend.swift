import Foundation

/// Which local CLI answers popup requests. Stored in UserDefaults under `backend`.
enum Backend: String, CaseIterable {
    case claude
    case antigravity

    static let defaultsKey = "backend"

    static var current: Backend {
        get { Backend(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .claude }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }

    /// Name shown in the popup and the menu.
    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        }
    }

    var menuTitle: String {
        switch self {
        case .claude: return "Claude Code"
        case .antigravity: return "Antigravity (Gemini)"
        }
    }
}
