import AppKit
import ScreenCaptureKit
import SwiftUI

// MARK: - Where the notch is

/// The camera notch on a screen, or a stand-in at the top centre of screens without one.
struct NotchGeometry {
    let screen: NSScreen
    let hasNotch: Bool
    let size: CGSize
    /// Horizontal centre of the notch, in screen coordinates.
    let centerX: CGFloat

    static func of(_ screen: NSScreen) -> NotchGeometry {
        let top = screen.safeAreaInsets.top
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let width = screen.frame.width - left.width - right.width
            return NotchGeometry(
                screen: screen, hasNotch: true,
                size: CGSize(width: width, height: top),
                centerX: screen.frame.minX + left.width + width / 2
            )
        }
        let menuBar = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        return NotchGeometry(screen: screen, hasNotch: false, size: CGSize(width: 190, height: menuBar), centerX: screen.frame.midX)
    }

    /// The built-in screen with the notch, or the main screen.
    static var home: NotchGeometry {
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        return of(screen)
    }

    /// The screen the mouse is on, so results appear where the person is looking.
    static var underMouse: NotchGeometry {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        return of(screen)
    }
}

// MARK: - Window

/// A clear window over the top centre of the screen, above the menu bar. Only the black island
/// inside it takes clicks; everywhere else clicks go through to the apps underneath.
final class NotchWindow: NSPanel {
    static let size = CGSize(width: 800, height: 860)

    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
    }

    // Don't take keyboard focus: a click on the island must leave the app underneath
    // in charge, so its highlighted text can still be read, copied and replaced. (Esc is
    // caught with event monitors, so the island doesn't need focus for it.) The one
    // exception: while the person types their own rewrite style in the island.
    var acceptsKeyboard = false
    override var canBecomeKey: Bool { acceptsKeyboard }

    // Allow sitting over the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

// MARK: - State

enum NotchActivity {
    case listening(ListeningModel)
    case subtitles(SubtitleModel)
    case conversation(ConversationModel)
}

enum NotchOverlay {
    case result(ResultModel)
    case rewrite(RewriteModel)
    case shortcuts
}

/// What the island shows right now.
enum NotchFace {
    case idle, menu, shortcuts
    case result(ResultModel)
    case rewrite(RewriteModel)
    case listening(ListeningModel, expanded: Bool)
    case subtitles(SubtitleModel, expanded: Bool)
    case conversation(ConversationModel, expanded: Bool)

    var key: String {
        switch self {
        case .idle: return "idle"
        case .menu: return "menu"
        case .shortcuts: return "shortcuts"
        case let .result(model): return "result-\(model.id)"
        case let .rewrite(model): return "rewrite-\(model.id)"
        case let .listening(_, expanded): return "listening-\(expanded)"
        case let .subtitles(_, expanded): return "subtitles-\(expanded)"
        case let .conversation(_, expanded): return "conversation-\(expanded)"
        }
    }

    var isExpanded: Bool {
        switch self {
        case .idle: return false
        case let .listening(_, expanded), let .subtitles(_, expanded), let .conversation(_, expanded): return expanded
        default: return true
        }
    }
}

/// Everything the island needs to draw itself, and the actions its buttons call.
@Observable @MainActor
final class NotchModel {
    var notchSize = CGSize(width: 190, height: 32)
    var hasNotch = true
    var screenHeight: CGFloat = 900
    var activity: NotchActivity?
    var overlay: NotchOverlay?
    var hovering = false
    var collapsed = false
    var hoveredAction: Shortcut?
    /// Size of the island as last laid out, for knowing where clicks belong.
    var islandSize: CGSize = .zero

    var onRun: (Shortcut) -> Void = { _ in }
    var onSettings: () -> Void = {}
    var onChangeLanguage: (ResultModel, String) -> Void = { _, _ in }
    var onCloseOverlay: () -> Void = {}
    var onErrorAction: (ErrorAction) -> Void = { _ in }
    var onStopListening: () -> Void = {}
    var onStopSubtitles: () -> Void = {}
    var onCloseSubtitles: () -> Void = {}
    var onStartConversation: () -> Void = {}
    var onStopConversation: () -> Void = {}
    var onCloseConversation: () -> Void = {}
    /// The language pop-up in live subtitles or a conversation (only one runs at a time).
    var onChangeLiveLanguage: (String) -> Void = { _ in }
    var onOpenChat: (ResultModel) -> Void = { _ in }
    var onAsk: (ResultModel, String) -> Void = { _, _ in }
    var onRewrite: (RewriteModel, RewriteStyle) -> Void = { _, _ in }
    var onRevertRewrite: (RewriteModel) -> Void = { _ in }
    var onReplaceRewrite: (RewriteModel) -> Void = { _ in }
    var onTypeStyle: (RewriteModel) -> Void = { _ in }

