import AppKit
import SwiftUI

@main
struct MiniTodoApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let controller = WindowController()
        app.setActivationPolicy(.regular)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}

// 两个独立的窗口。收起时清单完全隐藏，只有桌宠会接收鼠标事件。
@MainActor
final class GlassWindow: NSWindow {
    var isBubble = false
    weak var transitionLayer: CALayer?
    var onBubbleClick: (() -> Void)?
    var onHeaderDoubleClick: (() -> Void)?
    var onDragEnd: (() -> Void)?
    private var start: (mouse: NSPoint, origin: NSPoint)?
    private var dragged = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { !isBubble }

    override func sendEvent(_ event: NSEvent) {
        let p = event.locationInWindow
        if event.type == .leftMouseDown &&
            (isBubble || (p.y > frame.height - 49 && p.x > 54 && p.x < frame.width - 54)) {
            // 使用事件发生时的屏幕坐标，避免快速拖动时两次读取到相同的当前指针位置。
            start = (convertPoint(toScreen: p), frame.origin)
            dragged = false
            return
        }
        if let start, event.type == .leftMouseDragged {
            let mouse = convertPoint(toScreen: p)
            let dx = mouse.x - start.mouse.x, dy = mouse.y - start.mouse.y
            if dragged || hypot(dx, dy) > 3 {
                dragged = true
                setFrameOrigin(NSPoint(x: start.origin.x + dx, y: start.origin.y + dy))
            }
            return
        }
        if start != nil && event.type == .leftMouseUp {
            start = nil
            if dragged { onDragEnd?() }
            else if isBubble { onBubbleClick?() }
            else if event.clickCount == 2 { onHeaderDoubleClick?() }
            return
        }
        super.sendEvent(event)
    }
}

enum WindowGeometry {
    static func board(in screen: NSRect) -> NSSize {
        NSSize(width: min(394, screen.width - 16), height: min(538, screen.height - 16))
    }

    // 使用右上角作锚点，防止靠屏幕边缘展开时超出可见区域。
    static func frame(topRight anchor: NSPoint, size: NSSize, screen: NSRect) -> NSRect {
        let bounds = screen.insetBy(dx: 8, dy: 8)
        let x = max(bounds.minX, min(anchor.x, bounds.maxX) - size.width)
        let y = max(bounds.minY, min(anchor.y, bounds.maxY) - size.height)
        return NSRect(origin: NSPoint(x: x.rounded(), y: y.rounded()), size: size)
    }
}

