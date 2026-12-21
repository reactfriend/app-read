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
        NavigationStack {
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
            .navigationTitle("移动到")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .overlay {
                if nodes.isEmpty {
                    ProgressView()
                }
            }
            .task {
                nodes = FolderIndex.folders(in: libraryRoot, excluding: movingURLs)
            }
        }
    }

    private func row(_ node: FolderNode) -> some View {
        HStack(spacing: 8) {
            Image(systemName: node.depth == 0 ? "tray.full" : "folder")
                .foregroundStyle(.tint)
                .frame(width: 24, alignment: .center)

            Text(node.depth == 0 ? "文件库（根目录）" : node.name)
                .font(Tokens.textStyle(.body))
                .lineLimit(1)

            Spacer(minLength: 0)

            if PathRelation.normalizedPath(node.url) == PathRelation.normalizedPath(currentDirectory) {
                Text("当前位置")
                    .font(Tokens.textStyle(.footnote))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, CGFloat(node.depth) * 12)
        .frame(minHeight: Tokens.minHitTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(node.depth == 0 ? "文件库根目录" : node.name)
    }
}
#endif