    var face: NotchFace {
        if let overlay {
            switch overlay {
            case let .result(model): return .result(model)
            case let .rewrite(model): return .rewrite(model)
            case .shortcuts: return .shortcuts
            }
        }
        switch activity {
        case nil: return hovering ? .menu : .idle
        case let .listening(model): return .listening(model, expanded: hovering)
        case let .subtitles(model): return .subtitles(model, expanded: !collapsed || hovering)
        case let .conversation(model): return .conversation(model, expanded: !collapsed || hovering)
        }
    }
}

// MARK: - Controller

/// Shows everything Lingo has to say in the notch: results, the listening state,
/// live subtitles, conversations, the shortcut list, and a menu of actions on hover.
@MainActor
final class NotchController {
    let model = NotchModel()
    private let window = NotchWindow()
    private var geometry = NotchGeometry.home
    private var tracker: Timer?
    private var hoverSince: Date?
    private var leftSince: Date?
    private var monitors: [Any] = []
    private var transient = false
    /// Off while the demo drives the island by itself.
    var tracksMouse = true

    var onAction: ((ErrorAction) -> Void)? {
        didSet { model.onErrorAction = { [weak self] action in self?.onAction?(action) } }
    }

    var isShowingShortcuts: Bool {
        if case .shortcuts = model.overlay { return true }
        return false
    }

