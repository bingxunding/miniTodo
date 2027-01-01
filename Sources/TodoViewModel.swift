import Foundation
import Combine
import SwiftData

struct TodoSection: Identifiable {
    let group: TodoGroup?
    let items: [TodoItem]
    var id: String { Self.key(group?.uuid) }

    static func key(_ id: UUID?) -> String { id?.uuidString ?? "ungrouped" }
}

@MainActor
final class TodoViewModel: ObservableObject {
    private let container: ModelContainer
    private var db: ModelContext { container.mainContext }
    private var deadlineTimer: Timer?
    @Published private(set) var todos: [TodoItem] = []
    @Published private(set) var groups: [TodoGroup] = []
    // 仅通知本次运行中的界面，不将完成事件写入任务存档。
    @Published private(set) var completionSequence = 0
    @Published var tab: TodoStatus = .pending
    @Published var draft = ""
    @Published var chosenGroup: UUID?
    @Published var errorMessage: String?
    private let preferences: UserDefaults
    private static let foldsKey = "sectionFoldsByTab"
    @Published private var foldOverrides: [String: Bool] {
        didSet { preferences.set(foldOverrides, forKey: Self.foldsKey) }
    }
    private static let orderKey = "sectionOrderByTab"
    @Published private var sectionOrders: [String: [String]] {
        didSet { preferences.set(sectionOrders, forKey: Self.orderKey) }
    }

    init(directory: URL, preferences: UserDefaults = .standard) throws {
        container = try TodoDatabase.open(at: directory)
        self.preferences = preferences
        foldOverrides = preferences.dictionary(forKey: Self.foldsKey) as? [String: Bool] ?? [:]
        sectionOrders = preferences.dictionary(forKey: Self.orderKey) as? [String: [String]] ?? [:]
        try refresh()
        finishExpiredCountdowns()
    }

    deinit { deadlineTimer?.invalidate() }

    private func refresh() throws {
        let newTodos = try db.fetch(FetchDescriptor<TodoItem>(sortBy: [SortDescriptor(\.position, order: .reverse)]))
        let newGroups = try db.fetch(FetchDescriptor<TodoGroup>(sortBy: [SortDescriptor(\.position)]))
        todos = newTodos
        groups = newGroups
    }

    @discardableResult
    private func commit(completesGoal: Bool = false, _ changes: () -> Void) -> Bool {
        do {
            changes()
            try db.save()
            try refresh()
            scheduleNextDeadline()
            if completesGoal { completionSequence += 1 }
            return true
        } catch {
            db.rollback()
            try? refresh()
            errorMessage = "清单更新失败。\n\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func setCountdown(_ item: TodoItem, seconds: Int) -> Bool {
        guard item.countdownStartedAt == nil, (1..<(100 * 3600)).contains(seconds) else { return false }
        return commit { item.countdownSeconds = seconds }
    }

    func startCountdown(_ item: TodoItem, at now: Date = .now) {
        guard item.countdownStartedAt == nil else { return }
        commit { item.countdownStartedAt = now }
    }

    func pauseCountdown(_ item: TodoItem, at now: Date = .now) {
        guard let deadline = item.countdownDeadline else { return }
        if now >= deadline {
            stopCountdown(item, at: now)
            return
        }
        commit { item.countdownPausedAt = now }
    }

    func resumeCountdown(_ item: TodoItem, at now: Date = .now) {
        guard item.countdownPausedAt != nil else { return }
        // 保留暂停前的实际用时，重新计算起点和到期时间。
        let elapsed = item.elapsed(at: now)
        commit {
            item.countdownStartedAt = now.addingTimeInterval(-elapsed)
            item.countdownPausedAt = nil
        }
    }

    func stopCountdown(_ item: TodoItem, at now: Date = .now) {
        guard item.countdownStartedAt != nil else { return }
        let expired = item.countdownDeadline.map { $0 <= now } ?? false
        commit(completesGoal: expired) { item.finishCountdown(at: now) }
    }

    func finishExpiredCountdowns(at now: Date = .now) {
        let expired = todos.filter { item in
            guard let deadline = item.countdownDeadline else { return false }
            return deadline <= now
        }
        guard !expired.isEmpty else { scheduleNextDeadline(); return }
        commit(completesGoal: true) {
            for item in expired { item.finishCountdown(at: now) }
        }
    }

    // 所有任务共用一个到期提醒。每秒的显示由视图刷新，不需要反复写入数据库。
    private func scheduleNextDeadline() {
        deadlineTimer?.invalidate()
        guard let next = todos.compactMap(\.countdownDeadline).min() else { return }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.finishExpiredCountdowns() }
        }
        deadlineTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func group(_ id: UUID?) -> TodoGroup? {
        groups.first { $0.uuid == id }
    }

    func canClear(_ item: TodoItem) -> Bool {
        item.status == .completed && item.completedFrom == tab.rawValue
    }

    func isVisible(_ item: TodoItem) -> Bool {
        item.status == tab || canClear(item)
    }

    private func sortedTasks(_ items: [TodoItem]) -> [TodoItem] {
        items.sorted { ($0.pinPosition ?? 0, $0.position) > ($1.pinPosition ?? 0, $1.position) }
    }

    func visible(_ groupID: UUID?) -> [TodoItem] {
        sortedTasks(todos.filter { $0.groupID == groupID && isVisible($0) })
    }

