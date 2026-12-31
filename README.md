# MiniTodo · 玻璃清单 2.0

这份 macOS 工程可在 VS Code 或 Xcode 中直接构建。要求 macOS 14 或更高版本。随附的应用使用本地签名，适用于 Apple 芯片的 Mac。没有外部软件包、账号或网络服务。

## 运行

1. 如果旧版正在运行，在旧版按 ⌘Q 退出。新版和旧版使用同一个应用标识。
2. 在 VS Code 中选择「文件 → 打开文件夹」，打开本目录。左侧应能同时看到 Sources、.vscode 和 MiniTodo.xcodeproj。
3. 按 ⇧⌘B，等待编译结束，应用会自动打开。修改源码后先退出运行中的 MiniTodo，再按同样的快捷键。
4. 只想试用也可以直接打开本目录的 MiniTodo.app。下载版没有经过 Apple 公证。如果系统阻止打开，请按上面的步骤从源码构建。

## 日常操作

| 操作 | 方法 |
| --- | --- |
| 收起 | 点右上角的 ↗，或按 ⌘M |
| 展开 | 点圆形 M，或点 Dock 中的应用图标 |
| 移动 | 拖动顶部日期区域或收起后的圆点，位置会记住 |
| 置顶 | 展开后从左上角的「…」切换「清单置顶」。小圆点始终置顶 |
| 添加 | 底部选择分类、输入文字，按回车或点加号。新任务都进入待办 |
| 分类 | 点击分类名展开和折叠。可从底部下拉菜单新建分类，左上角菜单可重命名和删除分类 |
| 完成 | 在待办或暂缓页勾选任务，任务会留在原位，同时出现在已完成页。再次点击对勾可恢复为待办 |
| 清除已完成 | 点击任务右侧的归档图标清除单条，或点击分类名旁的「清除已完成」清除本分类在当前页的所有已勾选任务。清除后仍可在已完成页查看和恢复 |
| 暂缓 | 指向任务，点击暂停符号。暂缓页里的播放符号可恢复到待办 |
| 编辑 | 双击文字。右键菜单也可以改分类和状态 |
| 取消 | 点任务右侧的 ×。到已取消页可恢复，或点垃圾桶并二次确认后永久删除 |
| 退出 | 按 ⌘Q 或使用左上角菜单。⌘W 只收起清单 |

内置 work、life、学习和健身分类。没有任务的分类会隐藏，可从底部菜单选择。日期显示今天的日期，清单跨天保留。收起时会保留输入和页面，退出应用前请先保存未提交的文字。

## 本地数据

首次运行会自动从 ~/Library/Application Support/MiniTodo/tasks.json 导入旧任务及完成状态，放入“不分类”。旧文件原样保留。导入只执行一次，此后以同一目录下的 SwiftData 数据库 MiniTodo.store 为准。两个版本不会互相同步。备份时请先退出应用，再复制整个 MiniTodo 数据目录，包括数据库的辅助文件。应用不会写入示例任务。

## 代码结构

- Sources/Models.swift 定义 SwiftData 模型和一次性导入。
- Sources/TodoViewModel.swift 负责状态、分类和持久化。
- Sources/Board.swift 与 Sources/TaskLine.swift 定义 SwiftUI 视图。
- Sources/MiniTodoApp.swift 管理 AppKit 窗口、快捷键、置顶、移动与收起。

在本目录的终端执行以下命令测试本地存储。测试使用临时目录。

```sh
testdir="$(mktemp -d)"
xcrun swiftc Sources/Models.swift Sources/TodoViewModel.swift Tests/StoreTests.swift -o "$testdir/check" && "$testdir/check"
```