    init() {
        let host = NSHostingView(rootView: NotchRootView(model: model))
        host.frame = NSRect(origin: .zero, size: NotchWindow.size)
        window.contentView = host
        model.onCloseOverlay = { [weak self] in self?.hideResult() }
        place(on: .home)
        window.orderFrontRegardless()

        tracker = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackMouse() }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.placeForCurrentState() }
        }
        installMonitors()
    }

    // MARK: Results and the shortcut list

    /// `transient` results close when the person clicks somewhere else.
    func showResult(_ result: ResultModel, transient: Bool) {
        self.transient = transient
        endTyping()
        presentNearPerson()
        withAnimation(Self.spring) { model.overlay = .result(result) }
    }

    func hideResult() {
        guard model.overlay != nil else { return }
        transient = false
        endTyping()
        withAnimation(Self.spring) { model.overlay = nil }
        placeForCurrentState()
    }

    // MARK: Rewrite card

    func showRewrite(_ rewrite: RewriteModel, transient: Bool) {
        self.transient = transient
        endTyping()
        presentNearPerson()
        withAnimation(Self.spring) { model.overlay = .rewrite(rewrite) }
    }

    /// A transient card closes when the person clicks in another app.
    func setTransient(_ value: Bool) {
        transient = value
    }

    var shownRewrite: RewriteModel? {
        if case let .rewrite(rewrite) = model.overlay { return rewrite }
        return nil
    }

    func isShowing(_ rewrite: RewriteModel) -> Bool { shownRewrite === rewrite }

    /// Lets the island take the keyboard, without bringing Lingo to the front.
    func beginTyping() {
        window.acceptsKeyboard = true
        window.makeKey()
    }

    /// Gives the keyboard back to the app underneath, so a paste lands there.
    func endTyping() {
        guard window.acceptsKeyboard else { return }
        window.acceptsKeyboard = false
        if window.isKeyWindow {
            // A window that leaves the screen stops being key; it comes straight back.
            window.orderOut(nil)
            window.orderFrontRegardless()
        }
    }

    func showShortcuts() {
        transient = true
        endTyping()
        presentNearPerson()
        withAnimation(Self.spring) { model.overlay = .shortcuts }
    }

    // MARK: Ongoing activities

    func showPill(_ listening: ListeningModel, onStop: @escaping () -> Void) {
        model.onStopListening = onStop
        start(.listening(listening))
    }

    func hidePill() {
        if case .listening = model.activity { end() }
    }

    func showSubtitles(_ subtitles: SubtitleModel, onStop: @escaping () -> Void, onClose: @escaping () -> Void,
                       onChangeLanguage: @escaping (String) -> Void = { _ in }) {
        model.onStopSubtitles = onStop
        model.onCloseSubtitles = onClose
        model.onChangeLiveLanguage = onChangeLanguage
        start(.subtitles(subtitles))
    }

    func hideSubtitles() {
        if case .subtitles = model.activity { end() }
    }

    func showConversation(_ conversation: ConversationModel, onStart: @escaping () -> Void, onStop: @escaping () -> Void,
                          onClose: @escaping () -> Void, onChangeLanguage: @escaping (String) -> Void = { _ in }) {
        model.onStartConversation = onStart
        model.onStopConversation = onStop
        model.onCloseConversation = onClose
        model.onChangeLiveLanguage = onChangeLanguage
        start(.conversation(conversation))
    }

    func hideConversation() {
        if case .conversation = model.activity { end() }
    }

    private func start(_ activity: NotchActivity) {
        presentNearPerson()
        withAnimation(Self.spring) {
            model.collapsed = false
            model.hovering = false
            model.activity = activity
        }
    }

    private func end() {
        withAnimation(Self.spring) {
            model.activity = nil
            model.collapsed = false
        }
        placeForCurrentState()
    }

    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.82)

    // MARK: Placement

    private func presentNearPerson() {
        if model.activity == nil && model.overlay == nil { place(on: .underMouse) }
    }

    private func placeForCurrentState() {
        if model.activity == nil && model.overlay == nil {
            place(on: .home)
        } else {
            place(on: .of(geometry.screen))
        }
    }

    private func place(on geometry: NotchGeometry) {
        self.geometry = geometry
        model.notchSize = geometry.size
        model.hasNotch = geometry.hasNotch
        model.screenHeight = geometry.screen.frame.height
        let size = NotchWindow.size
        let frame = NSRect(
            x: geometry.centerX - size.width / 2,
            y: geometry.screen.frame.maxY - size.height,
            width: size.width, height: size.height
        )
        if window.frame != frame { window.setFrame(frame, display: true) }
    }

    /// The island's outline in screen coordinates.
    private var islandRect: NSRect {
        let size = model.islandSize
        return NSRect(
            x: geometry.centerX - size.width / 2,
            y: geometry.screen.frame.maxY - size.height,
            width: size.width, height: size.height
        )
    }

    // MARK: Mouse

    /// Set by the hover self-test instead of the real pointer.
    private var testMouse: NSPoint?

    /// On a screen with no notch, how close to the top edge the pointer must be to open the menu.
    /// With another screen above, the edge is not a wall the pointer stops at, so it gets more room.
    private var edgeDepth: CGFloat {
        let above = NSPoint(x: geometry.centerX, y: geometry.screen.frame.maxY + 1)
        return NSScreen.screens.contains { $0.frame.contains(above) } ? 12 : 4
    }

    private func trackMouse() {
        let mouse = testMouse ?? NSEvent.mouseLocation
        let island = islandRect
        // Clicks belong to the island only where it is drawn.
        let overIsland = island.insetBy(dx: -2, dy: -2).contains(mouse) && model.face.key != "idle"
        if window.ignoresMouseEvents == overIsland { window.ignoresMouseEvents = !overIsland }

        guard tracksMouse else { return }
        let top = geometry.screen.frame.maxY
        let notch = NSRect(
            x: geometry.centerX - geometry.size.width / 2 - 8, y: top - geometry.size.height - 2,
            width: geometry.size.width + 16, height: geometry.size.height + 4
        )
        if !model.hovering {
            // A screen with no notch shows nothing while idle, so there is nothing to aim at
            // and the whole menu bar must not count. The pointer has to be pushed against
            // the top edge and rest there, with no button held (not while dragging a window).
            let hiddenStandIn = !geometry.hasNotch && model.face.key == "idle"
            let wantsOpen: Bool
            if hiddenStandIn {
                let edge = NSRect(
                    x: geometry.centerX - geometry.size.width / 2, y: top - edgeDepth,
                    width: geometry.size.width, height: edgeDepth + 2
                )
                wantsOpen = edge.contains(mouse) && (testMouse != nil || NSEvent.pressedMouseButtons == 0)
            } else {
                wantsOpen = notch.contains(mouse) || (model.face.isExpanded == false && island.contains(mouse))
            }
            if wantsOpen {
                hoverSince = hoverSince ?? Date()
                if Date().timeIntervalSince(hoverSince!) > (hiddenStandIn ? 0.3 : 0.15) {
                    withAnimation(Self.spring) { model.hovering = true }
                    hoverSince = nil
                }
            } else {
                hoverSince = nil
            }
        } else {
            if island.insetBy(dx: -14, dy: -14).contains(mouse) || notch.contains(mouse) {
                leftSince = nil
            } else {
                leftSince = leftSince ?? Date()
                if Date().timeIntervalSince(leftSince!) > 0.35 {
                    withAnimation(Self.spring) {
                        model.hovering = false
                        model.hoveredAction = nil
                    }
                    leftSince = nil
                }
            }
        }
    }

    private func installMonitors() {
        // Esc closes a result or the shortcut list. Watching keys in other apps needs
        // the Accessibility permission, which Lingo already asks for.
        if let esc = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard event.keyCode == 53 else { return }
            Task { @MainActor in self?.hideResult() }
        }) {
            monitors.append(esc)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard event.keyCode == 53 else { return event }
            self?.hideResult()
            return nil
        }) {
            monitors.append(local)
        }
        // A click in another app closes a transient result.
        if let click = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            Task { @MainActor in
                guard let self, self.transient else { return }
                self.hideResult()
            }
        }) {
            monitors.append(click)
        }
    }

    // MARK: Hover self-test (Lingo --hover-test <file>)

    /// Moves a pretend pointer: into the notch, down onto the buttons, then away,
    /// and writes down what the island did at each step.
    func runHoverTest() async -> String {
        let top = geometry.screen.frame.maxY
        let x = geometry.centerX
        var report = "screen \(geometry.screen.frame) notch \(geometry.size) centerX \(x)\n"
        var steps: [(String, NSPoint)] = []
        if !geometry.hasNotch {
            // No notch to aim at: the menu bar itself must not open the menu, only the top edge.
            steps.append(("in the menu bar, not at the edge", NSPoint(x: x, y: top - 10)))
        }
        steps += [
            (geometry.hasNotch ? "in the notch" : "at the top edge", NSPoint(x: x, y: geometry.hasNotch ? top - 10 : top - 1)),
            ("just below the notch", NSPoint(x: x, y: top - 60)),
            ("on the first button", NSPoint(x: x - 200, y: top - 120)),
            ("on the last button", NSPoint(x: x + 200, y: top - 120)),
            ("far away", NSPoint(x: x, y: top - 500)),
        ]
        for (name, point) in steps {
            testMouse = point
            try? await Task.sleep(nanoseconds: 900_000_000)
            report += "\(name) \(point): face=\(model.face.key) hovering=\(model.hovering) island=\(model.islandSize) rect=\(islandRect) clicks=\(!window.ignoresMouseEvents)\n"
            if name == "on the first button" {
                // Click it, without running the real action, and see whether the island took keyboard focus.
                let realRun = model.onRun
                var ran: Shortcut?
                model.onRun = { ran = $0 }
                let local = window.convertPoint(fromScreen: point)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(
                        with: type, location: local, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
                    ) {
                        window.sendEvent(event)
                    }
                    try? await Task.sleep(nanoseconds: 60_000_000)
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
                model.onRun = realRun
                report += "clicked: ran=\(ran.map { "\($0)" } ?? "nothing") islandTookKeyboard=\(window.isKeyWindow) linActive=\(NSApp.isActive)\n"
            }
        }
        testMouse = nil
        return report
    }

    // MARK: Snapshot (for checking the design)

    /// Saves a picture of the island only (not the rest of the screen).
    func snapshot(to url: URL) async {
        await WindowPicture.save(window, to: url)
    }
}

