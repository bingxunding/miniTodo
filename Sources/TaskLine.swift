import SwiftUI

struct TaskLine: View {
    let item: TodoItem
    @ObservedObject var model: TodoViewModel
    @Binding var editor: Editor?
    let showCountdown: () -> Void
    @State private var hovered = false

    var body: some View {
        let cancelled = item.status == .cancelled
        let complete = item.status == .completed
        let pending = model.tab == .pending
        let deferred = model.tab == .deferred
        let canClear = model.canClear(item)
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Button {
                if cancelled { model.move(item, to: .pending) }
                else { model.check(item) }
            } label: {
                Image(systemName: cancelled ? "arrow.uturn.backward" : (complete ? "checkmark.square.fill" : "square"))
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(complete ? Palette.done : (cancelled ? Palette.brown : Palette.brown.opacity(0.65)))
                    .frame(width: 16).contentShape(Rectangle())
            }
            .help(cancelled || complete ? "恢复到待办" : "标为已完成")
            .accessibilityLabel(cancelled || complete ? "恢复到待办" : "标为已完成")
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 14))
                    .strikethrough(complete || cancelled)
                    .foregroundStyle(complete || cancelled ? Palette.quiet : Palette.ink)
                CountdownReadout(item: item, showCountdown: pending)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { editor = .task(item) }
            .help("双击编辑，右键更改状态或分类")
            if canClear {
                Button { model.clearCompleted([item]) } label: {
                    Image(systemName: "archivebox")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.done)
                        .frame(width: 20, height: 19).contentShape(Rectangle())
                }
                .help("清除这条任务，记录保留在“已完成”")
                .accessibilityLabel("清除已完成任务：\(item.title)")
            }
            if pending { countdownButtons }
            if pending || deferred {
                Button { model.move(item, to: deferred ? .pending : .deferred) } label: {
                    Image(systemName: deferred ? "play" : "pause")
                        .font(.system(size: 12, weight: .medium)).frame(width: 17)
                }
                .foregroundStyle(Palette.quiet)
                .opacity(hovered || deferred ? 1 : 0)
                .allowsHitTesting(hovered || deferred)
                .help(deferred ? "恢复到待办" : "暂缓")
                .accessibilityLabel(deferred ? "恢复到待办" : "暂缓")
            }
            Button {
                if cancelled { editor = .eraseTask(item) }
                else { model.move(item, to: .cancelled) }
            } label: {
                Image(systemName: cancelled ? "trash" : "xmark")
                    .font(.system(size: cancelled ? 12 : 10.5, weight: .medium))
                    .frame(width: 17).foregroundStyle(Palette.brown.opacity(hovered ? 0.88 : 0.36))
            }
            .help(cancelled ? "永久删除…" : "移入已取消")
            .accessibilityLabel(cancelled ? "永久删除" : "移入已取消")
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .contextMenu {
            Button("编辑…") { editor = .task(item) }
            Menu("移至分类") {
                Button("不分类") { changeGroup(nil) }
                ForEach(model.groups, id: \.uuid) { group in
                    Button(group.title) { changeGroup(group.uuid) }
                }
            }
            Divider()
            ForEach(TodoStatus.allCases) { status in
                if status != item.status {
                    Button(status == .pending ? "恢复到待办" : "移至“\(status.rawValue)”") {
                        model.move(item, to: status)
                    }
                }
            }
            if cancelled {
                Divider()
                Button("永久删除…", role: .destructive) { editor = .eraseTask(item) }
            }
        }
    }

    private var countdownButtons: some View {
        let running = item.countdownStartedAt != nil
        return HStack(spacing: 2) {
            Button {
                if running { showCountdown() }
                else { editor = .countdown(item) }
            } label: {
                Image(systemName: running ? "arrow.up.left.and.arrow.down.right" : "timer")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.quiet)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .help(running ? "显示翻页时钟" : "设置倒计时时长")
            .accessibilityLabel(running ? "显示翻页时钟" : "设置倒计时")
            Button {
                if running { model.stopCountdown(item) }
                else {
                    model.startCountdown(item)
                    showCountdown()
                }
            } label: {
                Image(systemName: running ? "stop.circle.fill" : "play.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(running ? Color(red: 0.75, green: 0.20, blue: 0.15) : Palette.timer)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .help(running ? "提前结束，累计实际用时" : "开始倒计时")
            .accessibilityLabel(running ? "结束倒计时" : "开始倒计时")
        }
    }

    private func changeGroup(_ id: UUID?) {
        model.edit(item, title: item.title, groupID: id, state: item.status)
    }
}

private struct CountdownReadout: View {
    let item: TodoItem
    let showCountdown: Bool

    var body: some View {
        if let paused = item.countdownPausedAt {
            readout(elapsed: item.elapsed(at: paused), running: true)
        } else if let start = item.countdownStartedAt {
            TimelineView(.periodic(from: start, by: 1)) { context in
                readout(elapsed: item.elapsed(at: context.date), running: true)
            }
        } else {
            readout(elapsed: 0, running: false)
        }
    }

    private func readout(elapsed: TimeInterval, running: Bool) -> some View {
        let total = Int(item.accumulatedSeconds + elapsed)
        let remaining = item.countdownSeconds - Int(elapsed)
        let paused = item.countdownPausedAt != nil
        let label = paused ? "已暂停" : (running ? "剩余" : "设定")
        return HStack(spacing: 6) {
            Text("累计 \(time(total))").foregroundStyle(Palette.timer)
            if showCountdown {
                Text("·").foregroundStyle(Palette.quiet)
                Text("\(label) \(time(remaining))")
                    .foregroundStyle(paused ? Palette.caramel : (running ? Palette.done : Palette.quiet))
            }
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .lineLimit(1).minimumScaleFactor(0.8)
    }

    private func time(_ seconds: Int) -> String {
        let minutes = String(format: "%02d:%02d", seconds / 60 % 60, seconds % 60)
        return seconds >= 3600 ? "\(seconds / 3600):\(minutes)" : minutes
    }
}

struct EditorCard: View {
    @ObservedObject var model: TodoViewModel
    let editor: Editor
    let close: () -> Void
    @State private var title = ""
    @State private var category: UUID?
    @State private var status: TodoStatus = .pending
    @State private var hours = "0"
    @State private var minutes = "0"
    @State private var seconds = "0"
    @FocusState private var editing: Bool

    private var duration: Int? {
        guard let h = Int(hours.isEmpty ? "0" : hours), (0...99).contains(h),
              let m = Int(minutes.isEmpty ? "0" : minutes), (0...59).contains(m),
              let s = Int(seconds.isEmpty ? "0" : seconds), (0...59).contains(s) else { return nil }
        let value = h * 3600 + m * 60 + s
        return value > 0 ? value : nil
    }

    private var valid: Bool {
        switch editor {
        case .task: return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .countdown: return duration != nil
        case .group(let group): return model.groupNameValid(title, except: group)
        default: return true
        }
    }

    private var destructive: Bool {
        switch editor {
        case .eraseGroup, .eraseTask: true
        default: false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            switch editor {
            case .task:
                Text("编辑待办").font(.headline)
                entry("待办内容")
                Picker("分类", selection: $category) {
                    Text("不分类").tag(nil as UUID?)
                    ForEach(model.groups, id: \.uuid) { group in
                        Text(group.title).tag(Optional(group.uuid))
                    }
                }
                Picker("状态", selection: $status) {
                    ForEach(TodoStatus.allCases) { tab in Text(tab.rawValue).tag(tab) }
                }.pickerStyle(.segmented).labelsHidden()
            case .countdown(let item):
                VStack(alignment: .leading, spacing: 5) {
                    Text("设置倒计时").font(.headline)
                    Text(item.title).font(.callout).foregroundStyle(Palette.quiet).lineLimit(2)
                }
                HStack(spacing: 8) {
                    durationField("小时", $hours)
                    durationField("分", $minutes)
                    durationField("秒", $seconds)
                }
                HStack(spacing: 6) {
                    ForEach([5, 15, 25, 45], id: \.self) { value in
                        Button("\(value) 分钟") { setDuration(value * 60) }
                    }
                }.controlSize(.small)
                if !valid {
                    Text("至少 1 秒，小时填 0–99，分和秒填 0–59。").font(.caption).foregroundStyle(.red)
                }
            case .group(let group):
                Text(group == nil ? "新建分类" : "重命名分类").font(.headline)
                entry("分类名称")
                if !valid && !title.isEmpty {
                    Text("请使用一个未被占用的分类名称。").font(.caption).foregroundStyle(Palette.quiet)
                }
            case .eraseTask(let item):
                Text("永久删除这条任务？").font(.headline)
                Text(item.title).lineLimit(4)
                Text("删除后无法恢复。").font(.caption).foregroundStyle(Palette.quiet)
            case .eraseGroup(let group):
                Text("删除分类“\(group.title)”？").font(.headline).lineLimit(3)
                Text("该分类中的任务会保留，并移至“不分类”。")
            }
            HStack {
                Spacer()
                Button("取消", action: close).keyboardShortcut(.cancelAction)
                Button(destructive ? "删除" : "保存", action: apply)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .tint(destructive ? .red : Palette.tint).disabled(!valid)
            }
        }
        .padding(22)
        .background(Color(red: 1, green: 0.96, blue: 0.89), in: RoundedRectangle(cornerRadius: 19))
        .shadow(color: .brown.opacity(0.2), radius: 16, y: 6)
        .onAppear {
            switch editor {
            case .task(let item):
                title = item.title
                status = item.status
                category = item.groupID
                editing = true
            case .countdown(let item):
                setDuration(item.countdownSeconds)
            case .group(let group):
                title = group?.title ?? ""
                editing = true
            default: break
            }
        }
    }

    private func setDuration(_ value: Int) {
        hours = String(value / 3600)
        minutes = String(value / 60 % 60)
        seconds = String(value % 60)
    }

    private func durationField(_ unit: String, _ value: Binding<String>) -> some View {
        HStack(spacing: 4) {
            TextField("0", text: value)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
                .accessibilityLabel(unit)
                .onSubmit { if valid { apply() } }
            Text(unit).fixedSize()
        }
    }

    private func entry(_ hint: String) -> some View {
        TextField(hint, text: $title)
            .textFieldStyle(.roundedBorder).focused($editing)
            .onSubmit { if valid { apply() } }
    }

    private func apply() {
        guard valid else { return }
        switch editor {
        case .task(let item):
            guard model.edit(item, title: title, groupID: category, state: status) else { return }
        case .countdown(let item):
            guard let duration, model.setCountdown(item, seconds: duration) else { return }
        case .group(let group):
            guard model.saveGroup(group, text: title) else { return }
        case .eraseGroup(let group): model.removeGroup(group)
        case .eraseTask(let item): model.remove(item)
        }
        close()
    }
}
