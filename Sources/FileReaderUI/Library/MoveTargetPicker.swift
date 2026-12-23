#if !os(macOS)
import SwiftUI
import FileReaderCore

/// 「移动到」目标选择器。
///
/// 候选由 `FolderIndex` 生成，**自身与子孙在选择器数据源就被排除**，
/// 用户看不到、点不到非法目标；`FileOperator.move` 里还有一层兜底判断。
struct MoveTargetPicker: View {

    let libraryRoot: URL
    /// 正在移动的项：多选批量移动时会有多个，全部要从候选里剔掉（含各自子孙）
    let movingURLs: [URL]
    let currentDirectory: URL

    let onSelect: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var nodes: [FolderNode] = []
    /// 候选算完之前不能把「空列表」当成「没有可移动目标」，否则一进来先闪一下空态（B31）
    @State private var isLoading = true

    init(
        libraryRoot: URL,
        movingURLs: [URL],
        currentDirectory: URL,
        onSelect: @escaping (URL) -> Void
    ) {
        self.libraryRoot = libraryRoot
        self.movingURLs = movingURLs
        self.currentDirectory = currentDirectory
        self.onSelect = onSelect
    }

    init(
        libraryRoot: URL,
        movingURL: URL,
        currentDirectory: URL,
        onSelect: @escaping (URL) -> Void
    ) {
        self.init(
            libraryRoot: libraryRoot,
            movingURLs: [movingURL],
            currentDirectory: currentDirectory,
            onSelect: onSelect
        )
    }

    var body: some View {
        FRSheetScaffold(title: "移动到") {
            List(nodes) { node in
                Button {
                    onSelect(node.url)
                    dismiss()
                } label: {
                    row(node)
                }
                .buttonStyle(.plain)
            }
            .listStyle(.insetGrouped)
            .overlay {
                if isLoading {
                    FRLoadingView()
                } else if nodes.isEmpty {
                    FREmptyState(
                        title: "没有可移动到的文件夹",
                        systemImage: "folder.badge.questionmark",
                        message: "除了它自己和它里面的文件夹，库里还没有别的去处。先新建一个文件夹再移动。"
                    )
                }
            }
            .task {
                nodes = FolderIndex.folders(in: libraryRoot, excluding: movingURLs)
                isLoading = false
            }
        }
    }

    private func row(_ node: FolderNode) -> some View {
        FRListRow(
            icon: node.depth == 0 ? "tray.full" : "folder",
            title: node.depth == 0 ? "文件库（根目录）" : node.name,
            trailingText: isCurrent(node) ? "当前位置" : nil,
            leadingInset: CGFloat(node.depth) * Tokens.Spacing.m,
            accessibilityLabel: node.depth == 0 ? "文件库根目录" : node.name
        )
    }

    private func isCurrent(_ node: FolderNode) -> Bool {
        PathRelation.normalizedPath(node.url) == PathRelation.normalizedPath(currentDirectory)
    }
}
#endif