/// Saves a picture of one of Lingo's windows (for checking the design).
@MainActor
enum WindowPicture {
    static func save(_ window: NSWindow, to url: URL) async {
        // Without screen recording, draw the window's own views instead (no shadow or blur behind it).
        guard CGPreflightScreenCaptureAccess() else {
            guard let view = window.contentView?.superview ?? window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            return
        }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let scWindow = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else { return }
            let filter = SCContentFilter(desktopIndependentWindow: scWindow)
            let config = SCStreamConfiguration()
            let scale = window.backingScaleFactor
            config.width = Int(window.frame.width * scale)
            config.height = Int(window.frame.height * scale)
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let rep = NSBitmapImageRep(cgImage: image)
            try rep.representation(using: .png, properties: [:])?.write(to: url)
        } catch {
            NSLog("Lingo snapshot failed: \(error.localizedDescription)")
        }
    }
}

// MARK: - Shape

/// The notch outline: concave "ears" where it meets the top of the screen, rounded bottom corners.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set {
            topRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let top = min(topRadius, rect.width / 4)
        let bottom = min(bottomRadius, (rect.height - top) / 2, (rect.width - 2 * top) / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + top, y: rect.minY + top), control: CGPoint(x: rect.minX + top, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.maxY - bottom))
        path.addQuadCurve(to: CGPoint(x: rect.minX + top + bottom, y: rect.maxY), control: CGPoint(x: rect.minX + top, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - top - bottom, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - top, y: rect.maxY - bottom), control: CGPoint(x: rect.maxX - top, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + top))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - top, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
