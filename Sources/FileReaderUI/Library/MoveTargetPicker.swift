import SwiftUI
import FileReaderCore

/// 「移动到」目标选择器。
///
/// 候选由 `FolderIndex` 生成，**自身与子孙在选择器数据源就被排除**，
/// 用户看不到、点不到非法目标；`FileOperator.move` 里还有一层兜底判断。
struct MoveTargetPicker: View {

    let libraryRoot: URL
    let movingURL: URL
    let currentDirectory: URL

    let onSelect: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var nodes: [FolderNode] = []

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
                nodes = FolderIndex.folders(in: libraryRoot, excluding: [movingURL])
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