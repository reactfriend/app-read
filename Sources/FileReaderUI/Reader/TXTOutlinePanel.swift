#if !os(macOS)
import SwiftUI
import FileReaderCore

/// TXT 目录（需求：阅读器工具条要含「目录」）。
///
/// 纯文本没有书签结构，目录就按「页」列：每页一行，写页码 + 该页首句。
/// 为什么不做成侧边抽屉：单手在手机上够不到右侧边缘，整页列表点一行就跳，
/// 命中区还是标准的整行高度。
struct TXTOutlinePanel: View {

    /// 目录一行。`preview` 为空时（该页只有空白）只显示页码。
    struct Entry: Identifiable {
        let id: Int
        let page: Int
        let preview: String
    }

    let text: String
    let pageRanges: [NSRange]
    let currentPage: Int
    let onJump: (Int) -> Void

    @Environment(\.dismiss) private var dismiss

    /// 页码多时一次全量算摘要没必要：列表只渲染可见行，但摘要很便宜，
    /// 一页几十到几百页直接算完更快，也不必担心 `List` 复用时的重算抖动。
    private var entries: [Entry] {
        pageRanges.enumerated().map { page, range in
            Entry(
                id: page,
                page: page,
                preview: TextParagraphs.preview(in: text, range: range)
            )
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    FREmptyState(
                        title: "还没有分页",
                        systemImage: "list.bullet",
                        message: "正文还没有排版完成，稍等片刻再打开目录"
                    )
                } else {
                    List {
                        Section {
                            ForEach(entries) { entry in
                                Button {
                                    onJump(entry.page)
                                    dismiss()
                                } label: {
                                    FRListRow(
                                        icon: entry.page == currentPage ? "book.fill" : "doc.plaintext",
                                        title: "第 \(entry.page + 1) 页",
                                        subtitle: entry.preview.isEmpty ? "（本页没有可显示的正文）" : entry.preview,
                                        // 行内的「第 N 页」和工具条上的页码胶囊同名前缀，
                                        // 这里给整行一个独立标签，读屏和走查都能唯一命中
                                        accessibilityLabel: "目录第 \(entry.page + 1) 页"
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint(entry.page == currentPage ? "当前页" : "轻点跳到这一页")
                            }
                        } header: {
                            Text("共 \(entries.count) 页")
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
#endif
