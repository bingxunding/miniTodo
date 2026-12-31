import SwiftUI

@MainActor
final class FlipClockWindow: NSWindow {
    let sizeKey: String
    private var isDismissing = false

    init(item: TodoItem, model: TodoViewModel, controller: WindowController) {
        let hasHours = item.countdownSeconds >= 3600
        sizeKey = hasHours ? "hourClockSize" : "minuteClockSize"
        let minimum = NSSize(width: hasHours ? 400 : 320, height: 214)
        var size = NSSize(width: hasHours ? 760 : 516, height: 314)
        if let saved = UserDefaults.standard.string(forKey: sizeKey) {
            let preferred = NSSizeFromString(saved)
            if preferred.width >= minimum.width && preferred.height >= minimum.height {
                size = preferred
            }
        }
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        title = "翻页时钟 · \(item.title)"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        backgroundColor = .black
        appearance = NSAppearance(named: .darkAqua)
        minSize = minimum
        collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        let view = FlipClock(item: item, duration: item.countdownSeconds,
                             totalAtEnd: item.accumulatedSeconds + TimeInterval(item.countdownSeconds),
                             model: model, controller: controller,
                             toggleFullScreen: { [weak self] in self?.toggleFullScreen(nil) },
                             dismiss: { [weak self] in self?.dismissAnimated() })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.wantsLayer = true
        host.frame = NSRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        contentView = host
    }

    override func cancelOperation(_ sender: Any?) {
        if styleMask.contains(.fullScreen) { toggleFullScreen(nil) }
        else { dismissAnimated() }
    }

    func dismissAnimated() {
        guard isVisible, !isDismissing else { return }
        isDismissing = true
        ignoresMouseEvents = true
        animationBehavior = .none
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration = reduceMotion ? 0.12 : 0.24

        // 只缩放内容图层，避免调整窗口大小时重新排版或改变用户保存的尺寸。
        if !reduceMotion, let layer = contentView?.layer {
            let scale: CGFloat = styleMask.contains(.fullScreen) ? 0.97 : 0.93
            let offset = CGPoint(x: (0.5 - layer.anchorPoint.x) * layer.bounds.width,
                                 y: (0.5 - layer.anchorPoint.y) * layer.bounds.height)
            let shrink = CABasicAnimation(keyPath: "transform")
            shrink.fromValue = CATransform3DIdentity
            shrink.toValue = CATransform3DMakeAffineTransform(CGAffineTransform(
                a: scale, b: 0, c: 0, d: scale, tx: offset.x * (1 - scale), ty: offset.y * (1 - scale)))
            shrink.duration = duration
            shrink.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0, 0.64, 1)
            shrink.fillMode = .forwards
            shrink.isRemovedOnCompletion = false
            layer.add(shrink, forKey: "clockExit")
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
        }
        // 窗口不可见或显示器休眠时，系统动画的完成回调可能延迟。
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self, self.isVisible else { return }
            self.close()
        }
    }

    override func close() {
        super.close()
        contentView = nil
    }
}

private struct FlipClock: View {
    let item: TodoItem
    let duration: Int
    let totalAtEnd: TimeInterval
    @ObservedObject var model: TodoViewModel
    @ObservedObject var controller: WindowController
    let toggleFullScreen: () -> Void
    let dismiss: () -> Void

    private var paused: Bool { item.countdownPausedAt != nil }

