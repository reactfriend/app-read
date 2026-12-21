#if !os(macOS)
import Foundation
import Observation
import FileReaderCore

/// 文件库撤销（文档 §4.2：删除、移动、改名、新建文件夹各可撤销 10 条）。
///
/// 每条操作把「反向动作」包成闭包入栈：删除的反向是从 `.trash` 按条目恢复，
/// 移动/改名的反向是反向操作并把阅读记忆与文件级设置一起搬回来。
/// 顺序与上限由 `UndoStack` 保证（纯逻辑层已单测），这里只管执行与栈状态同步。
@MainActor
@Observable
public final class LibraryUndoStore {

    struct Entry {
        let title: String
        let perform: () throws -> String
    }

    /// 对外暴露成普通存储属性，保证 @Observable 一定能追到变化（工具条按钮要跟着出现/消失）
    public private(set) var canUndo = false
    public private(set) var nextTitle: String?

    private var stack = UndoStack<Entry>(limit: ImportLimits.undoStackDepth)

    public init() {}

    public func record(_ title: String, perform: @escaping () throws -> String) {
        stack.push(Entry(title: title, perform: perform))
        refresh()
    }

    /// 撤销一条。失败也把这条消耗掉：通常原因（文件已被手动恢复、目标被占用）
    /// 不会自愈，留着只会卡住栈顶、让更早的操作也撤不了。
    public func undo() -> Result<String, Error>? {
        guard let entry = stack.pop() else {
            refresh()
            return nil
        }
        refresh()
        do {
            return .success(try entry.perform())
        } catch {
            return .failure(error)
        }
    }

    public func removeAll() {
        stack.removeAll()
        refresh()
    }

    private func refresh() {
        canUndo = !stack.isEmpty
        nextTitle = stack.top?.title
    }
}
#endif
