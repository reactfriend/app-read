import Testing
import Foundation
@testable import FileReaderPure

@Suite("文件级设置键")
struct SettingsScopeTests {

    private let root = URL(fileURLWithPath: "/tmp/lib", isDirectory: true)

    @Test("库内文件算出相对键，根与库外返回空")
    func keyOutsideRootIsEmpty() {
        #expect(SettingsScope.key(for: root.appendingPathComponent("报告/年报.pdf"), in: root) == "报告/年报.pdf")
        #expect(SettingsScope.key(for: root, in: root) == "")
        #expect(SettingsScope.key(for: URL(fileURLWithPath: "/tmp/other/a.pdf"), in: root) == "")
    }

    @Test("迁移：绝对键折成相对键，相对键保持，库外键丢弃")
    func migrateAbsoluteKeys() {
        let mapping = SettingsScope.migratedKeys(
            from: [
                "/tmp/lib/报告/年报.pdf",
                "笔记/日记.pdf",
                "/tmp/outside/x.pdf"
            ],
            root: root
        )
        #expect(mapping["/tmp/lib/报告/年报.pdf"] == "报告/年报.pdf")
        #expect(mapping["笔记/日记.pdf"] == "笔记/日记.pdf")
        #expect(mapping["/tmp/outside/x.pdf"] == nil)
        #expect(mapping.count == 2)
    }

    @Test("改名搬迁自身键，文件夹连子树一起改")
    func rekeyMovesSubtree() {
        let mapping = SettingsScope.rekeyed(
            ["报告/a.pdf", "报告/子/b.pdf", "笔记/c.pdf"],
            from: "报告",
            to: "资料"
        )
        #expect(mapping["报告/a.pdf"] == "资料/a.pdf")
        #expect(mapping["报告/子/b.pdf"] == "资料/子/b.pdf")
        #expect(mapping["笔记/c.pdf"] == nil)
        #expect(mapping.count == 2)
    }

    @Test("改名搬迁单个文件")
    func rekeyMovesSingleFile() {
        let mapping = SettingsScope.rekeyed(["报告/a.pdf"], from: "报告/a.pdf", to: "报告/b.pdf")
        #expect(mapping == ["报告/a.pdf": "报告/b.pdf"])
    }

    @Test("键未变或任一侧为空时不动")
    func rekeyNoop() {
        #expect(SettingsScope.rekeyed(["a"], from: "a", to: "a").isEmpty)
        #expect(SettingsScope.rekeyed(["a"], from: "", to: "b").isEmpty)
        #expect(SettingsScope.rekeyed(["a"], from: "a", to: "").isEmpty)
    }

    @Test("清理：自身与子树都要清，前缀相同但不是子树的键不能误删")
    func removalCoversSubtreeOnly() {
        let doomed = SettingsScope.keysToRemove(
            under: "报告",
            in: ["报告", "报告/a.pdf", "报告/子/b.pdf", "报告2/c.pdf", "笔记/d.pdf"]
        )
        #expect(Set(doomed) == ["报告", "报告/a.pdf", "报告/子/b.pdf"])
    }

    @Test("空基键不清任何键")
    func removalOfEmptyBaseIsNoop() {
        #expect(SettingsScope.keysToRemove(under: "", in: ["a/b.pdf"]).isEmpty)
    }
}