    var body: some View {
        let active = item.countdownStartedAt != nil
        let expired = item.accumulatedSeconds >= totalAtEnd
        GeometryReader { window in
            let chrome = min(1.35, max(0.8, window.size.height / 314))
            VStack(spacing: 0) {
                header.frame(height: 64 * chrome)
                GeometryReader { display in
                    let scale = min(display.size.width / (duration >= 3600 ? 760 : 516),
                                    display.size.height / 166)
                    Group {
                        if let pause = item.countdownPausedAt {
                            digits(duration - Int(item.elapsed(at: pause)), scale: scale)
                        } else {
                            TimelineView(.periodic(from: item.countdownStartedAt ?? .now, by: 1)) { context in
                                // 提前结束时保留最后的读数，避免淡出时突然翻到 00:00。
                                let seconds = active ? duration - Int(item.elapsed(at: context.date))
                                    : max(0, Int(ceil(totalAtEnd - item.accumulatedSeconds)))
                                digits(seconds, scale: scale)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                HStack(spacing: 12) {
                    if !expired {
                        Button {
                            if paused { model.resumeCountdown(item) }
                            else { model.pauseCountdown(item) }
                        } label: {
                            control(paused ? "继续计时" : "暂停计时", icon: paused ? "play.fill" : "pause.fill")
                        }
                        Button(action: endCountdown) {
                            control("结束计时", icon: "stop.fill")
                        }
                        .help("提前结束，累计实际用时")
                    } else {
                        Label("计时结束", systemImage: "checkmark.circle")
                    }
                }
                .font(.system(size: 14, weight: .medium))
                .frame(height: 84 * chrome)
            }
        }
        .ignoresSafeArea()
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .background(.black)
        .task(id: active) {
            guard !active else { return }
            // 自然到点时保留最后一次翻页和完成提示，再淡出。
            if expired {
                try? await Task.sleep(for: .seconds(1.6))
            }
            if !Task.isCancelled { dismiss() }
        }
    }

    private func endCountdown() {
        guard item.countdownStartedAt != nil else { dismiss(); return }
        model.stopCountdown(item)
    }

    private var header: some View {
        let full = controller.clockFullScreen
        let active = item.countdownStartedAt != nil
        return Text(item.title)
            .font(.system(size: 17, weight: .medium))
            .lineLimit(1).padding(.horizontal, 88)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .trailing) {
                HStack(spacing: 9) {
                    Button(action: toggleFullScreen) {
                        windowIcon(full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                    .keyboardShortcut("f", modifiers: [.control, .command])
                    .accessibilityLabel(full ? "退出全屏" : "全屏")
                    .help(full ? "退出全屏  Esc" : "全屏  ⌃⌘F")
                    Button(action: endCountdown) { windowIcon("xmark") }
                        .accessibilityLabel(active ? "结束计时并关闭时钟" : "关闭翻页时钟")
                        .help(active ? "结束计时并关闭时钟，累计实际用时" : "关闭翻页时钟")
                }
                .padding(.trailing, 18)
            }
    }

    private func windowIcon(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 12, weight: .semibold))
            .frame(width: 28, height: 28)
            .background(.white.opacity(0.12), in: Circle())
    }

    private func control(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .frame(width: 116, height: 36)
            .background(.white.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.13)))
    }

    private func digits(_ seconds: Int, scale: CGFloat) -> some View {
        HStack(spacing: 0) {
            if duration >= 3600 {
                FlipCard(value: seconds / 3600, scale: scale)
                separator(scale)
            }
            FlipCard(value: seconds / 60 % 60, scale: scale)
            separator(scale)
            FlipCard(value: seconds % 60, scale: scale)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("剩余 \(seconds / 3600) 小时 \(seconds / 60 % 60) 分 \(seconds % 60) 秒")
    }

    private func separator(_ scale: CGFloat) -> some View {
        VStack(spacing: 32 * scale) {
            Circle().frame(width: 12 * scale, height: 12 * scale)
            Circle().frame(width: 12 * scale, height: 12 * scale)
        }.frame(width: 36 * scale)
    }
}

private struct FlipCard: View {
    let value: Int
    let scale: CGFloat
    @State private var previous: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var width: CGFloat { 208 * scale }
    private var height: CGFloat { 166 * scale }

    var body: some View {
        KeyframeAnimator(initialValue: 1.0, trigger: value) { progress in
            let old = previous ?? value
            ZStack {
                if reduceMotion || progress >= 1 {
                    face(value)
                } else {
                    // 上半片向前落下，越过中轴后露出新数字的下半片。
                    VStack(spacing: 0) {
                        half(value, upper: true)
                        half(old, upper: false)
                    }
                    if progress < 0.5 {
                        half(old, upper: true)
                            .brightness(-0.65 * progress)
                            .rotation3DEffect(.degrees(-180 * progress), axis: (1, 0, 0),
                                              anchor: .bottom, perspective: 0.20)
                            .offset(y: -height / 4)
                    } else {
                        half(value, upper: false)
                            .brightness(-0.65 * (1 - progress))
                            .rotation3DEffect(.degrees(180 * (1 - progress)), axis: (1, 0, 0),
                                              anchor: .top, perspective: 0.20)
                            .offset(y: height / 4)
                    }
                }
                Rectangle().fill(.black).frame(width: width, height: 2.5 * scale)
                HStack {
                    hinge
                    Spacer()
                    hinge
                }.frame(width: width)
            }
            .padding(.horizontal, 12 * scale)
            .drawingGroup()
            .frame(width: width)
        } keyframes: { _ in
            MoveKeyframe(0.0)
            CubicKeyframe(0.5, duration: 0.18, startVelocity: 0, endVelocity: 5)
            CubicKeyframe(1.0, duration: 0.20, startVelocity: 5, endVelocity: 0)
        }
        .onChange(of: value) { old, _ in previous = old }
    }

    private var hinge: some View {
        RoundedRectangle(cornerRadius: 2 * scale).fill(.black)
            .frame(width: 6 * scale, height: 16 * scale)
            .overlay(RoundedRectangle(cornerRadius: 2 * scale).strokeBorder(.white.opacity(0.14)))
    }

    private func half(_ number: Int, upper: Bool) -> some View {
        face(number)
            .frame(height: height / 2, alignment: upper ? .top : .bottom)
            .clipped()
    }

    private func face(_ number: Int) -> some View {
        Text(String(format: "%02d", number))
            .font(.system(size: 144 * scale, weight: .bold, design: .rounded).monospacedDigit())
            .tracking(-2 * scale)
            .fixedSize()
            .frame(width: width, height: height)
            .background {
                RoundedRectangle(cornerRadius: 15 * scale, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.17), Color(white: 0.10)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 15 * scale, style: .continuous)
                        .strokeBorder(.white.opacity(0.08)))
            }
    }
}
