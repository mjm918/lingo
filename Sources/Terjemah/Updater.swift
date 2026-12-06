import AppKit
import Observation
import Security

/// Keeps Lingo up to date from its GitHub releases.
/// Checks at launch and every six hours. A newer release is downloaded and installed only if it is
/// signed exactly like the running copy. It is swapped in while Lingo is idle, then Lingo reopens.
@Observable @MainActor
final class Updater {
    static let shared = Updater()

    struct Release: Equatable {
        let version: String
        let download: URL
        let page: URL
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case downloading(Release)
        /// Downloaded and checked; waits until Lingo is idle.
        case ready(Release)
        case installing(Release)
        case failed(String)
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    var state: State = .idle
    /// True while Lingo is in use, so an automatic install waits.
    var isBusy: () -> Bool = { false }

    static let releasesPage = URL(string: "https://github.com/mjm918/lingo/releases/latest")!
    /// LINGO_UPDATE_FEED points the self-tests at a local release description.
    static let feed = URL(string: ProcessInfo.processInfo.environment["LINGO_UPDATE_FEED"]
        ?? "https://api.github.com/repos/mjm918/lingo/releases/latest")!
    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
    static var isAutomatic: Bool { UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true }

    private var timer: Timer?
    private var downloaded: URL?
    private var waitForIdle: Task<Void, Never>?

    /// First check shortly after launch, then every six hours.
    func start() {
        // Leftovers from an earlier update: the downloaded zip.
        let temp = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? [] where name.hasPrefix("lingo-update-") {
            try? FileManager.default.removeItem(at: temp.appendingPathComponent(name))
        }
        Task {
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            await check(userInitiated: false)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in
            Task { @MainActor in await Updater.shared.check(userInitiated: false) }
        }
    }

    /// Looks for a newer release. With automatic updates on, also downloads and installs it.
    func check(userInitiated: Bool) async {
        switch state {
        case .checking, .downloading, .ready, .installing: return
        default: break
        }
        guard userInitiated || Self.isAutomatic else { return }
        state = .checking
        do {
            let release = try await Self.latest()
            guard Self.isNewer(release.version, than: Self.currentVersion) else {
                state = .upToDate
                return
            }
            state = .available(release)
            if Self.isAutomatic { await prepare(release, installWhenIdle: true) }
        } catch {
            state = .failed("Couldn't check for updates. \(error.localizedDescription)")
        }
    }

    /// The button in Settings: install what's waiting now, even if Lingo is in use.
    func installNow() async {
        if case .idle = state { await check(userInitiated: true) }
        if case .upToDate = state { await check(userInitiated: true) }
        if case .failed = state { await check(userInitiated: true) }
        if case let .available(release) = state { await prepare(release, installWhenIdle: false) }
        if case let .ready(release) = state, let app = downloaded { install(release, from: app) }
    }

    /// Downloads and checks a release. Then installs it when Lingo is idle, or waits for installNow.
    func prepare(_ release: Release, installWhenIdle: Bool) async {
        state = .downloading(release)
        do {
            let app = try await Self.download(release)
            downloaded = app
            state = .ready(release)
            if installWhenIdle { installOnceIdle(release, from: app) }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func installOnceIdle(_ release: Release, from app: URL) {
        waitForIdle?.cancel()
        waitForIdle = Task { [weak self] in
            while let self, !Task.isCancelled {
                if !self.isBusy() {
                    self.install(release, from: app)
                    return
                }
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    /// Hands over to a small shell script that waits for Lingo to quit, swaps the app, and opens it.
    private func install(_ release: Release, from newApp: URL) {
        let target = Bundle.main.bundleURL
        let folder = target.deletingLastPathComponent()
        guard !target.path.contains("/AppTranslocation/"), FileManager.default.isWritableFile(atPath: folder.path) else {
            state = .failed("Lingo can't replace itself in \(folder.path). Download version \(release.version) from GitHub instead.")
            return
        }
        let script = """
        while kill -0 "$LINGO_PID" 2>/dev/null; do sleep 0.2; done
        OLD="$LINGO_TARGET.old-$$"
        if mv "$LINGO_TARGET" "$OLD"; then
          if mv "$LINGO_NEW" "$LINGO_TARGET"; then rm -rf "$OLD"; else mv "$OLD" "$LINGO_TARGET"; fi
        fi
        open "$LINGO_TARGET"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.environment = [
            "LINGO_PID": "\(getpid())", "LINGO_TARGET": target.path, "LINGO_NEW": newApp.path, "PATH": "/usr/bin:/bin",
        ]
        do {
            try process.run()
        } catch {
            state = .failed("Couldn't start the update: \(error.localizedDescription)")
            return
        }
        state = .installing(release)
        NSApp.terminate(nil)
    }

    // MARK: - GitHub

    /// The newest published release and its zip.
    nonisolated static func latest() async throws -> Release {
        var request = URLRequest(url: feed)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Lingo-Updater", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw Failure("GitHub answered with error \(http.statusCode).")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let assets = json["assets"] as? [[String: Any]],
              let zip = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".zip") == true }),
              let link = (zip["browser_download_url"] as? String).flatMap(URL.init(string:)) else {
            throw Failure("The newest release has no download.")
        }
        let page = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesPage
        return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, download: link, page: page)
    }

    /// Downloads and unzips a release, and checks it is the right app, version and signature.
    nonisolated static func download(_ release: Release) async throws -> URL {
        let (file, response) = try await URLSession.shared.download(from: release.download)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw Failure("The download failed with error \(http.statusCode).")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lingo-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = folder.appendingPathComponent("Lingo.zip")
        try FileManager.default.moveItem(at: file, to: zip)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, folder.path]
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            ditto.terminationHandler = { _ in done.resume() }
            do { try ditto.run() } catch { done.resume(throwing: error) }
        }
        let app = folder.appendingPathComponent("Lingo.app")
        let info = Bundle(url: app)?.infoDictionary
        guard ditto.terminationStatus == 0, info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier else {
            throw Failure("The download didn't contain Lingo.")
        }
        guard info?["CFBundleShortVersionString"] as? String == release.version else {
            throw Failure("The download isn't version \(release.version).")
        }
        try verifySignature(of: app)
        return app
    }

    /// The new copy must meet this copy's designated requirement: same app ID, same certificate.
    /// So only Lingo's own releases install, and macOS keeps Lingo's permissions.
    nonisolated static func verifySignature(of app: URL) throws {
        var me: SecCode?
        var mine: SecStaticCode?
        var requirement: SecRequirement?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine,
              SecCodeCopyDesignatedRequirement(mine, [], &requirement) == errSecSuccess, let requirement else {
            throw Failure("Couldn't read this copy's signature.")
        }
        var new: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &new) == errSecSuccess, let new,
              SecStaticCodeCheckValidity(new, flags, requirement) == errSecSuccess else {
            throw Failure("The download isn't signed like this copy of Lingo, so it wasn't installed. Download it from GitHub instead.")
        }
    }

    /// "0.3.10" is newer than "0.3.9".
    nonisolated static func isNewer(_ version: String, than current: String) -> Bool {
        let new = version.split(separator: ".").map { Int($0) ?? 0 }
        let old = current.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0 ..< max(new.count, old.count) {
            let a = index < new.count ? new[index] : 0
            let b = index < old.count ? old[index] : 0
            if a != b { return a > b }
        }
        return false
    }
}
