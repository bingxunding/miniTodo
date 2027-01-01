import Foundation
import SwiftData

enum TodoStatus: String, CaseIterable, Identifiable {
    case pending = "待办", deferred = "暂缓", completed = "已完成", cancelled = "已取消"
    var id: String { rawValue }
    var emptyLabel: String {
        switch self {
        case .pending: "还没有待办"
        case .deferred: "没有暂缓的任务"
        case .completed: "还没有完成的任务"
        case .cancelled: "没有已取消的任务"
        }
    }
}

@Model
final class TodoItem {
    @Attribute(.unique) var uuid: UUID
    var title: String
    private(set) var state: String
    // 新勾选的任务保留在原页，清除后只在“已完成”显示。旧记录默认为 nil。
    var completedFrom: String?
    var groupID: UUID?
    var position: Int
    // 置顶队列单独排序。取消置顶时仍使用原来的普通排序位置。
    var pinPosition: Int?
    var isPinned: Bool { pinPosition != nil }
    var countdownSeconds: Int = 1500
    var countdownStartedAt: Date?
    var countdownPausedAt: Date?
    private(set) var accumulatedSeconds: TimeInterval = 0

    var countdownDeadline: Date? {
        guard countdownPausedAt == nil else { return nil }
        return countdownStartedAt?.addingTimeInterval(TimeInterval(countdownSeconds))
    }

    func elapsed(at now: Date) -> TimeInterval {
        guard let start = countdownStartedAt else { return 0 }
        return min(TimeInterval(countdownSeconds), max(0, (countdownPausedAt ?? now).timeIntervalSince(start)))
    }

    func finishCountdown(at now: Date) {
        accumulatedSeconds += elapsed(at: now)
        countdownStartedAt = nil
        countdownPausedAt = nil
    }

    var status: TodoStatus {
        get { TodoStatus(rawValue: state) ?? .pending }
        set {
            let previous = status
            guard previous != newValue else { return }
            if newValue != .pending && countdownStartedAt != nil {
                finishCountdown(at: .now)
            }
            if newValue == .completed && (previous == .pending || previous == .deferred) {
                completedFrom = previous.rawValue
            } else {
                completedFrom = nil
            }
            state = newValue.rawValue
        }
    }

    init(_ title: String, id: UUID = UUID(), status: TodoStatus = .pending,
         groupID: UUID? = nil, position: Int) {
        self.uuid = id
        self.title = title
        self.state = status.rawValue
        self.groupID = groupID
        self.position = position
    }
}

@Model
final class TodoGroup {
    @Attribute(.unique) var uuid: UUID
    var title: String
    var position: Int
    var folded: Bool
    init(_ title: String, position: Int) {
        self.uuid = UUID()
        self.title = title
        self.position = position
        self.folded = false
    }
}

// 记录首次建库，防止清空所有任务后再次导入旧存档。
@Model
final class SetupRecord {
    @Attribute(.unique) var key: String
    init() { key = "setup-v2" }
}

struct LegacyTodo: Decodable {
    let id: UUID
    let title: String
    let done: Bool
}

@MainActor
enum TodoDatabase {
    static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "MiniTodo", directoryHint: .isDirectory)
    }

    static func open(at directory: URL) throws -> ModelContainer {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let schema = Schema([TodoItem.self, TodoGroup.self, SetupRecord.self])
        let configuration = ModelConfiguration("MiniTodo", schema: schema,
            url: directory.appending(path: "MiniTodo.store"), cloudKitDatabase: .none)
        let db = try ModelContainer(for: schema, configurations: [configuration])
        let context = db.mainContext
        context.autosaveEnabled = false
        if try context.fetchCount(FetchDescriptor<SetupRecord>()) == 0 {
            let legacyURL = directory.appending(path: "tasks.json")
            var legacy: [LegacyTodo] = []
            do {
                legacy = try JSONDecoder().decode([LegacyTodo].self, from: Data(contentsOf: legacyURL))
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                // 新安装，没有旧清单。
            }
            for (index, name) in ["work ☕️", "life 💃", "学习 📚", "🏋️"].enumerated() {
                context.insert(TodoGroup(name, position: index))
            }
            for (index, item) in legacy.enumerated() {
                context.insert(TodoItem(item.title, id: item.id,
                    status: item.done ? .completed : .pending, position: legacy.count - index))
            }
            context.insert(SetupRecord())
            try context.save()
        }
        return db
    }
}
