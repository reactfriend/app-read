#if !os(macOS)
import SwiftUI
import PDFKit
import FileReaderCore

/// 批注列表（文档 §6.5）：按页列出全部批注，可跳转、可单条删除、可整体清空。
///
/// 只读 `document` 的批注集合，写操作一律走 `PDFAnnotationController`。
struct AnnotationListPanel: View {

    let document: PDFDocument
    let controller: PDFAnnotationController
    let onJump: (Int, CGRect) -> Void
    /// 删除批注后回传条数，供父视图累计「待保存 N 处」。
    var onEdit: (Int) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var pendingClear = false
    /// `PDFAnnotationController` 不是可观察对象，删除后要靠这个令牌让 `rows` 重算。
    @State private var revision = 0

    private struct Row: Identifiable {
        let id: ObjectIdentifier
        let pageIndex: Int
        let annotation: PDFAnnotation

        var title: String {
            switch annotation.type ?? "" {
            case PDFAnnotationSubtype.highlight.rawValue: return "高亮"
            case PDFAnnotationSubtype.underline.rawValue: return "下划线"
            case PDFAnnotationSubtype.strikeOut.rawValue: return "删除线"
            case PDFAnnotationSubtype.text.rawValue, PDFAnnotationSubtype.freeText.rawValue: return "评论"
            case PDFAnnotationSubtype.ink.rawValue: return "手绘"
            case PDFAnnotationSubtype.stamp.rawValue: return "签名"
            default: return "批注"
            }
        }

        var systemImage: String {
            switch title {
            case "高亮": return "highlighter"
            case "下划线": return "underline"
            case "删除线": return "strikethrough"
            case "评论": return "text.bubble"
            case "手绘": return "scribble"
            case "签名": return "signature"
            default: return "square.on.square"
            }
        }

        var detail: String {
            let text = annotation.contents?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? "第 \(pageIndex + 1) 页" : "第 \(pageIndex + 1) 页 · \(text)"
        }
    }

    private var rows: [Row] {
        _ = revision
        var result: [Row] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations {
                result.append(Row(
                    id: ObjectIdentifier(annotation),
                    pageIndex: index,
                    annotation: annotation
                ))
            }
        }
        return result
    }

    var body: some View {
        NavigationStack {
            Group {
                if !controller.isAnnotationDisplayEnabled {
                    ContentUnavailableView {
                        Label("批注已隐藏", systemImage: "eye.slash")
                    } description: {
                        Text("显示批注后才能查看和管理")
                    } actions: {
                        Button("显示批注") {
                            controller.setAnnotationsHidden(false)
                            revision += 1
                        }
                    }
                } else if rows.isEmpty {
                    ContentUnavailableView(
                        "还没有批注",
                        systemImage: "highlighter",
                        description: Text("在正文里划选文字，即可添加高亮、下划线、删除线或评论")
                    )
                } else {
                    List {
                        ForEach(rows) { row in
                            Button {
                                onJump(row.pageIndex, row.annotation.bounds)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: row.systemImage)
                                        .font(Tokens.textStyle(.body))
                                        .foregroundStyle(.tint)
                                        .frame(width: 28, alignment: .center)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(row.title)
                                            .font(Tokens.textStyle(.body))
                                        Text(row.detail)
                                            .font(Tokens.textStyle(.footnote))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .frame(minHeight: Tokens.minHitTarget)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("删除", role: .destructive) {
                                    let removed = controller.remove([row.annotation])
                                    revision += 1
                                    onEdit(removed)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("批注（\(rows.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("全部删除", role: .destructive) { pendingClear = true }
                        .disabled(rows.isEmpty)
                }
            }
            .confirmationDialog("删除全部批注？", isPresented: $pendingClear, titleVisibility: .visible) {
                Button("删除 \(rows.count) 处", role: .destructive) {
                    let removed = controller.remove(rows.map(\.annotation))
                    revision += 1
                    onEdit(removed)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后需要点「保存批注」才会写回文件，退出前还可以放弃")
            }
        }
    }
}

#endif