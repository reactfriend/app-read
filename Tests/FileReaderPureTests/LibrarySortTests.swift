import Testing
import Foundation
@testable import FileReaderPure

@Suite("文件库排序")
struct LibrarySortTests {

    private func entry(
        _ name: String,
        folder: Bool = false,
        modified: TimeInterval = 0,
        size: Int64 = 0
    ) -> LibrarySortEntry {
        LibrarySortEntry(
            name: name,
            isDirectory: folder,
            modifiedAt: Date(timeIntervalSince1970: modified),
            byteSize: size
        )
    }

    private func names(_ entries: [LibrarySortEntry], _ sort: LibrarySort) -> [String] {
        LibrarySorter.sorted(entries, by: sort, entry: { $0 }).map(\.name)
    }

    @Test("名称升序：数字感知，文件夹恒在前")
    func sortByNameNumeric() {
        let list = [
            entry("报告 10.pdf", modified: 1, size: 10),
            entry("文件夹B", folder: true, modified: 2),
            entry("报告 2.pdf", modified: 3, size: 30),
            entry("文件夹A", folder: true, modified: 4)
        ]
        #expect(names(list, LibrarySort(key: .name, ascending: true))
            == ["文件夹A", "文件夹B", "报告 2.pdf", "报告 10.pdf"])
    }

    @Test("名称降序：文件夹仍在前，段内反向")
    func sortByNameDescendingKeepsFoldersFirst() {
        let list = [
            entry("a.pdf"),
            entry("文件夹", folder: true),
            entry("b.pdf")
        ]
        #expect(names(list, LibrarySort(key: .name, ascending: false)) == ["文件夹", "b.pdf", "a.pdf"])
    }

    @Test("修改时间降序：新的在前")
    func sortByModifiedDescending() {
        let list = [
            entry("old.pdf", modified: 100),
            entry("new.pdf", modified: 300),
            entry("mid.pdf", modified: 200)
        ]
        #expect(names(list, LibrarySort(key: .modifiedAt, ascending: false)) == ["new.pdf", "mid.pdf", "old.pdf"])
    }

    @Test("大小升序：小的在前，同大小按名称兜底")
    func sortBySizeAscendingWithNameTieBreak() {
        let list = [
            entry("b.pdf", size: 20),
            entry("a.pdf", size: 20),
            entry("big.pdf", size: 90)
        ]
        #expect(names(list, LibrarySort(key: .size, ascending: true)) == ["a.pdf", "b.pdf", "big.pdf"])
    }

    @Test("文件与文件夹混合时，任何键都不会把文件排到文件夹前面")
    func foldersAlwaysFirst() {
        let list = [
            entry("folder", folder: true, modified: 0, size: 0),
            entry("file.pdf", modified: 999, size: 999)
        ]
        for key in LibrarySortKey.allCases {
            for ascending in [true, false] {
                #expect(names(list, LibrarySort(key: key, ascending: ascending)).first == "folder")
            }
        }
    }

    @Test("切换排序：同键翻转方向，换键用该键默认方向")
    func toggleBehavior() {
        let current = LibrarySort(key: .name, ascending: true)
        #expect(current.toggled(.name) == LibrarySort(key: .name, ascending: false))
        #expect(current.toggled(.modifiedAt) == LibrarySort(key: .modifiedAt, ascending: false))
        #expect(current.toggled(.size) == LibrarySort(key: .size, ascending: false))
    }
}
