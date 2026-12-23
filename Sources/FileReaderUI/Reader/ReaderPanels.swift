#if !os(macOS)
import SwiftUI
import PDFKit
import FileReaderCore

/// 阅读器底部工具条的三个弹层：目录、搜索、书签（需求第 5 条）。
///
/// 单独成文件的原因：`PDFReaderView` 已经背着批注、手绘、加密、退出确认一堆状态，
/// 三个纯展示 + 单一回调的面板塞进去只会让那个文件更难改。

// MARK: - 目录

/// PDF 大纲。绝大多数正式文档有 `/Outlines`，扫描件往往没有——
/// 没有时退回页码列表，至少还能按页跳，不给一个空面板。
struct PDFOutlinePanel: View {

    let document: PDFDocument
    let onJump: (Int) -> Void

    @Environment(\.dismiss) private var dismiss

    private struct Entry: Identifiable {
        let id = UUID()
        let title: String
        let depth: Int
        let pageIndex: Int
    }

    private var entries: [Entry] {
        flatten(document.outlineRoot, depth: 0, document: document)
    }

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    List {
                        Section {
                            ForEach(0..<max(document.pageCount, 0), id: \.self) { index in
                                Button {
                                    onJump(index)
                                    dismiss()
                                } label: {
                                    HStack {
                                        Text("第 \(index + 1) 页")
                                        Spacer(minLength: 0)
                                    }
                                    .frame(minHeight: Tokens.minHitTarget)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        } header: {
                            Text("这份 PDF 没有目录，按页码跳转")
                        }
                    }
                } else {
                    List(entries) { entry in
                        Button {
                            onJump(entry.pageIndex)
                            dismiss()
                        } label: {
                            Text(entry.title)
                                .font(Tokens.textStyle(.body))
                                .padding(.leading, CGFloat(entry.depth) * 14)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, minHeight: Tokens.minHitTarget, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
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
        .presentationDetents([.medium, .large])
    }

    private func flatten(_ outline: PDFOutline?, depth: Int, document: PDFDocument) -> [Entry] {
        guard let outline else { return [] }
        var result: [Entry] = []
        for index in 0..<outline.numberOfChildren {
            guard let child = outline.child(at: index) else { continue }
            if let page = child.destination?.page {
                let pageIndex = document.index(for: page)
                let title = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty, pageIndex >= 0 {
                    result.append(Entry(title: title, depth: depth, pageIndex: pageIndex))
                }
            }
            // 子项一律展开：阅读器里再点一层层展开太费事，这里条目通常不多
            result.append(contentsOf: flatten(child, depth: depth + 1, document: document))
        }
        return result
    }
}

// MARK: - 搜索

/// 全文搜索：`PDFDocument.findString` 同步返回结果，输入停顿 250ms 再查，
/// 避免每敲一个字就全文扫一遍把输入卡住（与文件库搜索同一思路）。
struct PDFSearchPanel: View {

    let document: PDFDocument
    let onJump: (PDFSelection) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [PDFSelection] = []
    @State private var token = 0

    var body: some View {
        NavigationStack {
            Group {
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    FREmptyState(
                        title: "搜索这份 PDF",
                        systemImage: "magnifyingglass",
                        message: "输入关键词，命中结果按页列出，点一条跳到对应位置"
                    )
                } else if results.isEmpty {
                    FREmptyState(
                        title: "没有找到",
                        systemImage: "text.magnifyingglass",
                        message: "换个关键词试试；扫描件没有文字层，搜不到"
                    )
                } else {
                    List {
                        Section("\(results.count) 处命中") {
                            ForEach(results.indices, id: \.self) { index in
                                let selection = results[index]
                                Button {
                                    onJump(selection)
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: Tokens.Spacing.xxs) {
                                        Text(pageLabel(for: selection))
                                            .font(Tokens.textStyle(.caption))
                                            .foregroundStyle(Tokens.UI.secondaryLabel)
                                        Text(snippet(of: selection))
                                            .font(Tokens.textStyle(.body))
                                            .lineLimit(2)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: Tokens.minHitTarget, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "关键词")
            .onChange(of: query) { _, newValue in
                runSearch(newValue)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func pageLabel(for selection: PDFSelection) -> String {
        guard let page = selection.pages.first else { return "第 ? 页" }
        return "第 \(document.index(for: page) + 1) 页"
    }

    private func snippet(of selection: PDFSelection) -> String {
        let text = selection.string ?? ""
        let collapsed = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? "（无文字）" : collapsed
    }

    private func runSearch(_ raw: String) {
        let keyword = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        token &+= 1
        let current = token
        guard !keyword.isEmpty else {
            results = []
            return
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard current == token else { return }
            results = document.findString(keyword, withOptions: [.caseInsensitive])
        }
    }
}

// MARK: - 书签

/// 书签列表：点一条跳页，左滑删除；顶部显示当前页是否已加。
struct BookmarkPanel: View {

    let currentPage: Int
    let onJump: (Int) -> Void
    let onRemove: (Int) -> Void
    /// 加/取消当前页，返回最新页列表：落盘在父层（`BookmarkStore` 不是 ObservableObject），
    /// 面板拿返回值刷新自己，否则点完「加书签」列表不动（UI 走查实测）。
    let onToggleCurrent: () -> [Int]

    /// 面板自己持一份列表，才能在同一次弹层里即时反映增删。
    @State private var pages: [Int]

    @Environment(\.dismiss) private var dismiss

    init(
        pages: [Int],
        currentPage: Int,
        onJump: @escaping (Int) -> Void,
        onRemove: @escaping (Int) -> Void,
        onToggleCurrent: @escaping () -> [Int]
    ) {
        self.currentPage = currentPage
        self.onJump = onJump
        self.onRemove = onRemove
        self.onToggleCurrent = onToggleCurrent
        _pages = State(initialValue: pages)
    }

    private var currentBookmarked: Bool {
        pages.contains(currentPage)
    }

    var body: some View {
        NavigationStack {
            Group {
                if pages.isEmpty {
                    FREmptyState(
                        title: "还没有书签",
                        systemImage: "bookmark",
                        message: "点下方按钮把当前第 \(currentPage + 1) 页加为书签，以后从这里一键跳回"
                    )
                } else {
                    List {
                        ForEach(pages, id: \.self) { page in
                            Button {
                                onJump(page)
                                dismiss()
                            } label: {
                                FRListRow(
                                    icon: page == currentPage ? "bookmark.fill" : "bookmark",
                                    title: "第 \(page + 1) 页",
                                    trailingText: page == currentPage ? "当前页" : nil
                                )
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("删除", role: .destructive) {
                                    onRemove(page)
                                    pages.removeAll { $0 == page }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("书签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(currentBookmarked ? "移除当前页" : "加书签") {
                        pages = onToggleCurrent()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
#endif
