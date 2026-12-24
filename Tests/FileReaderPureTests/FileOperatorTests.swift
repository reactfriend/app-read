import Testing
import Foundation
@testable import FileReaderPure

/// 文档 §4.1 / §5：重命名、移动、复制的命名与边界。
/// 只依赖 Foundation，可在非 macOS 环境执行。
struct FileOperatorTests {

    private func makeRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("op-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func writeFile(_ name: String, in directory: URL, text: String = "hello") throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    @discardableResult
    private func makeFolder(_ name: String, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - 重命名

    @Test func renameMovesFileAndKeepsContent() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("old.txt", in: root, text: "content")
        let renamed = try FileOperator(rootURL: root).rename(file, to: "new.txt")

        #expect(renamed.lastPathComponent == "new.txt")
        #expect(FileManager.default.fileExists(atPath: file.path) == false)
        let text = try String(contentsOf: renamed, encoding: .utf8)
        #expect(text == "content")
    }

    @Test func renameBlocksConflictCaseInsensitively() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("a.txt", in: root)
        try writeFile("B.TXT", in: root)

        // 大小写不敏感判重，且不覆盖对方
        #expect(throws: FileOperationError.nameConflict("b.txt")) {
            try FileOperator(rootURL: root).rename(file, to: "b.txt")
        }
        let kept = try String(contentsOf: root.appendingPathComponent("B.TXT"), encoding: .utf8)
        #expect(kept == "hello")
    }

    @Test func renameRejectsIllegalCharactersAndEmptyName() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("a.txt", in: root)
        let operatorUnderTest = FileOperator(rootURL: root)

        #expect {
            try operatorUnderTest.rename(file, to: "  ")
        } throws: { error in
            guard let opError = error as? FileOperationError else { return false }
            if case .invalidName = opError { return true }
            return false
        }

        #expect {
            try operatorUnderTest.rename(file, to: "a:b.txt")
        } throws: { error in
            guard let opError = error as? FileOperationError else { return false }
            if case .invalidName = opError { return true }
            return false
        }
    }

    @Test func renameAllowsExtensionChange() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("note.txt", in: root)
        let renamed = try FileOperator(rootURL: root).rename(file, to: "note.md")

        // 允许改后缀（风险提示由 UI 负责，不阻止）
        #expect(renamed.lastPathComponent == "note.md")
    }

    @Test func renameCaseOnlyWorks() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("report.txt", in: root)
        let renamed = try FileOperator(rootURL: root).rename(file, to: "Report.txt")

        #expect(renamed.lastPathComponent == "Report.txt")
    }

    // MARK: - 移动

    @Test func moveIntoFolderKeepsNameWhenFree() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("doc.pdf", in: root)
        let folder = try makeFolder("资料", in: root)

        let moved = try FileOperator(rootURL: root).move(file, into: folder)

        #expect(moved.lastPathComponent == "doc.pdf")
        #expect(moved.deletingLastPathComponent().lastPathComponent == "资料")
        #expect(FileManager.default.fileExists(atPath: file.path) == false)
    }

    @Test func moveAutoIncrementsOnConflict() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("doc.pdf", in: root, text: "mine")
        let folder = try makeFolder("资料", in: root)
        try writeFile("doc.pdf", in: folder, text: "theirs")

        let moved = try FileOperator(rootURL: root).move(file, into: folder)

        #expect(moved.lastPathComponent == "doc 1.pdf")
        let theirs = try String(contentsOf: folder.appendingPathComponent("doc.pdf"), encoding: .utf8)
        #expect(theirs == "theirs")
    }

    @Test func moveIntoItselfIsRejected() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = try makeFolder("A", in: root)
        #expect(throws: FileOperationError.destinationInsideSelf) {
            try FileOperator(rootURL: root).move(folder, into: folder)
        }
    }

    @Test func moveIntoDescendantIsRejected() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let outer = try makeFolder("外层", in: root)
        let inner = try makeFolder("内层", in: outer)

        #expect(throws: FileOperationError.destinationInsideSelf) {
            try FileOperator(rootURL: root).move(outer, into: inner)
        }
    }

    @Test func moveToSameParentIsNoOp() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("same.txt", in: root)
        let result = try FileOperator(rootURL: root).move(file, into: root)

        #expect(result == file)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// B33：根目录 30 项上限只在导入路径上有效时，这一条「移动到根目录」就能把它绕开。
    @Test func moveIntoFullRootIsRejected() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = try makeFolder("归档", in: root)
        let inside = try writeFile("doc.pdf", in: folder)
        // 根目录已有 1 个文件夹，再补到 30 项
        for index in 1..<ImportLimits.rootMaxItems {
            try writeFile("f\(index).txt", in: root)
        }

        #expect(throws: FileOperationError.self) {
            try FileOperator(rootURL: root).move(inside, into: root)
        }
        // 被拦下时文件必须原地不动
        #expect(FileManager.default.fileExists(atPath: inside.path))
    }

    @Test func moveIntoRootStillWorksBelowLimit() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = try makeFolder("归档", in: root)
        let inside = try writeFile("doc.pdf", in: folder)

        let moved = try FileOperator(rootURL: root).move(inside, into: root)
        #expect(moved.deletingLastPathComponent().path == root.path)
        #expect(moved.lastPathComponent == "doc.pdf")
    }

    /// 子文件夹没有项数上限，往文件夹里搬不该被根目录的 30 项挡住
    @Test func moveIntoSubfolderIgnoresRootLimit() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = try makeFolder("归档", in: root)
        for index in 1..<ImportLimits.rootMaxItems {
            try writeFile("f\(index).txt", in: root)
        }
        let inside = try makeFolder("子目录", in: folder)
        let file = try writeFile("doc.pdf", in: root)

        let moved = try FileOperator(rootURL: root).move(file, into: inside)
        #expect(moved.deletingLastPathComponent().lastPathComponent == "子目录")
    }

    // MARK: - 复制

    @Test func duplicateUsesCopySuffixThenIncrements() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("报告.pdf", in: root)
        let oper = FileOperator(rootURL: root)

        let first = try oper.duplicate(file)
        let second = try oper.duplicate(file)

        #expect(first.lastPathComponent == "报告 副本.pdf")
        #expect(second.lastPathComponent == "报告 副本 2.pdf")
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func duplicateRejectsFolder() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = try makeFolder("相册", in: root)
        #expect {
            try FileOperator(rootURL: root).duplicate(folder)
        } throws: { error in
            guard let opError = error as? FileOperationError else { return false }
            if case .notAFile = opError { return true }
            return false
        }
    }

    // MARK: - 路径关系

    @Test func pathRelationDetectsSelfAndDescendant() {
        let root = URL(fileURLWithPath: "/library", isDirectory: true)
        let child = root.appendingPathComponent("a/b", isDirectory: true)
        let neighbour = URL(fileURLWithPath: "/library/ab", isDirectory: true)

        #expect(PathRelation.isSameOrDescendant(root, of: root))
        #expect(PathRelation.isSameOrDescendant(child, of: root))
        // `/library/ab` 与 `/library/a` 前缀相近，但不是 `/library/a` 的子目录
        #expect(PathRelation.isSameOrDescendant(neighbour, of: root.appendingPathComponent("a", isDirectory: true)) == false)
        #expect(PathRelation.relativePath(of: child, in: root) == "a/b")
        #expect(PathRelation.relativePath(of: root, in: root) == "")
    }

    // MARK: - 文件夹树

    @Test func folderIndexExcludesSelfAndDescendants() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let a = try makeFolder("A", in: root)
        _ = try makeFolder("A1", in: a)
        _ = try makeFolder("B", in: root)
        _ = try writeFile("file.txt", in: root)

        let all = FolderIndex.folders(in: root)
        #expect(all.map(\.relativePath) == ["", "A", "A/A1", "B"])

        let movingA = FolderIndex.folders(in: root, excluding: [a])
        #expect(movingA.map(\.relativePath) == ["", "B"])
    }

    // MARK: - 信息面板

    @Test func itemInfoReadsLiveValues() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("sample.pdf", in: root, text: "12345")
        let folder = try makeFolder("图片", in: root)
        _ = try writeFile("x.png", in: folder)

        let fileInfo = FileItemInfoLoader.load(url: file, rootURL: root)
        #expect(fileInfo.name == "sample.pdf")
        #expect(fileInfo.kindDescription == "PDF 文档")
        #expect(fileInfo.byteSize == 5)
        #expect(fileInfo.childCount == nil)
        #expect(fileInfo.relativePath == "sample.pdf")

        let folderInfo = FileItemInfoLoader.load(url: folder, rootURL: root)
        #expect(folderInfo.kindDescription == "文件夹")
        #expect(folderInfo.childCount == 1)
        #expect(folderInfo.sizeDescription == nil)
    }
}