import Foundation
import Combine
import SwiftData

@MainActor
final class TodoViewModel: ObservableObject {
    private let container: ModelContainer
    private var db: ModelContext { container.mainContext }
    @Published private(set) var todos: [TodoItem] = []
    @Published private(set) var groups: [TodoGroup] = []
    @Published var tab: TodoStatus = .pending
    @Published var draft = ""
    @Published var chosenGroup: UUID?
    @Published var errorMessage: String?
    @Published var ungroupedFolded = false

    init(directory: URL) throws {
        container = try TodoDatabase.open(at: directory)
        try refresh()
    }

    private func refresh() throws {
        let newTodos = try db.fetch(FetchDescriptor<TodoItem>(sortBy: [SortDescriptor(\.position, order: .reverse)]))
        let newGroups = try db.fetch(FetchDescriptor<TodoGroup>(sortBy: [SortDescriptor(\.position)]))
        todos = newTodos
        groups = newGroups
    }

    @discardableResult
    private func commit(_ changes: () -> Void) -> Bool {
        do {
            changes()
            try db.save()
            try refresh()
            return true
        } catch {
            db.rollback()
            try? refresh()
            errorMessage = "清单更新失败。\n\(error.localizedDescription)"
            return false
        }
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

    func visible(_ groupID: UUID?) -> [TodoItem] {
        todos.filter { $0.groupID == groupID && isVisible($0) }
    }

    func clearCompleted(_ items: [TodoItem]) {
        let completed = items.filter { canClear($0) }
        guard !completed.isEmpty else { return }
        commit {
            for item in completed { item.completedFrom = nil }
        }
    }

    func toggleGroup(_ group: TodoGroup?) {
        if let group { commit { group.folded.toggle() } }
        else { ungroupedFolded.toggle() }
    }

    func reveal(_ id: UUID?) {
        if let g = group(id) { g.folded = false }
        else { ungroupedFolded = false }
    }

    @discardableResult
    func add() -> Bool {
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        let item = TodoItem(title, groupID: group(chosenGroup)?.uuid,
                            position: (todos.first?.position ?? 0) + 1)
        guard commit({ db.insert(item); reveal(item.groupID) }) else { return false }
        tab = .pending
        draft = ""
        return true
    }

    func move(_ item: TodoItem, to state: TodoStatus) {
        commit { item.status = state }
    }

    func check(_ item: TodoItem) {
        move(item, to: item.status == .completed ? .pending : .completed)
    }

    @discardableResult
    func edit(_ item: TodoItem, title: String, groupID: UUID?, state: TodoStatus) -> Bool {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        return commit {
            item.title = value
            item.groupID = group(groupID)?.uuid
            item.status = state
            reveal(item.groupID)
        }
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
        if commit({
            for item in todos where item.groupID == id { item.groupID = nil }
            db.delete(group)
        }) {
            if chosenGroup == id { chosenGroup = nil }
            ungroupedFolded = false
        }
    }
}
