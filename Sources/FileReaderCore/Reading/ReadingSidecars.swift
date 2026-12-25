import Foundation
import FileReaderPure

/// 阅读旁挂数据（书签 / EPUB 书签 / 画线）跟随文件改名、移动、删除。
///
/// 为什么单独有这一层：这三份数据都是「键 = 库内相对路径」的旁挂 JSON，
/// 而改名和移动发生在文件库里（`LibraryView`、`SettingsView`、回收站恢复、撤销），
/// 调用点很多。集中在 `SettingsStore` 的改名/清理入口里顺带做，
/// 比在十几个调用点各写一遍可靠——漏一处就是「改名后书签/画线全丢」。
///
/// 每次操作都从磁盘现开一份实例：store 是廉价的值语义包装（加载 → 改 → 原子写），
/// 阅读器里那份实例拿不到也没关系。
public enum ReadingSidecars {

    /// `oldPath` 是文件夹时连带整个子树。
    public static func rekey(
        from oldPath: String,
        to newPath: String,
        fileManager: FileManager = .default
    ) {
        guard !oldPath.isEmpty, !newPath.isEmpty, oldPath != newPath else { return }

        BookmarkStore(indexURL: BookmarkStore.defaultIndexURL(fileManager: fileManager), fileManager: fileManager)
            .rekey(from: oldPath, to: newPath)
        EpubBookmarkStore(indexURL: EpubBookmarkStore.defaultIndexURL(fileManager: fileManager), fileManager: fileManager)
            .rekey(from: oldPath, to: newPath)
        HighlightStore(indexURL: HighlightStore.defaultIndexURL(fileManager: fileManager), fileManager: fileManager)
            .rekey(from: oldPath, to: newPath)
    }

    /// 彻底删除（回收站 purge / 清空回收站）时清键。
    public static func remove(under path: String, fileManager: FileManager = .default) {
        guard !path.isEmpty else { return }

        BookmarkStore(indexURL: BookmarkStore.defaultIndexURL(fileManager: fileManager), fileManager: fileManager)
            .remove(under: path)
        EpubBookmarkStore(indexURL: EpubBookmarkStore.defaultIndexURL(fileManager: fileManager), fileManager: fileManager)
            .remove(under: path)
        HighlightStore(indexURL: HighlightStore.defaultIndexURL(fileManager: fileManager), fileManager: fileManager)
            .remove(under: path)
    }
}