    private var orderedSections: [TodoSection] {
        let items = Dictionary(grouping: todos.filter { isVisible($0) }, by: \.groupID)
        let all: [TodoGroup?] = groups + [nil]
        var sections = all.map { TodoSection(group: $0, items: sortedTasks(items[$0?.uuid] ?? [])) }
        guard let order = sectionOrders[tab.rawValue] else { return sections }

        // 仅重排已记录的分类。新增分类保留默认位置，已删除的 ID 自动跳过。
        var remaining = Dictionary(uniqueKeysWithValues: sections.map { ($0.id, $0) })
        let saved = order.compactMap { remaining.removeValue(forKey: $0) }
        let slots = sections.indices.filter { remaining[sections[$0].id] == nil }
        for (index, section) in zip(slots, saved) { sections[index] = section }
        return sections
    }

    var visibleSections: [TodoSection] {
        orderedSections.filter { !$0.items.isEmpty }
    }

    @discardableResult
    func reorderSection(_ id: String, to target: String) -> Bool {
        let sections = orderedSections
        let slots = sections.indices.filter { !sections[$0].items.isEmpty }
        var visible = slots.map { sections[$0].id }
        guard id != target, let from = visible.firstIndex(of: id),
              let to = visible.firstIndex(of: target) else { return false }
        visible.insert(visible.remove(at: from), at: to)
        // 暂时没有任务的分类保留原位，切换页面或恢复任务时不会丢失顺序。
        var order = sections.map(\.id)
        for (index, key) in zip(slots, visible) { order[index] = key }
        sectionOrders[tab.rawValue] = order
        return true
    }

    func togglePin(_ item: TodoItem) {
        let next = item.isPinned ? nil : (todos.compactMap(\.pinPosition).max() ?? 0) + 1
        commit { item.pinPosition = next }
    }

    @discardableResult
    func reorder(_ item: TodoItem, to target: TodoItem) -> Bool {
        guard item !== target, item.groupID == target.groupID, item.isPinned == target.isPinned else {
            return false
        }
        var rows = visible(item.groupID).filter { $0.isPinned == item.isPinned }
        guard let from = rows.firstIndex(where: { $0 === item }),
              let to = rows.firstIndex(where: { $0 === target }) else { return false }

        // 仅复用本页这些行占用的序号，其他分类和隐藏的任务都不参与移动。
        let positions = rows.map { $0.pinPosition ?? $0.position }
        rows.insert(rows.remove(at: from), at: to)
        return commit {
            for index in min(from, to)...max(from, to) {
                if item.isPinned { rows[index].pinPosition = positions[index] }
                else { rows[index].position = positions[index] }
            }
        }
    }

    func clearCompleted(_ items: [TodoItem]) {
        let completed = items.filter { canClear($0) }
        guard !completed.isEmpty else { return }
        commit {
            for item in completed { item.completedFrom = nil }
        }
    }

    private func foldKey(_ id: UUID?, in tab: TodoStatus) -> String {
        "\(tab.rawValue).\(TodoSection.key(id))"
    }

    func isFolded(_ group: TodoGroup?) -> Bool {
        // 旧版的共享状态只作初始值。各页独立记录选择，分类改名后仍按 UUID 查找。
        foldOverrides[foldKey(group?.uuid, in: tab)] ?? group?.folded ?? false
    }

    func toggleGroup(_ group: TodoGroup?) {
        foldOverrides[foldKey(group?.uuid, in: tab)] = !isFolded(group)
    }

    private func reveal(_ group: TodoGroup?) {
        if isFolded(group) { foldOverrides[foldKey(group?.uuid, in: tab)] = false }
    }

    @discardableResult
    func add() -> Bool {
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        let item = TodoItem(title, groupID: group(chosenGroup)?.uuid,
                            position: (todos.first?.position ?? 0) + 1)
        guard commit({ db.insert(item) }) else { return false }
        tab = .pending
        reveal(group(item.groupID))
        draft = ""
        return true
    }

    func move(_ item: TodoItem, to state: TodoStatus) {
        commit(completesGoal: state == .completed && item.status != .completed) { item.status = state }
    }

    func check(_ item: TodoItem) {
        move(item, to: item.status == .completed ? .pending : .completed)
    }

    @discardableResult
    func edit(_ item: TodoItem, title: String, groupID: UUID?, state: TodoStatus) -> Bool {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        guard commit(completesGoal: state == .completed && item.status != .completed, {
            item.title = value
            item.groupID = group(groupID)?.uuid
            item.status = state
        }) else { return false }
        if isVisible(item) { reveal(group(item.groupID)) }
        return true
    }

    func remove(_ item: TodoItem) {
        guard item.status == .cancelled else { return }
        commit { db.delete(item) }
    }

    func groupNameValid(_ text: String, except: TodoGroup?) -> Bool {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name != "不分类" && !groups.contains {
            $0.uuid != except?.uuid && $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
    }

    @discardableResult
    func saveGroup(_ existing: TodoGroup?, text: String) -> Bool {
        guard groupNameValid(text, except: existing) else { return false }
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing { return commit { existing.title = name } }
        let group = TodoGroup(name, position: (groups.last?.position ?? -1) + 1)
        guard commit({ db.insert(group) }) else { return false }
        chosenGroup = group.uuid
        return true
    }

    func removeGroup(_ group: TodoGroup) {
        let id = group.uuid
        let hasVisibleItems = todos.contains { $0.groupID == id && isVisible($0) }
        if commit({
            for item in todos where item.groupID == id { item.groupID = nil }
            db.delete(group)
        }) {
            if chosenGroup == id { chosenGroup = nil }
            if !sectionOrders.isEmpty {
                sectionOrders = sectionOrders.mapValues { $0.filter { $0 != TodoSection.key(id) } }
            }
            for page in TodoStatus.allCases {
                let key = foldKey(id, in: page)
                if foldOverrides[key] != nil { foldOverrides.removeValue(forKey: key) }
            }
            if hasVisibleItems { reveal(nil) }
        }
    }
}
