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

// 两个独立的窗口。收起时清单完全隐藏，只有小圆点会接收鼠标事件。
@MainActor
final class GlassWindow: NSWindow {
    var isBubble = false
    var onBubbleClick: (() -> Void)?
    var onDragEnd: (() -> Void)?
    private var start: (mouse: NSPoint, origin: NSPoint)?
    private var dragged = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { !isBubble }

    override func sendEvent(_ event: NSEvent) {
        let p = event.locationInWindow
        if event.type == .leftMouseDown &&
            (isBubble || (p.y > frame.height - 49 && p.x > 54 && p.x < frame.width - 54)) {
            start = (NSEvent.mouseLocation, frame.origin)
            dragged = false
            return
        }
        if let start, event.type == .leftMouseDragged {
            let mouse = NSEvent.mouseLocation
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
            return
        }
        super.sendEvent(event)
    }
}

enum WindowGeometry {
    static let bubble = NSSize(width: 46, height: 46)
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
final class WindowController: NSObject, NSApplicationDelegate, ObservableObject {
    private var board: GlassWindow?
    private var bubble: GlassWindow?
    private var collapsed = false
    private var anchor = NSPoint.zero
    private var defaults: UserDefaults { .standard }
    @Published var pinned = UserDefaults.standard.object(forKey: "glassPinned") as? Bool ?? true {
        didSet {
            board?.level = pinned ? .floating : .normal
            defaults.set(pinned, forKey: "glassPinned")
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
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
        bubble = makeWindow(view: MiniBubble(controller: self), size: WindowGeometry.bubble, small: true)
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
        win.hasShadow = true
        win.animationBehavior = .none
        win.level = small || pinned ? .floating : .normal
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let surface = NSView(frame: bounds)
        surface.wantsLayer = true
        surface.layer?.cornerRadius = small ? size.width / 2 : 25
        surface.layer?.cornerCurve = small ? .circular : .continuous
        surface.layer?.masksToBounds = true
        let blur = NSVisualEffectView(frame: bounds)
        blur.blendingMode = .behindWindow
        blur.material = .underWindowBackground
        blur.state = .active
        blur.appearance = NSAppearance(named: .aqua)
        blur.autoresizingMask = [.width, .height]
        surface.addSubview(blur)
        let content = NSHostingView(rootView: view.preferredColorScheme(.light))
        content.sizingOptions = []
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        surface.addSubview(content)
        win.contentView = surface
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
        let size = collapsed ? WindowGeometry.bubble : WindowGeometry.board(in: bounds)
        let frame = WindowGeometry.frame(topRight: anchor, size: size, screen: bounds)
        (collapsed ? bubble : board)?.setFrame(frame, display: true)
    }

    private func show(small: Bool) {
        collapsed = small
        reposition()
        let next = small ? bubble : board
        (small ? board : bubble)?.orderOut(nil)
        if small { next?.orderFrontRegardless() }
        else { next?.makeKeyAndOrderFront(nil) }
        next?.invalidateShadow()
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
        app.addItem(withTitle: "收起清单", action: #selector(collapse), keyEquivalent: "w").target = self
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