@MainActor
final class WindowController: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    private var board: GlassWindow?
    private var bubble: GlassWindow?
    private var clock: FlipClockWindow?
    @Published private(set) var clockFullScreen = false
    @Published private(set) var collapsed = false
    @Published var petSize = PetSize(rawValue: UserDefaults.standard.integer(forKey: "petSize")) ?? .medium {
        didSet {
            defaults.set(petSize.rawValue, forKey: "petSize")
            if collapsed { reposition(on: bubble?.screen) }
        }
    }
    private var transitioning = false
    private var anchor = NSPoint.zero
    private var defaults: UserDefaults { .standard }
    @Published var pinned = UserDefaults.standard.object(forKey: "glassPinned") as? Bool ?? true {
        didSet {
            board?.level = pinned ? .floating : .normal
            if !clockFullScreen { clock?.level = pinned ? .floating : .normal }
            defaults.set(pinned, forKey: "glassPinned")
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 调试版和独立版共用应用标识，Dock 图标以本次启动的应用包为准。
        if let file = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
           let url = Bundle.main.url(forResource: file, withExtension: nil),
           let icon = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = icon
        }
        installMenu()
        do {
            let model = try TodoViewModel(directory: TodoDatabase.folder)
            configure(model)
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法打开本地清单"
            alert.informativeText = "请检查 \(TodoDatabase.folder.path) 中的存档。旧版文件会保留。\n\(error.localizedDescription)"
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    func configure(_ model: TodoViewModel) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        anchor = NSPoint(x: visible.maxX - 18, y: visible.maxY - 18)
        if let saved = defaults.string(forKey: "glassAnchor") {
            let point = NSPointFromString(saved)
            if NSScreen.screens.contains(where: { $0.frame.contains(point) }) { anchor = point }
        }
        board = makeWindow(view: Board(model: model, controller: self),
                           size: WindowGeometry.board(in: visible), small: false)
        board?.onHeaderDoubleClick = { [weak self] in self?.collapse() }
        bubble = makeWindow(view: DesktopPet(model: model, controller: self), size: petSize.windowSize, small: true)
        bubble?.onBubbleClick = { [weak self] in self?.expand() }
        show(small: false)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeWindow<Content: View>(view: Content, size: NSSize, small: Bool) -> GlassWindow {
        let bounds = NSRect(origin: .zero, size: size)
        let win = GlassWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        win.title = "MiniTodo"
        win.isBubble = small
        win.isReleasedWhenClosed = false
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = !small
        win.acceptsMouseMovedEvents = small
        win.animationBehavior = .none
        win.level = small || pinned ? .floating : .normal
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let surface = NSView(frame: bounds)
        surface.wantsLayer = true
        if !small {
            surface.layer?.cornerRadius = 25
            surface.layer?.cornerCurve = .continuous
            surface.layer?.masksToBounds = true
        }
        let content = NSHostingView(rootView: view.preferredColorScheme(.light))
        content.sizingOptions = []
        content.wantsLayer = true
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        surface.addSubview(content)
        win.contentView = surface
        win.transitionLayer = content.layer
        win.onDragEnd = { [weak self, weak win] in
            guard let self, let win else { return }
            self.anchor = NSPoint(x: win.frame.maxX, y: win.frame.maxY)
            self.reposition(on: win.screen)
            self.anchor = NSPoint(x: win.frame.maxX, y: win.frame.maxY)
            self.defaults.set(NSStringFromPoint(self.anchor), forKey: "glassAnchor")
        }
        return win
    }

    private func reposition(on chosen: NSScreen? = nil) {
        guard let screen = chosen ?? NSScreen.screens.first(where: { $0.frame.contains(anchor) }) ?? NSScreen.main else { return }
        let bounds = screen.visibleFrame
        let size = collapsed ? petSize.windowSize : WindowGeometry.board(in: bounds)
        let frame = WindowGeometry.frame(topRight: anchor, size: size, screen: bounds)
        (collapsed ? bubble : board)?.setFrame(frame, display: true)
    }

    private func show(small: Bool) {
        collapsed = small
        guard !clockFullScreen, !transitioning, let board, let bubble else { return }
        reposition()
        let next = small ? bubble : board
        let previous = small ? board : bubble
        if previous.isVisible, let card = board.transitionLayer, let dot = bubble.transitionLayer {
            transitioning = true
            board.ignoresMouseEvents = true
            board.hasShadow = false
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                previous.orderOut(nil)
                card.removeAnimation(forKey: "shrink")
                card.removeAnimation(forKey: "fade")
                dot.removeAnimation(forKey: "fade")
                board.hasShadow = true
                board.ignoresMouseEvents = false
                next.invalidateShadow()
                guard let self else { return }
                self.transitioning = false
                // 快速连续按 ⌘M 时，完成当前动效后再切换到最后请求的状态。
                if self.collapsed != small { self.show(small: self.collapsed) }
            }

            animateTransition(toBubble: small, card: card, dot: dot,
                              boardFrame: board.frame, bubbleFrame: bubble.frame)
            CATransaction.commit()
        } else {
            previous.orderOut(nil)
        }
        if small { next.orderFrontRegardless() }
        else { next.makeKeyAndOrderFront(nil) }
        next.invalidateShadow()
    }

    private func animateTransition(toBubble small: Bool, card: CALayer, dot: CALayer,
                                   boardFrame: CGRect, bubbleFrame: CGRect) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        CATransaction.setAnimationDuration(reduceMotion ? 0.14 : (small ? 0.28 : 0.30))

        // 只缩放内容图层，避免窗口变小时文字重新排版。靠近屏幕边缘时以桌宠实际位置为准。
        if !reduceMotion {
            let scale = min(bubbleFrame.width / boardFrame.width, bubbleFrame.height / boardFrame.height)
            let target = CGAffineTransform(
                a: scale, b: 0, c: 0, d: scale,
                tx: bubbleFrame.midX - boardFrame.minX - boardFrame.width * scale / 2,
                ty: bubbleFrame.midY - boardFrame.minY - boardFrame.height * scale / 2)
            let compact = CATransform3DMakeAffineTransform(target)
            let shrink = CABasicAnimation(keyPath: "transform")
            shrink.fromValue = small ? CATransform3DIdentity : compact
            shrink.toValue = small ? compact : CATransform3DIdentity
            shrink.timingFunction = small ? CAMediaTimingFunction(controlPoints: 0.42, 0, 0.36, 1)
                                          : CAMediaTimingFunction(controlPoints: 0.20, 0.76, 0.26, 1)
            shrink.fillMode = .both
            shrink.isRemovedOnCompletion = false
            card.add(shrink, forKey: "shrink")
        }

        // 清单接近桌宠大小时再交叉淡化。
        for (layer, appearing) in [(card, !small), (dot, small)] {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = appearing ? [0, 0, 1, 1] : [1, 1, 0, 0]
            fade.keyTimes = reduceMotion ? [0, 0.05, 0.95, 1] : (small ? [0, 0.52, 0.94, 1] : [0, 0.01, 0.30, 1])
            fade.fillMode = .both
            fade.isRemovedOnCompletion = false
            layer.add(fade, forKey: "fade")
        }
    }

    func showCountdown(for item: TodoItem, model: TodoViewModel) {
        guard item.countdownStartedAt != nil else { return }
        let frame = clock?.isVisible == true ? clock?.frame : nil
        clock?.close()
        let window = FlipClockWindow(item: item, model: model, controller: self)
        clock = window
        window.delegate = self
        window.level = pinned ? .floating : .normal
        if let screen = board?.screen ?? NSScreen.main {
            let bounds = screen.visibleFrame
            let center = frame ?? bounds
            let size = NSSize(width: min(window.frame.width, bounds.width - 16),
                              height: min(window.frame.height, bounds.height - 16))
            let anchor = NSPoint(x: center.midX + size.width / 2, y: center.midY + size.height / 2)
            window.setFrame(WindowGeometry.frame(topRight: anchor, size: size, screen: bounds),
                            display: false)
        }
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let clock, !clockFullScreen else { return }
        defaults.set(NSStringFromSize(clock.frame.size), forKey: clock.sizeKey)
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        // 清单和桌宠会跟随所有桌面，全屏时避免它们盖住数字。
        clockFullScreen = true
        clock?.level = .normal
        board?.orderOut(nil)
        bubble?.orderOut(nil)
    }

    func windowDidExitFullScreen(_ notification: Notification) { restoreAfterFullScreen() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { restoreAfterFullScreen() }
    func windowWillClose(_ notification: Notification) { restoreAfterFullScreen() }

    private func restoreAfterFullScreen() {
        guard clockFullScreen else { return }
        clockFullScreen = false
        clock?.level = pinned ? .floating : .normal
        (collapsed ? bubble : board)?.orderFrontRegardless()
    }

    @objc private func closeActiveWindow() {
        if clock?.isKeyWindow == true { clock?.dismissAnimated() }
        else { collapse() }
    }

    @objc func collapse() { show(small: true) }
    @objc func expand() { show(small: false); NSApp.activate(ignoringOtherApps: true) }
    @objc func toggle() { collapsed ? expand() : collapse() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        expand()
        return true
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        reposition()
    }

    private func installMenu() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let submenu = NSMenu(title: title)
            item.submenu = submenu
            bar.addItem(item)
            return submenu
        }
        let app = menu("MiniTodo")
        app.addItem(withTitle: "收起或展开清单", action: #selector(toggle), keyEquivalent: "m").target = self
        app.addItem(withTitle: "关闭时钟或收起清单", action: #selector(closeActiveWindow), keyEquivalent: "w").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "隐藏 MiniTodo", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "退出 MiniTodo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = menu("编辑")
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = bar
    }
}
