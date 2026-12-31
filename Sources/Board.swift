import SwiftUI

enum Palette {
    static let ink = Color(red: 0.21, green: 0.17, blue: 0.145)
    static let brown = Color(red: 0.42, green: 0.305, blue: 0.225)
    static let caramel = Color(red: 0.51, green: 0.31, blue: 0.21)
    static let quiet = ink.opacity(0.63)
    static let tint = Color(red: 0.54, green: 0.32, blue: 0.22)
    static let done = Color(red: 0.04, green: 0.44, blue: 0.30)
    static let timer = Color(red: 0.09, green: 0.32, blue: 0.58)
}

struct Frost: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body: some View {
        Color(red: 0.69, green: 0.93, blue: 0.98)
            .opacity(solid ? 1 : 0.78)
    }
}

struct MiniBubble: View {
    @ObservedObject var controller: WindowController
    var body: some View {
        Button(action: controller.expand) {
            ZStack {
                Frost()
                Text("M").font(.custom("SnellRoundhand-Bold", size: 25))
                    .foregroundStyle(Palette.brown).offset(x: -1, y: -1)
                Circle().strokeBorder(.white.opacity(0.69), lineWidth: 1.2)
            }.clipShape(Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("点按展开清单，拖动圆点可调整位置")
        .accessibilityLabel("展开 MiniTodo")
        .contextMenu {
            Button("展开清单", action: controller.expand)
            Button("退出 MiniTodo") { NSApp.terminate(nil) }
        }
    }
}

enum Editor {
    case task(TodoItem)
    case countdown(TodoItem)
    case group(TodoGroup?)
    case eraseTask(TodoItem)
    case eraseGroup(TodoGroup)
}

struct Board: View {
    @ObservedObject var model: TodoViewModel
    @ObservedObject var controller: WindowController
    @State private var editor: Editor?
    @FocusState private var typing: Bool
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let date: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日  EEEE"
        return f
    }()

    var body: some View {
        ZStack {
            Frost()
            VStack(spacing: 0) {
                header.frame(height: 52)
                tabs
                list.padding(.vertical, 11)
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { typing = false })
                input
            }
            .padding(.horizontal, 21).padding(.bottom, 17)
            .disabled(editor != nil)
            if let editor {
                Color.black.opacity(0.14).onTapGesture { self.editor = nil }
                EditorCard(model: model, editor: editor) { self.editor = nil }
                    .padding(.horizontal, 30)
            }
        }
        .foregroundStyle(Palette.ink)
        .tint(Palette.tint)
        .environment(\.colorScheme, .light)
        .overlay {
            RoundedRectangle(cornerRadius: 25, style: .continuous)
                .strokeBorder(.white.opacity(0.57), lineWidth: 1.1).allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            model.finishExpiredCountdowns()
        }
        .alert("无法保存", isPresented: Binding(get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } })) {
            Button("知道了") {}
        } message: { Text(model.errorMessage ?? "") }
    }

    private var header: some View {
        ZStack {
            TimelineView(.everyMinute) { ctx in
                Text(Self.date.string(from: ctx.date))
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.quiet)
                    .help("双击收起清单，拖动可移动窗口")
            }
            HStack {
                Menu {
                    Button("新建分类…") { editor = .group(nil) }
                    if !model.groups.isEmpty {
                        Menu("管理分类") {
                            ForEach(model.groups, id: \.uuid) { group in
                                Menu(group.title) {
                                    Button("重命名…") { editor = .group(group) }
                                    Button("删除分类…") { editor = .eraseGroup(group) }
                                }
                            }
                        }
                    }
                    Divider()
                    Toggle("清单置顶", isOn: $controller.pinned)
                    Button("收起清单", action: controller.collapse)
                    Divider()
                    Button("退出 MiniTodo") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .medium))
                        .frame(width: 24, height: 24)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("更多设置").help("分类管理和窗口设置")
                Spacer()
                Button { NSApp.terminate(nil) } label: {
                    Image(systemName: "power")
                        .font(.system(size: 12, weight: .semibold)).frame(width: 23, height: 23)
                        .background(.white.opacity(0.29), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.46)))
                }.buttonStyle(.plain).help("退出 MiniTodo  ⌘Q").accessibilityLabel("退出 MiniTodo")
            }.foregroundStyle(Palette.quiet)
        }
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(TodoStatus.allCases) { tab in
                let active = tab == model.tab
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        model.tab = tab
                    }
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 13.5, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? Palette.ink : Palette.quiet)
                        .frame(maxWidth: .infinity).frame(height: 31)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(.white.opacity(0.65))
                                    .shadow(color: .brown.opacity(0.07), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "tab", in: selection)
                            }
                        }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(3).background(Palette.brown.opacity(0.048), in: RoundedRectangle(cornerRadius: 11))
    }

    @ViewBuilder private var list: some View {
        if model.todos.contains(where: { model.isVisible($0) }) {
            GeometryReader { viewport in
                ScrollView {
                    VStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: 11) {
                            ForEach(model.groups, id: \.uuid) { group in
                                section(group)
                            }
                            section(nil)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        // 只让最后一条任务下方的空白响应双击，保留任务的双击编辑。
                        Spacer(minLength: 0)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2, perform: controller.collapse)
                    }
                    .frame(minHeight: viewport.size.height, alignment: .top)
                }
                .scrollIndicators(.never)
                .id(model.tab)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "checklist").font(.system(size: 27, weight: .light))
                Text(model.tab.emptyLabel).font(.system(size: 14, weight: .medium))
                if model.tab == .pending {
                    Text("在下方输入内容，按回车添加").font(.system(size: 12))
                }
            }.foregroundStyle(Palette.quiet)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(count: 2, perform: controller.collapse)
        }
    }

    @ViewBuilder private func section(_ group: TodoGroup?) -> some View {
        let items = model.visible(group?.uuid)
        let folded = group?.folded ?? model.ungroupedFolded
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                let completedCount = items.filter { model.canClear($0) }.count
                HStack(spacing: 8) {
                    groupTitle(group, folded: folded, count: items.count)
                    if completedCount > 0 {
                        Button {
                            model.clearCompleted(items)
                        } label: {
                            Label("清除已完成 (\(completedCount))", systemImage: "archivebox")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Palette.done)
                                .padding(.horizontal, 7).frame(height: 20)
                                .background(.white.opacity(0.44), in: Capsule())
                                .frame(height: 26).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("从本分类清除已勾选的任务，记录保留在“已完成”")
                        .accessibilityLabel("清除本分类的 \(completedCount) 条已完成任务")
                    }
                    Spacer(minLength: 0)
                }
                if !folded {
                    ForEach(items, id: \.uuid) { item in
                        TaskLine(item: item, model: model, editor: $editor) {
                            controller.showCountdown(for: item, model: model)
                        }
                    }
                }
            }.padding(.horizontal, 2)
        }
    }

    private func groupTitle(_ group: TodoGroup?, folded: Bool, count: Int) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.14)) {
                model.toggleGroup(group)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Palette.brown.opacity(0.65)).rotationEffect(.degrees(folded ? 0 : 90))
                    .frame(width: 9)
                Text(group?.title ?? "不分类").font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                if folded { Text("\(count)").font(.caption).foregroundStyle(Palette.quiet) }
            }
            .frame(height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let group {
                Button("重命名分类…") { editor = .group(group) }
                Button("删除分类…") { editor = .eraseGroup(group) }
            } else { Button("新建分类…") { editor = .group(nil) } }
        }
    }

    private var input: some View {
        HStack(spacing: 9) {
            TextField("", text: $model.draft)
                .accessibilityLabel("添加待办")
                .font(.system(size: 14)).textFieldStyle(.plain)
                .tint(Palette.ink)
                .focused($typing).onSubmit(add)
                .overlay(alignment: .leading) {
                    if !typing && model.draft.isEmpty {
                        Text("添加待办").font(.system(size: 14))
                            .foregroundStyle(Palette.brown.opacity(0.55)).allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            Menu {
                Button("不分类") { model.chosenGroup = nil }
                ForEach(model.groups, id: \.uuid) { group in
                    Button(group.title) { model.chosenGroup = group.uuid }
                }
                Divider()
                Button("新建分类…") { editor = .group(nil) }
            } label: {
                HStack(spacing: 6) {
                    Text(model.group(model.chosenGroup)?.title ?? "不分类")
                        .font(.system(size: 12.5)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9))
                }.foregroundStyle(Palette.ink.opacity(0.79))
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(Palette.brown.opacity(0.046), in: RoundedRectangle(cornerRadius: 7))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 112, alignment: .trailing).layoutPriority(1)
            .accessibilityLabel("选择分类")
            Button(action: add) {
                Image(systemName: "plus").font(.system(size: 16, weight: .regular))
                    .frame(width: 42, height: 42).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("添加待办").help("添加待办  ↵")
        }
        .padding(.leading, 13).padding(.trailing, 1).frame(height: 42)
        .background {
            Button { typing = true } label: {
                RoundedRectangle(cornerRadius: 11).fill(Palette.brown.opacity(0.055))
            }
            .buttonStyle(.plain)
            .focusable(false)
            .accessibilityHidden(true)
        }
        .overlay(RoundedRectangle(cornerRadius: 11)
            .strokeBorder(.white.opacity(typing ? 0.54 : 0.12), lineWidth: 1)
            .allowsHitTesting(false))
    }

    private func add() {
        model.add()
        typing = true
    }
}
