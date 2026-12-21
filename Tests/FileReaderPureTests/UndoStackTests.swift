import Testing
import Foundation
@testable import FileReaderPure

@Suite("撤销栈")
struct UndoStackTests {

    @Test("后进先出：撤销取最新一条")
    func lifoOrder() {
        var stack = UndoStack<String>(limit: 10)
        stack.push("a")
        stack.push("b")
        #expect(stack.top == "b")
        #expect(stack.pop() == "b")
        #expect(stack.pop() == "a")
        #expect(stack.pop() == nil)
        #expect(stack.isEmpty)
    }

    @Test("超过上限丢最旧，上限保持 10 条")
    func dropsOldestBeyondLimit() {
        var stack = UndoStack<Int>(limit: ImportLimits.undoStackDepth)
        for value in 1...12 { stack.push(value) }
        #expect(stack.count == 10)
        #expect(stack.pop() == 12)
        var remaining: [Int] = []
        while let value = stack.pop() { remaining.append(value) }
        #expect(remaining == [11, 10, 9, 8, 7, 6, 5, 4, 3])
    }

    @Test("自定义上限按最近 N 条裁剪")
    func customLimit() {
        var stack = UndoStack<String>(limit: 3)
        for value in ["a", "b", "c", "d"] { stack.push(value) }
        #expect(stack.count == 3)
        #expect(stack.top == "d")
    }

    @Test("上限为 0 时不记录")
    func zeroLimitIgnoresPush() {
        var stack = UndoStack<String>(limit: 0)
        stack.push("a")
        #expect(stack.isEmpty)
        #expect(stack.top == nil)
    }

    @Test("负上限按 0 处理")
    func negativeLimitIsZero() {
        var stack = UndoStack<String>(limit: -5)
        stack.push("a")
        #expect(stack.isEmpty)
    }

    @Test("清空后不可撤销")
    func removeAllClears() {
        var stack = UndoStack<String>(limit: 10)
        stack.push("a")
        stack.removeAll()
        #expect(stack.isEmpty)
    }
}
