import Foundation

@main
struct StoreTests {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let path = root.appending(path: "tasks.json")
        let oldData = Data("""
        [{"id":"89197F03-E28D-4017-9417-DA96BBA932A2","title":"同名任务","done":false},
         {"id":"89197F03-E28D-4017-9417-DA96BBA932A3","title":"同名任务","done":true}]
        """.utf8)
        try oldData.write(to: path)
        do {
            let model = try TodoViewModel(directory: root)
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
            model.check(item)
            precondition(item.status == .pending)
            precondition(model.edit(item, title:"研究计划", groupID:research.uuid, state:.cancelled))
            precondition(model.saveGroup(research,text:"课题"))
            model.toggleGroup(research)
            precondition(research.folded && item.title == "研究计划")
            precondition(model.errorMessage == nil)
        }
        do {
            let model = try TodoViewModel(directory: root)
            precondition(model.todos.count == 3 && model.groups.count == 5)
            let group = model.groups.last!
            precondition(group.title == "课题" && group.folded)
            model.tab = .cancelled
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
        print("PASS: new store, legacy migration, unique tasks, CRUD, four states, groups, reopen, no re-import, bad data recovery")
    }
}
