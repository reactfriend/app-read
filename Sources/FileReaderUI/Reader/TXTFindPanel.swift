#if !os(macOS)
import SwiftUI
import FileReaderCore

/// TXT 全文搜索（文档 §9：全文搜索要覆盖 TXT）。
///
/// 结果按「命中的页」聚合：列出页码 + 该处前后文，点一条直接跳页。
/// 只在输入停顿后才扫全文（`Task.sleep` 去抖），否则每敲一个字都要在长文里找一遍。
struct TXTFindPanel: View {

    let text: String
    let pageRanges: [NSRange]
    let onJump: (Int) -> Void
    /// 打开时预填的关键词（U2 长按选句 →「在书内搜索」直接查这句）
    let seed: String

    init(
        text: String,
        pageRanges: [NSRange],
        seed: String = "",
        onJump: @escaping (Int) -> Void
    ) {
        self.text = text
        self.pageRanges = pageRanges
        self.seed = seed
        self.onJump = onJump
        _query = State(initialValue: seed)
    }

    /// 一条命中。不能写成 `private`：`scan` 是 `nonisolated static`、要在后台任务里被调，
    /// 返回类型若是私有类型，Swift 会要求把 `scan` 也降成私有（Xcode 直接编译失败）。
    struct Hit: Identifiable {
        let id: String
        let page: Int
        let snippet: String
    }

    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var hits: [Hit] = []
    @State private var isSearching = false
    @State private var searchedQuery = ""

    var body: some View {
        NavigationStack {
            Group {
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    FREmptyState(
                        title: "搜索全文",
                        systemImage: "magnifyingglass",
                        message: "输入关键词，命中位置会按页列出来，点一条直接跳过去"
                    )
                } else if isSearching {
                    FRLoadingView(title: "正在搜索…")
                } else if hits.isEmpty {
                    FREmptyState(
                        title: "没有找到",
                        systemImage: "magnifyingglass",
                        message: "「\(searchedQuery)」在这份文件里没有出现"
                    )
                } else {
                    List {
                        Section {
                            ForEach(hits) { hit in
                                Button {
                                    onJump(hit.page)
                                    dismiss()
                                } label: {
                                    FRListRow(
                                        icon: "doc.plaintext",
                                        title: "第 \(hit.page + 1) 页",
                                        subtitle: hit.snippet
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        } header: {
                            Text("\(hits.count) 处命中")
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索全文")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task(id: query) { await search() }
        }
    }

    /// 去抖 + 后台扫描：长文里每敲一个字就同步扫一遍会把键盘卡住。
    private func search() async {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            hits = []
            isSearching = false
            return
        }
        isSearching = true
        // 停下来 250ms 才真扫
        try? await Task.sleep(nanoseconds: 250_000_000)
        guard !Task.isCancelled else { return }

        let snapshot = text
        let ranges = pageRanges
        let found = await Task.detached(priority: .userInitiated) {
            Self.scan(text: snapshot, ranges: ranges, keyword: keyword)
        }.value
        guard !Task.isCancelled else { return }

        hits = found
        searchedQuery = keyword
        isSearching = false
    }

    /// 逐页找命中，每页最多留一处（同一页命中多次只跳一次就够，列表再长也没意义）。
    nonisolated static func scan(text: String, ranges: [NSRange], keyword: String) -> [Hit] {
        let source = text as NSString
        guard source.length > 0 else { return [] }
        var results: [Hit] = []

        for (page, range) in ranges.enumerated() {
            let window = NSIntersectionRange(range, NSRange(location: 0, length: source.length))
            guard window.length > 0 else { continue }
            let found = source.range(
                of: keyword,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: window
            )
            guard found.location != NSNotFound else { continue }

            // 命中处前后各留 18 个字符，够看出「这句在讲什么」
            let contextStart = max(window.location, found.location - 18)
            let contextEnd = min(window.location + window.length, found.location + found.length + 18)
            let snippet = source
                .substring(with: NSRange(location: contextStart, length: contextEnd - contextStart))
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            results.append(Hit(id: "\(page)-\(found.location)", page: page, snippet: snippet))
            if results.count >= 100 { break }
        }
        return results
    }
}
#endif
