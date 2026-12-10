import AVFoundation
import AppKit
import ApplicationServices
import CoreGraphics
import Security

// MARK: - Settings stored in UserDefaults

enum Preferences {
    static let defaultModel = "claude-opus-5-5"

    static var targetLanguage: String {
        let value = UserDefaults.standard.string(forKey: "targetLanguage")?.trimmingCharacters(in: .whitespaces) ?? ""
        return value.isEmpty ? "English" : value
    }

    static let defaultLiveModel = "claude-haiku-5-5"

    static var targetIsEnglish: Bool { targetLanguage.lowercased().hasPrefix("english") }

    static var conversationMode: ConversationMode {
        get { ConversationMode(rawValue: UserDefaults.standard.string(forKey: "conversationMode") ?? "") ?? .meeting }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "conversationMode") }
    }

    /// Model for live subtitles: speed matters more than polish there.
    static var liveModel: String {
        UserDefaults.standard.string(forKey: "liveModel") ?? defaultLiveModel
    }

    static var claudeModel: String {
        UserDefaults.standard.string(forKey: "claudeModel") ?? defaultModel
    }

    /// When on (the default), a rewrite or proofread replaces the highlighted text in the app it's in.
    static var replaceSelection: Bool {
        UserDefaults.standard.object(forKey: "replaceSelection") as? Bool ?? true
    }

    /// When on, "listen" records all sound on the Mac instead of only the app in front.
    static var listenToAllSound: Bool {
        UserDefaults.standard.bool(forKey: "listenToAllSound")
    }
}

// MARK: - API keys in the Mac Keychain

enum Keychain {
    private static let service = "app.terjemah.mac"
    static let claudeAccount = "claude-api-key"
    static let elevenLabsAccount = "elevenlabs-api-key"

    static var claudeKey: String? {
        guard let key = get(claudeAccount), !key.isEmpty else { return nil }
        return key
    }

    static var elevenLabsKey: String? {
        guard let key = get(elevenLabsAccount), !key.isEmpty else { return nil }
        return key
    }

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String?, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty, let data = value.data(using: .utf8) else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

// MARK: - macOS permissions

enum Permissions {
    enum Pane: String {
        case accessibility = "Privacy_Accessibility"
        case screenRecording = "Privacy_ScreenCapture"
        case microphone = "Privacy_Microphone"
    }

    static var hasMicrophone: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    /// Asks for the microphone if macOS hasn't asked yet. Returns true if allowed.
    static func requestMicrophone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    static func promptAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        // The sandboxed (TestFlight) build can't read other apps directly, so it copies the
        // selection with Cmd+C; this asks for the same Accessibility switch to allow that.
        _ = CGRequestPostEventAccess()
    }

    static var hasScreenRecording: Bool { CGPreflightScreenCaptureAccess() }

    static func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
    }

    static func open(_ pane: Pane) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") {
            NSWorkspace.shared.open(url)
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
