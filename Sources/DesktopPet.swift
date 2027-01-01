import SwiftUI

enum PetSize: Int, CaseIterable {
    case small = 76, medium = 100, large = 136

    var windowSize: NSSize { NSSize(width: rawValue, height: rawValue) }

    var title: String {
        switch self {
        case .small: "小"
        case .medium: "中"
        case .large: "大"
        }
    }
}

struct PetSizeMenu: View {
    @Binding var size: PetSize

    var body: some View {
        Menu("桌宠大小") {
            Picker("桌宠大小", selection: $size) {
                ForEach(PetSize.allCases, id: \.self) { choice in
                    Text("\(choice.title)（\(choice.rawValue) pt）").tag(choice)
                }
            }.pickerStyle(.inline).labelsHidden()
        }
    }
}

private enum Westie: Int, CaseIterable {
    case sitting, blinking, waving, sleeping, reading, jumping

    // 图集从左到右排列，每格 512 × 512。去掉下排多余的垂直留白，让爪子贴近窗口底边。
    static let frames: [Westie: CGImage] = {
        guard let url = Bundle.main.url(forResource: "Westie", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sheet = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [:] }
        var result: [Westie: CGImage] = [:]
        for pose in allCases {
            let x = pose.rawValue % 3 * 512
            let rows: Range<Int> = switch pose {
            case .sleeping: 630..<910
            case .reading: 590..<944
            case .jumping: 512..<1000
            default: 0..<512
            }
            result[pose] = sheet.cropping(to: CGRect(x: x, y: rows.lowerBound, width: 512, height: rows.count))
        }
        return result
    }()

    var image: Image {
        guard let frame = Self.frames[self] else { return Image(systemName: "pawprint.fill") }
        return Image(decorative: frame, scale: 2)
    }
}

// 桌宠是非主窗口，在用户操作其他 App 时也要响应指针移入。
private struct PetHover: NSViewRepresentable {
    @Binding var hovering: Bool

    final class TrackingView: NSView {
        var onHover: ((Bool) -> Void)?

        override func mouseEntered(with event: NSEvent) { onHover?(true) }
        override func mouseExited(with event: NSEvent) { onHover?(false) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
                                            owner: view, userInfo: nil))
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.onHover = { hovering = $0 }
    }
}

struct DesktopPet: View {
    @ObservedObject var model: TodoViewModel
    @ObservedObject var controller: WindowController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var pose = Westie.sitting
    @State private var celebrated: Int

    init(model: TodoViewModel, controller: WindowController) {
        self.model = model
        self.controller = controller
        _celebrated = State(initialValue: model.completionSequence)
    }

    private struct Activity: Equatable {
        let visible: Bool
        let hovering: Bool
        let running: Bool
        let completion: Int
        let reduceMotion: Bool
    }

    var body: some View {
        let visible = controller.collapsed && !controller.clockFullScreen
        let activity = Activity(visible: visible, hovering: hovering,
                                running: visible && model.todos.contains { $0.countdownDeadline != nil },
                                completion: model.completionSequence, reduceMotion: reduceMotion)
        Button(action: controller.expand) {
            GeometryReader { area in
                let side = min(area.size.width, area.size.height)
                pose.image.resizable().interpolation(.high).scaledToFit()
                    .frame(height: pose == .jumping ? side * 0.88 : side, alignment: .bottom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .shadow(color: .black.opacity(0.24), radius: 2, y: 1)
                    .keyframeAnimator(initialValue: CGFloat.zero, trigger: celebrated) { view, lift in
                        view.offset(y: activity.reduceMotion ? 0 : -side * lift)
                    } keyframes: { _ in
                        CubicKeyframe(0.11, duration: 0.18)
                        CubicKeyframe(0, duration: 0.19)
                        CubicKeyframe(0.05, duration: 0.13)
                        CubicKeyframe(0, duration: 0.14)
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("西高地，点按展开 MiniTodo")
        .help("点按展开清单，拖动调整位置，右键更改大小")
        .background { PetHover(hovering: $hovering) }
        .contextMenu {
            Button("展开清单", action: controller.expand)
            PetSizeMenu(size: $controller.petSize)
            Divider()
            Button("退出 MiniTodo") { NSApp.terminate(nil) }
        }
        .task(id: activity) {
            do { try await respond(to: activity) }
            catch { /* 收起状态或交互变化时，SwiftUI 会取消上一次等待。 */ }
        }
    }

    @MainActor private func respond(to activity: Activity) async throws {
        guard activity.visible else {
            hovering = false
            return
        }
        // 清单展开或时钟全屏时发生的完成事件，留到桌宠下次可见时一起庆祝。
        if celebrated != activity.completion {
            pose = .jumping
            celebrated = activity.completion
            try await Task.sleep(for: .seconds(1.6))
        }
        if activity.hovering { pose = .waving; return }
        if activity.running { pose = .reading; return }

        pose = .sitting
        let bedtime = ContinuousClock.now.advanced(by: .seconds(45))
        while !activity.reduceMotion {
            let nextBlink = ContinuousClock.now.advanced(by: .milliseconds(Int.random(in: 4000...7000)))
            guard nextBlink < bedtime else { break }
            try await Task.sleep(until: nextBlink, clock: .continuous)
            pose = .blinking
            try await Task.sleep(for: .milliseconds(130))
            pose = .sitting
        }
        try await Task.sleep(until: bedtime, clock: .continuous)
        pose = .sleeping
    }
}
