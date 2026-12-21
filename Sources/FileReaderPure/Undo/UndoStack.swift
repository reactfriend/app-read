import Foundation

/// 有界后进先出栈（文档 §4.2：撤销 10 条）。
///
/// 只负责容量与顺序，不关心元素是什么：UI 层把「反向操作」包成元素，
/// 纯逻辑层保证「最多 10 条、超出丢最旧、撤销取最新」这三条可测规则。
public struct UndoStack<Element> {

    public let limit: Int
    private var storage: [Element] = []

    public init(limit: Int = ImportLimits.undoStackDepth) {
        self.limit = max(0, limit)
    }

    public var count: Int { storage.count }

    public var isEmpty: Bool { storage.isEmpty }

    public var top: Element? { storage.last }

    /// 入栈；超过上限时丢弃最早的一条。`limit == 0` 视为不记录。
    public mutating func push(_ element: Element) {
        guard limit > 0 else { return }
        storage.append(element)
        if storage.count > limit {
            storage.removeFirst(storage.count - limit)
        }
    }

    @discardableResult
    public mutating func pop() -> Element? {
        storage.popLast()
    }

    public mutating func removeAll() {
        storage.removeAll()
    }
}
