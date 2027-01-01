import Foundation

@main
struct StoreTests {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let suite = "MiniTodo.StoreTests.\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let path = root.appending(path: "tasks.json")
        let oldData = Data("""
        [{"id":"89197F03-E28D-4017-9417-DA96BBA932A2","title":"同名任务","done":false},
         {"id":"89197F03-E28D-4017-9417-DA96BBA932A3","title":"同名任务","done":true}]
        """.utf8)
        try oldData.write(to: path)
        do {
            let model = try TodoViewModel(directory: root, preferences: preferences)
            precondition(model.todos.count == 2 && model.todos.map(\.status) == [.pending,.completed])
            precondition(model.groups.count == 4 && model.visible(nil).count == 1)
            precondition(!model.add())
            model.draft = "    "
            precondition(!model.add())
            precondition(model.saveGroup(nil, text:"  研究  "))
            precondition(!model.saveGroup(nil, text:"研究"))
            let research = model.groups.last!
            precondition(research.title == "研究" && model.chosenGroup == research.uuid)
            model.draft = "  整理数据   "
            precondition(model.add() && model.visible(research.uuid).first?.title == "整理数据")
            let item = model.todos.first!
            model.move(item, to:.deferred)
            model.tab = .deferred
            precondition(model.visible(research.uuid).count == 1)
            model.check(item)
            precondition(item.status == .completed)
            precondition(model.completionSequence == 1)
            precondition(model.edit(item, title: "整理数据", groupID: research.uuid, state: .completed))
            model.check(item)
            precondition(item.status == .pending && model.completionSequence == 1)
            precondition(model.edit(item, title:"研究计划", groupID:research.uuid, state:.cancelled))
            precondition(model.saveGroup(research,text:"课题"))
            model.tab = .cancelled
            model.toggleGroup(research)
            precondition(model.isFolded(research) && item.title == "研究计划")
            precondition(model.errorMessage == nil)
        }
        do {
            let model = try TodoViewModel(directory: root, preferences: preferences)
            precondition(model.todos.count == 3 && model.groups.count == 5)
            let group = model.groups.last!
            precondition(group.title == "课题" && !model.isFolded(group))
            model.tab = .cancelled
            precondition(model.isFolded(group))
            let item = model.visible(group.uuid).first!
            model.move(item, to:.pending)
            model.remove(item)
            precondition(model.todos.count == 3)
            model.removeGroup(group)
            precondition(item.groupID == nil && model.groups.count == 4)
            for task in model.todos {
                model.move(task, to:.cancelled)
                model.remove(task)
            }
            precondition(model.todos.isEmpty && model.errorMessage == nil)
        }
        let final = try TodoViewModel(directory:root)
        let backup = try Data(contentsOf: path)
        precondition(final.todos.isEmpty && backup == oldData)
        let badDir = root.appending(path:"invalid")
        try fm.createDirectory(at: badDir, withIntermediateDirectories:true)
        let badFile = badDir.appending(path:"tasks.json")
        try Data("invalid".utf8).write(to:badFile)
        do {
            _ = try TodoViewModel(directory:badDir)
            fatalError("invalid legacy file should fail")
        } catch is DecodingError {}
        try oldData.write(to:badFile)
        let repaired = try TodoViewModel(directory:badDir)
        precondition(repaired.todos.count == 2)
        let clean = try TodoViewModel(directory:root.appending(path:"clean"))
        precondition(clean.todos.isEmpty && clean.groups.count == 4)
        try testClearing(at: root.appending(path: "clearing"))
        try testCountdowns(at: root.appending(path: "countdowns"))
        try testPausing(at: root.appending(path: "pausing"))
        try testOrdering(at: root.appending(path: "ordering"))
        try testFolding(at: root.appending(path: "folding"), preferences: preferences)
        try testSectionOrder(at: root.appending(path: "section-order"), preferences: preferences)
        print("PASS: new store, legacy migration, unique tasks, CRUD, four states, groups, reopen, no re-import, bad data recovery")
    }

    @MainActor private static func testSectionOrder(at directory: URL, preferences: UserDefaults) throws {
        let ungrouped = TodoSection.key(nil)
        let a: String, b: String, c: String
        let taskOrder: [UUID]
        do {
            let model = try TodoViewModel(directory: directory, preferences: preferences)
            let groups = model.groups
            a = groups[0].uuid.uuidString
            b = groups[1].uuid.uuidString
            c = groups[2].uuid.uuidString
            func add(_ group: TodoGroup?) -> TodoItem {
                model.chosenGroup = group?.uuid
                model.draft = "任务"
                precondition(model.add())
                return model.todos[0]
            }
            let pinned = add(groups[0])
            model.togglePin(pinned)
            _ = add(groups[0])
            let hidden = add(groups[1])
            _ = add(groups[2])
            _ = add(nil)
            for group in groups.prefix(3) { model.move(add(group), to: .deferred) }
            taskOrder = model.visible(groups[0].uuid).map(\.uuid)
            model.toggleGroup(groups[0])
            precondition(model.visibleSections.map(\.id) == [a, b, c, ungrouped])
            model.move(hidden, to: .deferred)
            precondition(!model.reorderSection(a, to: a) && !model.reorderSection(b, to: c))
            precondition(model.reorderSection(ungrouped, to: a))
            precondition(model.visibleSections.map(\.id) == [ungrouped, a, c])
            model.move(hidden, to: .pending)
            precondition(model.visibleSections.map(\.id) == [ungrouped, b, a, c])
            precondition(model.reorderSection(ungrouped, to: c))
            precondition(model.saveGroup(groups[0], text: "新名称"))
            precondition(model.visibleSections.map(\.id) == [b, a, c, ungrouped])
            model.tab = .deferred
            precondition(model.visibleSections.map(\.id) == [a, b, c])
            precondition(model.reorderSection(c, to: a))
        }
        let model = try TodoViewModel(directory: directory, preferences: preferences)
        precondition(model.visibleSections.map(\.id) == [b, a, c, ungrouped])
        precondition(model.isFolded(model.groups[0]))
        let tasks = model.visibleSections[1].items
        precondition(tasks.map(\.uuid) == taskOrder && tasks[0].isPinned)
        model.tab = .deferred
        precondition(model.visibleSections.map(\.id) == [c, a, b])
        model.removeGroup(model.groups[0])
        precondition(model.visibleSections.map(\.id) == [c, b, ungrouped])
        precondition(model.saveGroup(nil, text: "新分类"))
        let newID = model.chosenGroup!.uuidString
        model.draft = "新任务"
        precondition(model.add())
        precondition(model.visibleSections.map(\.id) == [b, c, newID, ungrouped])
        print("PASS: section order, hidden and ungrouped sections, tabs, restart, folds, pinned tasks, rename, delete and add")
    }

    @MainActor private static func testFolding(at directory: URL, preferences: UserDefaults) throws {
        do {
            let model = try TodoViewModel(directory: directory, preferences: preferences)
            let group = model.groups[0], other = model.groups[1]
            group.folded = true // 模拟升级前已收起的分类
            model.tab = .deferred
            model.toggleGroup(group)
            model.toggleGroup(other)
            precondition(model.saveGroup(group, text: "改名后"))
            for page in TodoStatus.allCases {
                model.tab = page
                precondition(model.isFolded(group) == (page != .deferred))
                precondition(model.isFolded(other) == (page == .deferred))
                precondition(!model.isFolded(nil))
                model.toggleGroup(nil)
            }

            // 从其他页添加任务，只展开「待办」中的目标分类。
            model.tab = .completed
            model.chosenGroup = group.uuid
            model.draft = "新任务"
            precondition(model.add() && model.tab == .pending && !model.isFolded(group))
            precondition(model.isFolded(nil))
            precondition(model.edit(model.todos[0], title: "编辑后", groupID: group.uuid, state: .cancelled))
            model.tab = .deferred
            model.chosenGroup = nil
            model.draft = "不分类任务"
            precondition(model.add() && model.tab == .pending && !model.isFolded(nil))
        }
        let model = try TodoViewModel(directory: directory, preferences: preferences)
        let group = model.groups[0]
        precondition(group.title == "改名后")
        for page in TodoStatus.allCases {
            model.tab = page
            precondition(model.isFolded(group) == (page == .completed || page == .cancelled))
            precondition(model.isFolded(model.groups[1]) == (page == .deferred))
            precondition(model.isFolded(nil) == (page != .pending))
        }
        model.tab = .cancelled
        model.removeGroup(group)
        precondition(!model.isFolded(nil))
        model.tab = .deferred
        precondition(model.isFolded(nil))
        print("PASS: independent group folds across four tabs, ungrouped, legacy state, rename, add, edit, reopen and delete")
    }

    @MainActor private static func testCountdowns(at directory: URL) throws {
        let start = Date(timeIntervalSinceReferenceDate: Date.now.timeIntervalSinceReferenceDate.rounded(.down))
        do {
            let model = try TodoViewModel(directory: directory)
            for _ in 0..<2 {
                model.draft = "同名计时任务"
                precondition(model.add())
            }
            let first = model.todos[0], second = model.todos[1]
            precondition(first.countdownSeconds == 25 * 60 && first.accumulatedSeconds == 0)
            for invalid in [-1, 0, 100 * 3600] {
                precondition(!model.setCountdown(first, seconds: invalid))
            }
            precondition(model.setCountdown(first, seconds: 60))
            model.startCountdown(first, at: start)
            model.startCountdown(second, at: start)
            model.startCountdown(first, at: start.addingTimeInterval(5))
            precondition(!model.setCountdown(first, seconds: 1))
            precondition(first.elapsed(at: start.addingTimeInterval(-1)) == 0)
            model.stopCountdown(first, at: start.addingTimeInterval(15.5))
            model.stopCountdown(first, at: start.addingTimeInterval(30))
            precondition(first.accumulatedSeconds == 15.5 && first.countdownStartedAt == nil)
            precondition(model.completionSequence == 0)
            precondition(second.elapsed(at: start.addingTimeInterval(30)) == 30)

            precondition(model.setCountdown(first, seconds: 10))
            model.startCountdown(first, at: start.addingTimeInterval(40))
            model.finishExpiredCountdowns(at: start.addingTimeInterval(49))
            precondition(first.countdownStartedAt != nil)
            model.finishExpiredCountdowns(at: start.addingTimeInterval(55))
            model.finishExpiredCountdowns(at: start.addingTimeInterval(56))
            precondition(model.completionSequence == 1)
            precondition(first.accumulatedSeconds == 25.5 && first.countdownStartedAt == nil)
            precondition(second.countdownStartedAt == start && second.accumulatedSeconds == 0)
            // 模拟退出后到期，下一次启动时应只补记一轮。
            model.startCountdown(first, at: start.addingTimeInterval(-120))
        }
        do {
            let model = try TodoViewModel(directory: directory)
            let first = model.todos[0], second = model.todos[1]
            precondition(first.countdownSeconds == 10 && first.accumulatedSeconds == 35.5)
            precondition(first.countdownStartedAt == nil && first.status == .pending)
            precondition(second.countdownStartedAt == start)
            precondition(model.edit(second, title: "改名", groupID: model.groups[0].uuid, state: .pending))
            precondition(second.countdownStartedAt == start)
            model.stopCountdown(second, at: start.addingTimeInterval(35))
            precondition(second.accumulatedSeconds == 35)
            for status in [TodoStatus.deferred, .completed, .cancelled] {
                model.startCountdown(first, at: start.addingTimeInterval(-5))
                let before = first.accumulatedSeconds
                model.move(first, to: status)
                precondition(first.countdownStartedAt == nil && first.accumulatedSeconds >= before + 5)
            }
            precondition(model.errorMessage == nil)
        }
        let reopened = try TodoViewModel(directory: directory)
        precondition(reopened.todos[1].accumulatedSeconds == 35 && reopened.todos[1].countdownStartedAt == nil)
        print("PASS: timer settings, independent runs, early stop, repeat, expiry, reopen and status changes")
    }

    @MainActor private static func testPausing(at directory: URL) throws {
        let start = Date(timeIntervalSinceReferenceDate: 700_000_000)
        func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }
        do {
            let model = try TodoViewModel(directory: directory)
            for name in ["并行任务", "暂停测试"] {
                model.draft = name
                precondition(model.add())
                precondition(model.setCountdown(model.todos[0], seconds: 60))
                model.startCountdown(model.todos[0], at: start)
            }
            let item = model.todos[0]
            model.pauseCountdown(item, at: at(10.5))
            model.pauseCountdown(item, at: at(20))
            precondition(item.countdownDeadline == nil && item.elapsed(at: at(80)) == 10.5)
            precondition(!model.setCountdown(item, seconds: 45))
            model.finishExpiredCountdowns(at: at(80))
            precondition(model.completionSequence == 1)
            precondition(model.todos[1].accumulatedSeconds == 60 && item.accumulatedSeconds == 0)
        }
        let model = try TodoViewModel(directory: directory)
        let item = model.todos[0]
        precondition(item.countdownPausedAt == at(10.5) && item.elapsed(at: .now) == 10.5)
        model.resumeCountdown(item, at: at(100))
        model.resumeCountdown(item, at: at(110))
        precondition(item.countdownDeadline == at(149.5))
        model.pauseCountdown(item, at: at(120))
        model.stopCountdown(item, at: at(200))
        precondition(item.accumulatedSeconds == 30.5 && item.countdownPausedAt == nil)
        precondition(model.completionSequence == 0)

        model.startCountdown(item, at: at(300))
        model.pauseCountdown(item, at: at(310))
        model.resumeCountdown(item, at: at(330))
        model.finishExpiredCountdowns(at: at(379))
        precondition(item.countdownStartedAt != nil)
        model.finishExpiredCountdowns(at: at(380))
        precondition(item.accumulatedSeconds == 90.5 && item.countdownStartedAt == nil)
        model.startCountdown(item, at: at(400))
        model.pauseCountdown(item, at: at(460))
        precondition(item.accumulatedSeconds == 150.5 && item.countdownPausedAt == nil)
        model.startCountdown(item, at: at(500))
        model.pauseCountdown(item, at: at(505))
        model.check(item)
        precondition(item.accumulatedSeconds == 155.5 && item.countdownPausedAt == nil)
        precondition(item.status == .completed && model.errorMessage == nil)
        print("PASS: pause, parallel timer, reopen, resume, stop while paused, expiry and completion")
    }

    @MainActor private static func testOrdering(at directory: URL) throws {
        let group: UUID
        let ids: [UUID]
        do {
            let model = try TodoViewModel(directory: directory)
            group = model.groups[0].uuid
            for name in ["甲", "乙", "暂缓", "另一分类", "丙", "丙"] {
                model.chosenGroup = name == "另一分类" ? nil : group
                model.draft = name
                precondition(model.add())
            }
            let other = model.visible(nil)[0]
            let hidden = model.visible(group)[2]
            model.move(hidden, to: .deferred)
            let preserved = [other.position, hidden.position]
            let rows = model.visible(group)
            ids = rows.map(\.uuid)
            model.startCountdown(rows[3])
            let start = rows[3].countdownStartedAt
            model.check(rows[1])
            precondition(!model.reorder(rows[0], to: other))
            precondition(!model.reorder(rows[0], to: hidden))
            precondition(!model.reorder(rows[0], to: rows[0]))
            precondition(model.reorder(rows[3], to: rows[0]))
            precondition(model.visible(group).map(\.uuid) == [ids[3], ids[0], ids[1], ids[2]])
            precondition(model.reorder(rows[0], to: rows[2]))
            precondition(model.visible(group).map(\.uuid) == [ids[3], ids[1], ids[2], ids[0]])
            model.togglePin(rows[2])
            model.togglePin(rows[0])
            precondition(model.visible(group).map(\.uuid) == [ids[0], ids[2], ids[3], ids[1]])
            precondition(!model.reorder(rows[0], to: rows[3]))
            precondition(model.reorder(rows[2], to: rows[0]))
            model.draft = "新任务"
            precondition(model.add())
            precondition([other.position, hidden.position] == preserved)
            precondition(model.canClear(rows[1]) && rows[3].countdownStartedAt == start)
            precondition(model.completionSequence == 1 && model.errorMessage == nil)
            precondition(Set(model.todos.map(\.position)).count == model.todos.count)
        }
        let model = try TodoViewModel(directory: directory)
        let rows = model.visible(group)
        precondition(rows.map(\.title) == ["乙", "丙", "新任务", "甲", "丙"])
        precondition(rows[0].isPinned && rows[1].isPinned && !rows[2].isPinned)
        model.togglePin(rows[0])
        model.togglePin(rows[1])
        precondition(model.visible(group).dropFirst().map(\.uuid) == [ids[3], ids[1], ids[2], ids[0]])
        precondition(model.visible(nil).map(\.title) == ["另一分类"])
        model.tab = .deferred
        precondition(model.visible(group).map(\.title) == ["暂缓"])
        print("PASS: reorder in both directions, pin, unpin, duplicate titles, separate groups, timer and reopen")
    }

    @MainActor private static func testClearing(at directory: URL) throws {
        do {
            let model = try TodoViewModel(directory: directory)
            let group = model.groups[0].uuid
            for title in ["不分类任务", "未完成", "任务甲", "任务乙", "任务丙"] {
                model.chosenGroup = title == "不分类任务" ? nil : group
                model.draft = title
                precondition(model.add())
            }
            let original = model.visible(group)
            model.check(original[0])
            model.check(original[0])
            precondition(!model.canClear(original[0]) && original[0].status == .pending)
            for item in original.prefix(3) { model.check(item) }
            model.check(model.visible(nil)[0])
            precondition(model.visible(group).map(\.uuid) == original.map(\.uuid))
            model.tab = .completed
            precondition(model.visible(group).count == 3 && model.visible(nil).count == 1)
            precondition(!model.canClear(original[0]))
        }
        do {
            let model = try TodoViewModel(directory: directory)
            let group = model.groups[0].uuid
            let rows = model.visible(group)
            precondition(rows.count == 4 && model.canClear(rows[1]))
            model.clearCompleted([rows[1]])
            precondition(model.visible(group).map(\.title) == ["任务丙", "任务甲", "未完成"])
            model.clearCompleted(model.visible(group))
            precondition(model.visible(group).map(\.title) == ["未完成"])
            precondition(model.visible(nil).count == 1 && model.canClear(model.visible(nil)[0]))
            model.move(rows[3], to: .deferred)
            model.tab = .deferred
            model.check(rows[3])
            precondition(model.visible(group).count == 1 && model.canClear(rows[3]))
            model.clearCompleted(model.visible(group))
            precondition(model.visible(group).isEmpty)
            model.tab = .pending
            precondition(model.todos.contains(where: { model.isVisible($0) }))
            model.clearCompleted(model.visible(nil))
            precondition(!model.todos.contains(where: { model.isVisible($0) }))
            precondition(model.errorMessage == nil)
        }
        let reopened = try TodoViewModel(directory: directory)
        precondition(!reopened.todos.contains(where: { reopened.isVisible($0) }))
        reopened.tab = .completed
        precondition(reopened.visible(nil).count == 1 && reopened.visible(reopened.groups[0].uuid).count == 4)
        reopened.check(reopened.visible(nil)[0])
        reopened.tab = .pending
        precondition(reopened.visible(nil).first?.status == .pending)
        print("PASS: check, undo, keep order, clear single/group, separate tabs, ungrouped, reopen and restore")
    }
}
