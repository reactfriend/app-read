# FileReader Bug 清单

- 基线：`b54a3bb`（工作区 clean，含拆分后的 `FileReaderPure` 层）
- 取证方式：源码逐处走查（行号可回到原文件核对）+ Windows 本机 `swift test` 纯逻辑层 71 例实跑
- 未覆盖：UI 层未在 iOS 真机/模拟器运行（本机无 Xcode）。标 ⚠️ 的条目属「代码级可判定、未实机复现」，其余均可由现有单测或纯逻辑层补测验证
- 分级：**P0** 数据丢失或核心承诺失效；**P1** 用户可感知的流程断裂；**P2** 边界、健壮性与体验瑕疵
- 复查（2026-12-22）：逐文件静态读码，新增 **B24–B36**（见「C2. 静态复查新增」）。条目本身是代码级判定；其中 **B24/B25/B26/B29 已在当天晚间修完，并由 GitHub Actions macOS runner 的 `swift test`（含新增 4 条批注往返用例）实跑验证**，不再是「待确认」。

## 修复进度（2026-12-21）

按优先级先做 P0，全部落码；纯逻辑层用临时目录实测，UI 层受 Windows 无 iOS SDK 限制，只做到语法解析。

| 编号 | 状态 | 代码位置 | 验证 |
|---|---|---|---|
| B01 | 已修 | `TrashStore.moveToTrash` 改为「先写清单 → 再搬文件 → 失败回滚」 | 纯层实测：`moveFailureRollsBackManifestAndKeepsFile` |
| B02 | 已修 | `TrashStore.load` 的 `.missing` / `.corrupt` 分支改为按文件名重建，不再清空 | 纯层实测：`missingManifestRebuildsEntriesInsteadOfDeletingFiles`、`corruptManifestIsBackedUpInsteadOfSweepingFiles` |
| B03 | 已修 | `PDFKitRepresentable` 增 `initialPageIndex`；`PDFReaderView.load` 读 `progress(for:)` 并夹取范围 | 源码 + 语法解析，未编译/未实机 |
| B04 | 已修 | `LibraryView` 删除不再级联；`reconcile` 支持 `preserving:`；过期清理才级联 | 源码 + 语法解析，未编译/未实机 |
| B05 | 已修 | `LibraryStore.importFiles` 改为后台复制 + `isImporting` 进度；安全作用域覆盖整段复制 | 源码 + 语法解析，未编译/未实机 |
| B23 | 已修（并入 B05） | 体积读取回退到 `totalFileAllocatedSize`，复制后再按落盘字节复核 | 未单测（依赖 UI 层） |
| B06 | 已修 | 工具条「标记」菜单 →「手绘」；`InkHostingPDFView` 顶层捕获层采点，按页坐标调 `addInk` | 源码 + 语法解析，未编译/未实机 |
| B07 | 已修 | 「标记」菜单 →「手写签名」；`SignaturePadView` 归一化笔画渲染 600×220 PNG，插入当前页右下角 | 源码 + 语法解析，未编译/未实机 |
| B17 | 已修 | `load` 判 `isLocked` → `PasswordPromptView` → `unlock(withPassword:)` 后继续 `activate` | 源码 + 语法解析，未编译/未实机 |
| B08 | 已修 | 键改库内相对路径；启动时迁移旧的绝对键；改名/移动 `rekey`；purge/清空 `removeOverrides` | 纯层实测（`SettingsScope` 7 例）；UI 侧接线仅语法解析 |
| B09 | 已修 | 导入前 `conflictingNames` 查同层重名 → 弹「替换 / 保留两者」；替换先落临时文件复核体积，再 `replaceItemAt` 原子替换（不动源文件） | 源码 + 语法解析，未编译/未实机 |
| B12 | 已修 | 排序下沉 `LibrarySorter`（文件夹恒前、数字感知、同键翻转方向），库工具条切换并写 UserDefaults | **纯层实测 6 例**；UI 侧接线仅语法解析 |
| B13 | 已修 | `UndoStack` 纯逻辑（10 条上限）；库操作记录反向动作：删除按回收站条目恢复、移动/改名反向操作并搬回阅读记忆与文件级设置、新建文件夹移入回收站；工具条按栈顶出现「撤销」 | **纯层实测 6 例**；UI 侧接线仅语法解析 |
| B10 | 已修 | 纯层 `LibrarySearch`（文件名大小写/变音符不敏感、内容命中取 24 字上下文片段、上限 300）；`LibraryStore.search` 从库根向下遍历，内容覆盖纯文本与 PDF 前 8 页；根页 `.searchable` + 结果行显示位置与片段，文件夹可继续下钻 | **纯层实测 11 例**；搜索结果 UI 仅语法解析 |
| B16 | 已修 | `ImportLimits.rootMaxItems = 30` + `validateRootItems`；根目录导入（替换同名不占额度）与新建文件夹都先校验，超限提示「请先新建文件夹把文件归档」 | **纯层实测 4 例**；UI 侧接线仅语法解析 |
| B11 | 已修 | 纯层 `LibrarySelection`（集合 + 方向无关区间）与 `BatchNaming`（前缀-序号、补零、保留扩展名、避开重名）；选择模式下文件夹与文件平铺成同一列表，点选 / 滑过连续选择（6pt 阈值启动，与点按互不重复切换）；底部批量条删除/移动/复制/分享/重命名，删除与移动整批合成一条撤销 | **纯层实测 13 例**（多选 6 + 批量命名 7）；选择 UI 仅语法解析 |
| B14 | 已修（依赖已接入） | 接入 ZIPFoundation 0.9.21（MIT；conditional 依赖只在 macOS 分支）；纯层 `ArchiveExtraction`负责落点目录命名、`__MACOSX`/资源叉过滤、zip-slip 校验、失败清理范围与文案；Core `ArchiveService.unzip` 走 `Progress` 可取消，失败/取消只回收本次新建目录；文件长按菜单按路由出现「解压到当前文件夹」，解压中显示进度浮层与取消 | **纯层实测 8 例**；`ZIPFoundation` 编译与真实解包**未验证**（Windows 无法编译该依赖），仅 `swift package dump-package` 与语法解析通过 |
| B15 | 已修 | 纯层 `InboxIntake`（`收件箱` 幂等创建、同名占位拒建、逐项收件、重名递增、批内同名递增、超 500MB/文件夹/来源丢失拒收、来源已在收件箱则跳过、批上限 200）；UI `InboxStore` 承接 `onOpenURL`（后台复制 + 安全作用域覆盖全周期）并写 `收件箱`，根页收到后刷新与提示条；启动序列按 §4.4 加「确保收件箱存在」；`project.yml` 补齐文档类型与 `LSSupportsOpeningDocumentsInPlace` | **纯层实测 14 例 + harness 8 项**；`onOpenURL` 实际投递链条**未验证**（需 iOS 真机/模拟器） |
| B18（EPUB 部分） | 已修（引擎未实机验证） | `FileRoute` 拆出 `.epub`；新增 iOS-only 子包 `Packages/FileReaderEPUB`（Readium 3.11.1，BSD-3），经 `EpubReaderFactory` 注册进 `ReaderView`，未注册时给「引擎未加载」而不是崩；纯层 `EpubLocation` 管续读校验（JSON 带 `href`、≤8KB、坏数据退回比例）、`EpubStyle` 管五主题/字号/边距 → `EPUBPreferences`；`RecentFile` 增 `epubLocatorJSON`/`totalProgression`，「最近阅读」按百分比显示；顶栏含目录（`manifest.tableOfContents` 两层）；`ReaderSettingsPanel` 升为公共组件，EPUB 复用并多一行字体 | **纯层实测 11 例 + harness 11 项**；Readium 只支持 iOS，本机**无法编译**，子包与 Xcode 工程仅语法解析 |

收件箱的四条口径（写进文档，不是遗漏）：

- **收件箱是系统容器，不占用户的 30 项额度**：根目录上限只数用户自己的项，否则用户实际只能放 29 项。
- **`收件箱` 位置被同名文件占着时不改名、不删除**，直接报错让用户处理——那是用户的东西，系统不替用户做主。
- **来源本身就在收件箱里时跳过**，不复制第二份；否则每次从收件箱打开文件都会越堆越多。
- **只收文件，拒收文件夹**；外部文件名先收敛成合法名称（去非法字符、压空白、截 80 字），再按同层已有名称递增。

多选与批量的三条口径（写进文档，不是遗漏）：

- **批量复制、批量重命名只作用于文件**：文件夹不参与复制（文档 §4.5）；文件夹改名会牵动整棵子树的路径与设置键，不做隐式批量，需要时逐项改。
- **批量删除、批量移动各合成一条撤销**：撤销一次把这一批整体恢复/移回；撤销记录里逐项失败只计数，不阻断其余项。
- 选择模式下重读目录不会自动丢弃已消失的行，退出选择即清空；批量操作开始前都以当前选中项的快照执行。

搜索的内容匹配只覆盖纯文本（txt/md/rst/csv/json/html 等）与 PDF；Office、ZIP、EPUB 只按文件名命中——它们要么需要重量级解析，要么本就没有稳定的文本层，写进文档而不是假装支持。PDF 只抽前 8 页，超过 20MB 的文件跳过内容搜索。

撤销的一条在失败时直接消耗，不放回栈顶：常见原因（文件已被手动恢复、原名被占用）不会自愈，留着会卡住更早的操作。删除的撤销依赖 `.trash` 里的条目，若用户先在回收站里彻底删除或清空，再点撤销会提示「文件已不在回收站」。

替换同名文件后阅读进度与文件级设置保留在原来的路径键上：新内容页数变小时进度由 `PDFReaderView` 夹取到有效页，不会越界；若用户希望「换书即从第 1 页读」，需要另立规则，当前按「同一路径视为同一本书」处理。

同时修 `SignaturePDFAnnotation.draw`：PDF 坐标 y 轴向上，原实现未翻转 CGImage，签名会上下颠倒。B06 的手绘是矢量描边，不受此影响。


同时新增孤儿清扫宽限期 60 秒：`sweepOrphans` 只清创建超过宽限期的无主文件，给写清单/搬文件之间的中断留回滚窗口。


---

## A. 数据安全（P0）

### B01 回收站「先移文件、后写清单」，写清单失败即永久删除

- 位置：`Sources/FileReaderPure/Trash/TrashStore.swift:153-176`、`:321-332`、`:366-378`
- 事实：第 154 行先 `moveItem` 把文件搬进 `.trash`，第 175 行才 `persist(entries)`。`persist` 失败会抛 `.moveFailed`（:372 / :377）。
- 后果：此时文件已离开原位置，却不在清单里；`LibraryView` 收到错误只弹「移入回收站失败」，用户以为没删成，实际文件已经不在原处。下一次 `load()`（打开回收站或下次启动）走 `sweepOrphans`，把这个「孤儿」直接 `removeItem` —— **本该保留 30 天的文件被瞬间真删**。
- 同源风险：进程在 154 与 175 之间被杀（后台被系统回收、崩溃）也落到同一状态。
- 修法：
  1. 先 `persist` 一条 pending 条目（`storedName` 已定），再 `moveItem`；失败则删条目回滚。
  2. `sweepOrphans` 加宽限期：只清理 `contentModificationDate` 早于 60 秒的文件，给崩溃窗口留缓冲。
  3. `persist` 失败时至少要尝试 `moveItem` 搬回原路径，并如实提示。

### B02 `manifest.json` 丢失 = 整个回收站被清空

- 位置：`TrashStore.swift:98-102`
- 事实：`load()` 遇到 `.missing` 直接 `sweepOrphans(known: [])`，等于删掉 `.trash` 下所有非 `manifest*` 文件。
- 后果：清单文件被误删、备份恢复只回来一半、或 B01 的写入失败导致清单迟迟没生成时，用户所有待恢复文件一次性真删，且没有任何提示。
- 修法：清单缺失时**不清扫**，改为扫描目录、按 `UUID_原名` 反推条目重建清单（`originalRelativePath` 未知就先落到根目录，UI 标「原位置未知」）。清扫只应发生在清单完好、能确认哪些是孤儿时。

### B03 续读不生效：进度只写不读

- 位置：`Sources/FileReaderUI/Reader/PDFKitRepresentable.swift:17-27`、`Sources/FileReaderUI/Reader/PDFReaderView.swift:349`
- 事实：`PDFKitRepresentable` 的入参只有 `document / mode / background / clearSelectionToken / jump`，**没有初始页**；`load` 里只调 `markOpened(pageCount:)`，不读 `lastPageIndex` 去 `go(to:)`。
- 后果：最近阅读能显示「第 N 页」，点进去永远从第 1 页开始；`ReaderSessionStore` 存的进度成了只写不读的死数据。
- 修法：`PDFKitRepresentable` 增 `initialPageIndex`，`makeUIView` 里 `view.go(to:)` 后再 `layoutDocumentView()`；coordinator 的「首次回调不记录」基线改成初始页，避免刚打开就把进度重置成 0。

### B04 删除即抹掉阅读进度与待保存标记（违反 §4.4）

- 位置：`Sources/FileReaderUI/Library/LibraryView.swift`（删除分支调 `PersistenceCascade.remove`）
- 事实：走「移入回收站」路径时同步把 SwiftData 的最近阅读记录和 `PendingAnnotationSync` 一起删掉。
- 后果：规格 §4.4 明确「只有彻底删除才级联」，现在删进回收站就丢进度。恢复文件后进度、待保存标记都回不来，用户会认为「恢复」是假的。
- 修法：移入回收站不动持久化记录；`purge` 单条、`purgeAll`、`purgeExpired` 三处才级联删除。`PersistenceCascade.reconcile` 已经按「文件是否存在」对账，文件在 `.trash` 里也不会被误清（`.trash` 是隐藏目录，不在库扫描范围内）。

### B05 大文件导入同步阻塞主线程

- 位置：`Sources/FileReaderUI/State/LibraryStore.swift:107-154`
- 事实：`importFiles` 在调用线程（主线程）里同步做体积校验、空间预检、`copyItem`、逐个入库，多选 200 项 × 500MB 时主线程持续无响应。
- 后果：界面冻结、转圈不动；超过系统阈值会被 watchdog 以 `0x8badf00d` 杀掉，且杀掉时可能留下半个文件。规格 §5 要求导入有进度，现在没有。
- 修法：复制放到 `Task.detached`（或 `DispatchQueue` 串行队列），主线程只更新进度与结果；`startAccessingSecurityScopedResource` 必须在整个复制周期内有效，不能在进入异步前就 `stop`。

---

## B. 关键功能缺口（P1）

### B06 手绘没有入口

- 位置：`Sources/FileReaderCore/PDF/PDFAnnotationController.swift:113`（`addInk`）、`Sources/FileReaderUI/Reader/AnnotationToolbar.swift:32-42`
- 事实：Controller 实现了 `addInk(...)`，工具条只有高亮 / 下划线 / 删除线 / 评论四个按钮，全仓库无调用点。
- 影响：规格 §6.2 的手绘批注是「有实现、用户摸不到」。
- 修法：工具条加「手绘」，进入画笔态后由 `PDFView` 上的 `UIPanGestureRecognizer` 采集路径点，交给 `addInk`。

### B07 签名没有入口

- 位置：同上，`addSignature`（`:145`）
- 事实：签名图层的插入能力已实现，UI 无任何按钮或面板。
- 修法：工具条加「签名」，先做手写签名画板（`PKCanvasView` 或自绘 Path），确认后调 `addSignature`。

### B08 文件级显示设置改名/移动即丢失

- 位置：`Sources/FileReaderUI/State/SettingsStore.swift:24-55`（`overrides[fileURL.path]`）、`PersistenceCascade.rekey`
- 事实：文件级覆盖以**绝对路径**为键；`rekey` 只迁移 SwiftData 记录，不迁移 `UserDefaults` 里的覆盖项。彻底删除或回收站过期后也没有清理逻辑。
- 后果：改名或移动后，这本书的字号/主题/亮度回到全局默认；同时 `UserDefaults` 里持续堆积失效路径。
- 修法：键改成相对库根路径（与最近阅读一致），改走 `rekey`；`purge` 时顺手删掉对应覆盖。

### B09 导入同名文件没有「替换」流程

- 位置：`LibraryStore.importFiles`（同名一律走 `FileNaming.uniqueName` 递增）
- 事实：规格 §5 要求同名时询问「替换 / 保留两者」；实现直接生成「名称 1.pdf」。
- 后果：用户以为覆盖了旧版本，实际库里多出一份，旧文件还在。

### B10 没有搜索

- 规格 §5 要求全局搜索（文件名 + 内容）。当前 `LibraryView` 无搜索入口，`LibraryStore` 无检索方法。

### B11 没有多选与批量操作

- 规格 §5 要求多选后批量删除 / 移动。当前所有操作都是单行 swipe 或长按菜单。

### B12 没有排序切换

- 位置：`LibraryStore.swift:92-95`（固定名称升序）
- 规格 §5 要求按名称 / 修改时间 / 大小切换，并记住选择。

### B13 没有撤销栈

- 规格 §4.2 明确撤销 10 条（删除、移动、改名、新建文件夹）。当前无任何撤销实现，`ImportLimits.undoStackDepth` 定义了却没人用。

### B14 没有 ZIP 解压

- 规格 §5 要求识别 `.zip` 并提供「解压到当前文件夹」；当前 ZIP 只会被当普通文件复制进库，点开走 QuickLook。

### B15 没有收件箱

- 事实（修前）：规格 §5 的收件箱（其他 App 通过「用 FileReader 打开」送进来的文件先进收件箱再决定去向）整条未实现；`Info.plist` / `DocumentGroup` 侧也没有承接入口。
- 现状：纯层 `InboxIntake` 已实现并实测；`RootTabView` 用 `.onOpenURL` 承接、`InboxStore` 后台复制到 `收件箱/`；`project.yml` 声明了文档类型与 `LSSupportsOpeningDocumentsInPlace`。
- 未验证：iOS 实际投递（Safari 下载 → 用 FileReader 打开、其他 App 分享面板）需要真机/模拟器，本机只做到纯层与 harness 实测 + UI 语法解析。

### B16 根目录 30 条上限未实现

- 规格 §5 限制根目录最多 30 项并提示归档到文件夹。`LibraryStore` 无对应校验，`ImportLimits` 也无该常量。

### B17 加密 PDF 没有解锁入口

- 位置：`PDFReaderView` 打开失败分支（只提示「无法打开」）
- 事实：`PDFDocument.isLocked` 未处理，用户输入密码的路径不存在。
- 修法：`isLocked` 时弹密码输入，`unlock(withPassword:)` 成功后继续。

---

## C. 格式与阅读体验（P2）

### B18 EPUB 能导入但打不开（EPUB 已修，Kindle 未修）

- 位置：`Sources/FileReaderPure/Format/FileRoute.swift`、`Packages/FileReaderEPUB/`
- 事实（修前）：导入用 `.item` 放行，路由把 EPUB 与 MOBI/AZW3/FB2 一起判为 `.book`，点开落到「暂不支持」页。
- 已修（EPUB）：`FileRoute` 拆出 `.epub`；新增 iOS-only 子包 `FileReaderEPUB`，用 **Readium swift-toolkit 3.11.1**（BSD-3）渲染正文，经 `EpubReaderFactory` 注册点接进 `ReaderView`。续读位置存 Readium `Locator` JSON + 整本书比例（纯层 `EpubLocation` 校验：JSON 必须带非空 `href`、≤8KB，坏数据退回比例）；阅读设置的五个主题 / 字号 / 字体 / 页边距映射到 `EPUBPreferences`（纯层 `EpubStyle` 单测）；顶栏给返回 / 标题 / 进度 / 目录 / 设置，目录取 `publication.manifest.tableOfContents`（含子章节，两层）。
- 未修（Kindle）：MOBI / AZW / AZW3 / FB2 仍归 `.book`，规格 §9 的 Foliate-js + WKWebView 未接。
- 未验证：Readium 只声明 iOS，本机（Windows，无 iOS SDK）无法编译该子包，只做了 `swiftc -parse` 语法解析与纯层单测 / harness 实测。首次在 Mac 上需跑 `xcodegen generate` + 模拟器构建确认。

### B19 TXT 只走 QuickLook，没有阅读体验

- 事实（修前）：TXT 有独立路由判断，但最终仍进 `QuickLookReaderView`。字号、主题、亮度、进度全部不生效，规格 §9 对 TXT 的要求（分页、字号、进度）未落地。
- 已修（2026-12-24）：`FileRoute` 新增 `.text`（txt/text/log/md），`ReaderView` 路由到新的 `TXTReaderView`。
  - 纯层 `TextFileDecoder`：UTF-8 / UTF-16 / UTF-16LE / UTF-16BE / GB18030 / Big5 依次试、去 BOM；文件库全文搜索也改走它，中文不再解成乱码。
  - 纯层 `TXTPageMath` + Core `TextPaginator`：**分页与绘制都拿「整篇富文本 + 起始位置」建 frame**，量与画同一条路径，页边界不跳字；一次建 framesetter 连续翻页，线性复杂度。
  - UI：点左侧 / 右侧翻页、中间切换工具条、横滑翻页、页码胶囊跳页（越界只提示不夹取）、字号 / 字体 / 行距 / 段距 / 主题 / 页边距 / 亮度跟随设置、续读、页内搜索、书签；**只有真的分页出正文才 `markOpened`**，避免打开失败也记一条进度。
  - 边界：>20 万字符给「文件太大」明确提示，不静默卡住；画布尺寸变化（旋转、分屏）后重排并保持阅读位置。
- 修后实测（2026-12-24，CI 模拟器 76439c3）：首轮点击走查在 `03h` 处失败——TXT 页面上只有工具条、没有任何正文与页码胶囊。原因是量画布的回调挂在 `TXTPageView` 上，而该视图要等 `attributed` 才出现，`attributed` 又得先知道画布尺寸，首帧两边互等，`pageRanges` 永远为空。已把 `onAppear` / `onChange(pageSize)` 与字号、字体、页边距的重排提到不依赖正文的 `ZStack` 容器上；重跑后 `testClickThroughMainFlow` passed（133.06s），本地 `parse-check` 80 文件通过。
- 修后实测（2026-12-24，commit 2279b10）：截图 `03b-文本阅读器.png` 里正文首行被顶部「返回 / 文件名」浮层压住（首行上半被裁）。浮层是盖在正文上的，`pageSize` 只扣了上下留白。已固定预留 `TXTTextStyle.topChromeInset = 52`，`pageSize` 与正文 `top padding` 同量扣除，工具条显隐时正文不跳。

### B20 阅读器没有页码、跳页与目录

- 位置：`PDFReaderView` 工具条（返回 / 批注显隐 / 设置 / 批注列表）
- 事实（修前）：规格 §10 要求底部显示「当前页 / 总页」并支持跳页、PDF 大纲目录。当前两者都没有，长文档只能一路滑。
- 已修（2026-12-24）：纯层 `PageNavigator`（标签 `3 / 12`、`clamp`、用户输入解析支持全角数字、1 起、越界返回 nil 不夹取，6 例实测）；PDF 与 TXT 阅读器工具条右端都有页码胶囊（视觉 28pt、命中区 44pt、`monospacedDigit`、无障碍「第 N 页，共 M 页」），点击输入页码跳转。

### B21 保存批注后会把「显示批注」强制打开

- 位置：`PDFAnnotationController.save`（`:289-308`）先 `restoreHiddenAnnotations()`，再 `isAnnotationDisplayEnabled = true`
- 事实：隐藏态是用户手动设的；保存后 UI 状态被改回显示。
- 后果：读者习惯隐藏批注看书，每次保存退出再进来，页面又满是高亮。
- 已修（2026-12-24）：保存前记下 `wasHidden`，压平成功 / 失败 / `defer` 三条路径都按原态还原，工具条标题同步；Core 用例 `testSaveKeepsAnnotationsHiddenWhenUserHadHiddenThem` / `...VisibleWhenUserHadThemVisible` 覆盖往返。

### B22 最近阅读的行不会因外部删除而自愈

- 位置：`RecentView.reload`（只读持久化记录）、`RootTabView.launch`（启动时 `reconcile` 一次）
- 事实：App 运行中被「文件」App 或 iCloud 删掉的文件，会一直在最近阅读里显示，点进去才提示不存在并清理。
- 已修（2026-12-24）：`RecentView` 出现、下拉刷新、回到前台、退出阅读器时都先 `PersistenceCascade.reconcile` 再 reload；对账前把回收站里仍可恢复的路径组进 `preserving:`，避免「删掉再恢复」后丢页码。

### B23 体积上限在 `fileSize` 读不到时形同失效

- 位置：`LibraryStore.swift:126-127`、`:201`
- 事实：`fileSize` 为 `nil`（iCloud 未下载的占位文件、部分安全作用域 URL）时按 `0` 处理，`validateFileSize(0)` 必然通过。
- 后果：>500MB 的文件绕过校验被复制进沙盒，可能撞上空间预检失败或写到一半失败。
- 修法：读不到体积时改用 `totalFileAllocatedSize` / `fileAllocatedSize`，仍读不到就按「未知体积」放行但在复制后复查实际字节数，超限则删除并提示。

---

## C2. 静态复查新增（2026-12-22，B24–B36）

> 复查方式：逐文件读源码（Pure / Core / UI 三层），不运行 App。标「需实测」的条目是读码可判定、但最终结论要一次真机/模拟器动作确认。

### 修复状态（2026-12-22 晚，B24 → B25 → B26 → B29）

> 结论口径：macOS 侧已有**实跑证据**（GitHub Actions `swift test`，macOS runner，含新增的 `AnnotationWriteBackTests` 4 条往返用例）；iOS 侧为同一份源码编译，编译结论以 `ios-simulator` workflow 为准。批量绘图代码已改成纯 CoreGraphics 两平台共用，不再有 `#if canImport(UIKit)` 把整条链路在 macOS 上编译出局的情况。

| 条目 | 状态 | 改了什么 | 验证到哪一步 |
|---|---|---|---|
| B24 | 已修，**macOS 实跑通过** | `save(to:)` 前把 ink / signature 渲染成位图，换成系统 `.stamp` 注释并写 `/AP`；写完数导出字节里的 `/AP` 计数核对，对不上就抛 `writeBackLostSelfDrawnContent` 并回滚内存文档，原文件不动。渲染走纯 CoreGraphics（`renderBitmap` / `platformImage`），两平台同一份代码 | CI run `51039990938`（commit `e334e38`）**success**：`testInkSurvivesSaveAndReopen` / `testSignatureSurvivesSaveAndReopen` 通过，验收是把重开后的页面真画一遍数非白像素（ink > 50、签名 > 20），不是数注释个数 |
| B25 | 已修，**macOS 实跑通过** | `save(to:)` 第一行拦 `document.isEncrypted`（解锁后仍为 true），抛 `writeBackUnsupportedEncrypted`，且在 `restoreHiddenAnnotations` 之前拦，失败不留显隐副作用；阅读器开卷时把「这份 PDF 有密码保护，批注可以看但不能写回文件」拼进非阻塞提示 | 同上 CI 编译通过；拒绝了 `CGPDFContext` 重加密方案（会栅格化、丢文本层） |
| B26 | 已修，**macOS 实跑通过** | 三条删除路径统一走 `forget(_:)`；顺带修掉同一根因的第二半——隐藏态下删除后 `removed == 0` 导致 `hasUnsavedChanges` 不置位（现在按暂存命中数置位） | `testDeletingWhileHiddenDoesNotComeBack` 通过：隐藏态删除 → 保存 → 重开，该注释不再出现 |
| B29 | 已修，**macOS 实跑通过** | `InkPDFAnnotation.draw` 去掉 `translateBy(bounds.minX, minY)`，直接按页坐标描边；依据 Apple 文档「`draw(with:in:)` 用页空间坐标、原点在页左下角」，签名那条（平移到 bounds 原点 + 局部坐标）等价，不动。位图渲染的坐标映射同步对齐 | `testInkBitmapHasPixels` 通过：压平出来的位图真有笔迹像素 |
| — | 过程记录 | 前两版失败原因：①渲染用 `UIGraphicsImageRenderer` 包在 `#if canImport(UIKit)` 里 → macOS 整条压平链被编译掉，重开后注释类型仍是 `"Ink"`；②改用 CoreGraphics 后忘了删 `flattenSelfDrawnAnnotations` 里的同名 `#if`；③KVC 回读 `AP` 在 macOS 上恒为 nil（AP 是间接流对象），改成数字节 | run `51035891311`（`74d26a5`）、`51038915641`（`f271f8d`）两次红即①②③，可回溯 |

### 修复状态（2026-12-23，B27 → B28 → B30）

| 条目 | 状态 | 改了什么 | 验证到哪一步 |
|---|---|---|---|
| B27 | 已修，**iOS 走查实测覆盖** | `RecycleBinView.restore` 拿到三种 outcome 的实际落位 URL 后统一走 `followRestore`：先 `PathRelation.isSameOrDescendant` 确认在库内，再 `PersistenceCascade.rekey(from:原相对路径,to:新相对路径,isDirectory:)` + `settingsStore.rekey(relativePath:to:)` | `PersistenceCascade.rekey` 有 Core 用例（改名/文件夹搬家/目标已有记录三条）；UI 侧由 run `51257476608`（commit `a4232cb`）的 `testClickThroughMainFlow` 真实点过：左滑条目 → 点「恢复」 → 列表变空 → 回文件库看到文件回来 |
| B28 | 已修，**iOS 编译门 + 走查通过** | 改单一数据源：`RootTabView` 建唯一 `SettingsStore` 经 `.environment()` 下发，`LibraryView` / `PDFReaderView` / `SettingsView` / `RecycleBinView` 全部改成 `@Environment(SettingsStore.self)`，不再各自 new；另给每个写操作前 `reload()`，`persist()` 的全量覆写不再拿陈旧副本覆盖别人的键 | 同一轮走查里阅读器（fullScreenCover）与回收站（sheet）都真实打开过、都读到了同一个实例；`reload()` 的语义仍靠「写前重读」保证，没有可离线跑的用例 |
| B30 | 已修，**纯层单测实跑通过** | `rebuildEntriesFromDirectory(now:)` 的 `deletedAt` 改取当前时刻，不再用文件修改时间；新增 `loadDetailed()` 回报 `didRebuildIndex`，回收站打开时提示「索引已重建，保留期从今天重新计算」 | 新增 2 条用例：`rebuiltEntriesStartRetentionTodayInsteadOfModificationDate`（200 天前改动的文件，重建后 remainingDays == 30、`purgeExpired` 不删）、`intactManifestIgnoresModificationDate`（清单完好时修改时间完全不参与判定）。本机 `swift test` 73 例全过 |

### B24 手绘与签名写回文件后消失

- 位置：`PDFAnnotationController.swift:318`（`save(to:)`）、`:390` `InkPDFAnnotation`、`:430` `SignaturePDFAnnotation`
- 事实：手绘与签名是自绘子类，画面来自 `override func draw(with:in:)`；PDFKit 序列化只写注释字典（类型 / 矩形 / 颜色 / contents），不写自定义绘制。重开文件后系统按 `/Ink`、`/Stamp` 类型绘制，没有笔画列表、没有 `/AP` 外观流 → 空白。
- 为什么现有校验没抓到：`save` 只比 `annotationCount` 数量，注释对象本身被序列化了，数量一致就判「保存成功」。
- 后果：用户点「保存批注」看到「批注已保存」，手绘和签名当场还在（同一内存文档），关掉重开就没了。`Tests/FileReaderCoreTests/PDFMarkupTests` 没有 save→重载 的往返用例，所以一直没暴露。
- 修法：写回前把 ink / stamp 渲染成位图，改用系统 `.stamp` 注释并把图放进 `/AP`（或直接压平成页面内容流）；校验从「数量」改成「逐条核对类型 + 是否有可绘制外观」。补一条「加签名 → save → 新 `PDFDocument(url:)` → 断言该页注释可见」的用例。
- 验证：模拟器 5 秒可复现（加签名 → 保存 → 关 → 重开）。

### B25 加密 PDF 保存批注后不再有密码

- 位置：`PDFAnnotationController.swift:318-337`
- 事实：`document.dataRepresentation()` 输出的是**已解密**内容，写回时没有任何重新加密步骤，`atomicWrite` 直接原子替换原文件。
- 后果：用户为一份合同设了打开密码，加个高亮保存一次，文件就变成人人可开。
- 修法：缓存解锁时输入的密码，写回后用 `CGPDFContextCreate` 带密码重加密；实现不了就先挡住——对 `isEncrypted` 文档禁用写回，提示「受密码保护的 PDF 暂不支持保存批注，可另存副本」。

### B26 隐藏批注状态下删除的注释，保存时会复活

- 位置：`PDFAnnotationController.swift:202` `remove(_:from:)`
- 事实：`removeGroup`（`:211`）和批量 `remove([...])`（`:230`）都会同步清 `hiddenAnnotations`，**单条 `remove` 不会**。隐藏时注释已经从 page 上摘下、躺在 `hiddenAnnotations` 里，单条删除只从 page 上移除（本来就不在），保存前 `restoreHiddenAnnotations()` 又把它加回去。
- 触发：工具条「隐藏批注」→ 打开批注列表删一条 → 保存。
- 后果：删掉的注释回来了，且 `hasUnsavedChanges` 让用户以为改动已生效。
- 修法：抽一个 `forget(_ annotation:)`，三个删除入口都调用。

### B27 回收站恢复时改名/换位置，阅读进度与文件级设置不跟随

- 位置：`SettingsView.swift:264` `RecycleBinView.restore`
- 事实：三种结果里 `.renamed`、`.fellBackToRoot` 都会落到新路径，但恢复流程只弹提示，没有 `PersistenceCascade.rekey(from: entry.originalRelativePath, to: 新路径)`，也没有 `settingsStore.rekey`。
- 后果：文件回来了，但「读到第几页」和该文件的字号 / 主题都没了；下次启动 `reconcile` 还会把旧记录当孤儿删掉。与 §4.4「改名保留阅读记忆」的口径冲突。
- 修法：三种 outcome 统一拿实际落位 URL 与原相对路径做一次 rekey（文件夹带 `isDirectory`）。

### B28 `SettingsStore` 多实例，改名时用陈旧副本 rekey

- 位置：`LibraryView.swift:31`、`PDFReaderView.swift:19`、`SettingsView.swift:10` / `:160` 各自 `SettingsStore()`
- 事实：每个实例在 `init` 时把 `overrides` 读成一份内存副本，`persist()` 全量覆写 JSON。阅读器里 `setOverride` 只更新它自己那份；返回文件库后 `settingsStore.rekey(...)` 用的是 LibraryView 那份旧副本 —— 里面没有刚写入的键，`mapping` 为空直接 return，UserDefaults 保持旧键。
- 后果：刚在阅读器里调好的字号，改名后新名字打开回到全局字号；旧路径键变成永远不会被清的死键。
- 修法：单一数据源 —— 由 App 层建一个 `SettingsStore` 经 environment 下发（或单例），禁止视图内各自 `SettingsStore()`；`rekey` 前至少强制从 `defaults` 重读一次。

### B29 手绘笔迹位置整体偏移

- 位置：`PDFAnnotationController.swift:408-426` `InkPDFAnnotation.draw`
- 事实：点位 `view.convert(_:to: page)` 是**页坐标**，`addInk` 的 `bounds` 也由页坐标算出；`draw` 里先 `translateBy(bounds.minX, bounds.minY)` 再用页坐标点——平移和坐标空间不自洽。对照 `SignaturePDFAnnotation.draw`（同样先平移，但用 `CGRect(origin: .zero, size:)` 相对坐标），两者必有一处错，且手绘一定多偏一个 `bounds` 原点。
- 后果：离页面左下角越远，落笔位置偏得越多（右下角画的线可能落到页面外）。
- 修法：`draw` 里去掉 `translateBy`（直接用页坐标），或把 `InkStroke.points` 改成相对 `bounds` 的局部坐标。两者选一并写进注释，签名与手绘保持同一约定。
- 验证：模拟器画一笔即可看出偏移量。

### B30 回收站清单损坏重建时，用修改时间冒充删除时间

- 位置：`TrashStore.rebuildEntriesFromDirectory`
- 事实：`manifest.json` 读不出来时按目录内容重建条目，`deletedAt` 取文件的 `contentModificationDate`。
- 后果：一个半年前就不再改动的文件，重建后立刻被判超过 30 天 → 启动时 `purgeExpired` 真删。清单损坏是小概率，但后果是永久删除。
- 修法：重建的条目 `deletedAt` 统一取 `Date()`（从今天开始重新计时），并在提示里说明「回收站索引已重建，保留期从今天重新计算」。

### 修复状态（2026-12-23 下午，B31 → B32 → B34 → B36 → B37）

| 条目 | 状态 | 改了什么 | 验证到哪一步 |
|---|---|---|---|
| B37 | 已修，**iOS 实测通过**（UI 走查全流程 passed） | `RootTabView` 的 `.environment(inbox/settings/undo)` 挪到修饰链最外层；阅读器 `showToolbar` 初值改 `true` | run `51225925192`（commit `912c75e`）第 7 步重拍：`03-阅读器.png` 是真阅读页（底部工具条 5 个按钮）、`06-回收站.png` 是真回收站面板（`待删除笔记.txt · 剩余 30 天`），不再是 iOS 桌面 |
| — | 过程记录（工具条点不开）→ 已定位并修好 | 第一次修（`f5ac7ec` 改「string 非空才算划选」）实测无效。加 DEBUG 点按轨迹后拿到直接证据（run `51240867296` 的 `tap.log`）：两下点击都进来了、`showToolbar` 也确实在 true/false 之间来回切，但 AX 仍报 `Computed hit point {-1, -1}`。真正的坑是「常驻工具条 + `.opacity`/`.allowsHitTesting` 跟随状态」：透明度回来了、命中判定没回来 | `a8d6365` 改成 `if showToolbar { toolbar(...) }` + `.transition`，隐藏时整棵子树不在层级里。run `51257476608`（commit `a4232cb`）`testClickThroughMainFlow` **passed**（45.8s），`tap.log` 末段可见 `showToolbar -> true` 之后 `dismantleUIView`，说明「返回」真点上了 |
| B31 | 已修，**iOS 编译门通过** | `MoveTargetPicker` 加 `isLoading`，算完候选才判空；空态给 `FREmptyState("没有可移动到的文件夹")` | `tests` run `51257476651`（commit `a4232cb`）macOS job 的 `swift test（Pure + Core）` 与「编译到 iOS 模拟器（只编译）」均 success；`ios-simulator` 也整体编译并装进模拟器跑通了走查 |
| B32 | 已修，**iOS 编译门通过** | `LibraryView` 在 `fullScreenCover` 后补 `onChange(of: openFile == nil) → store.reload()` | 同上；走查里「打开 PDF → 返回文件库」这一步真实点过，退出后文件库仍在正常渲染 |
| B34 | 已修，**纯层单测实跑通过** | 新增 `maxNameByteCount = 255`、`fits(_:)`、`truncate(_:)`、`fitBase(_:suffix:reserve:)`，`validateUserInput` 补字节校验并抛 `.tooLongBytes` | 本机 `scripts/test-pure.ps1`：XCTest 94 例 0 失败（新增 4 条：70 个 emoji 判超限、截断保留 `.txt`、增量名不越界、副本序号不越界），Swift Testing 73 例全过 |
| B36 | 已修，**iOS 编译门通过** | `LibraryUndoStore` 提升到 `RootTabView` 的 `@State` + `.environment(undo)`，`DirectoryView` 改 `@Environment(LibraryUndoStore.self)` | 同上；栈不跨重启（规格认可），撤销按钮的跨目录可用性仍靠代码走查，没有自动化用例 |

> 走查脚本本身也修了两处误判（commit `a4232cb`）：设置页比一屏长，回收站入口在可视区外，`isHittable` 会误报不可点，改成先滚动找；回收站的「恢复」是行上的左滑操作，脚本改成 `swipeRight()` 再点「恢复」。


### B31 「移动到」没有候选时永远转圈

- 位置：`MoveTargetPicker.swift:73` `if nodes.isEmpty { FRLoadingView() }`
- 触发：根目录只有一个文件夹而要移动它；或候选全被 `FolderIndex.folders(excluding:)` 剔掉。
- 后果：无限 Loading，没有空态和出口（只能下滑关闭面板）。
- 修法：分开「加载中」与「加载完但没有合法目标」，后者给 `FREmptyState("没有可移动到的文件夹")`。

### B32 保存批注返回后，文件库列表不刷新

- 位置：`LibraryView.swift:107`（`.fullScreenCover(item: $openFile)`），对比 `RecentView.swift:79` 有 `onChange(of: openedFile == nil) { reload() }`
- 后果：刚写完批注的文件仍显示旧体积 / 旧修改时间，用户会怀疑没保存。
- 修法：照 RecentView 加一条 onChange reload。

### B33 根目录 30 项上限可绕过

- 位置：`ImportLimits.validateRootCount`（`:42`）只被 `LibraryStore.importFiles` 与 `createFolder` 调用
- 触发：回收站恢复到根目录、把项目「移动到」根目录、撤销一次「移出根目录」。
- 后果：规格 §4.2 的上限只在导入路径成立。
- 已修（2026-12-24）：新增 `FileOperationError.rootTooFull`，`FileOperator.move` 目标为根时校验；`TrashStore.restore` 在「回落根目录」分支同样校验并抛 `TrashError.restoreFailed`——拦住后条目留在回收站、文件不被放回。`FileOperatorTests` 3 例 + `TrashStoreTests.restoreFallbackIsRejectedWhenRootIsFull` 实测通过。

### B34 名称长度按「字符」算，不按 UTF-8 字节

- 位置：`FileNaming.sanitize`（`:44` `prefix(maxNameLength)`）、`uniqueName`（追加 ` 1` 后不再校验长度）
- 事实：APFS 单段上限 255 **字节**。80 个 4 字节 emoji = 320 字节，`copyItem` 直接抛 `ENAMETOOLONG`；`uniqueName` 的结果也会突破自家 80 字符规则。
- 后果：这类文件名导入失败，提示是系统英文错误。
- 修法：截断统一按 `utf8.count`（保留扩展名），`uniqueName` 生成后仍要满足上限；补一条纯逻辑单测（Windows 可跑）。

### B35 ZIP 解压的安全校验函数没被使用

- 位置：`ArchiveExtraction.safeRelativePath` / `isSkippable` 有实现有单测，但 `ArchiveService.unzip` 直接调 `fileManager.unzipItem(at:to:)`
- 事实：zip-slip 的实际防护完全依赖 ZIPFoundation 自身，我们自己写的那层是死代码；包内若是「单个顶层文件夹」，解出来会多套一层同名目录。
- 已修（2026-12-24）：纯层 `ArchiveExtraction.plan` 把过滤做成**先规划、再落盘**——zip-slip / `__MACOSX` / 资源叉 / 软链接全量拦下，同名条目去重，「所有条目同处一个顶层目录」时压平（先剔掉顶层目录自身的条目再求共同前缀，否则永远压不平），已有子条目的目录条目直接丢弃（解包会自建父目录，个别包会重复出现）。`ArchiveService.unzip` 改为 `Archive(url:accessMode:.read)` + `entries()` + 逐条 `extract`，取消与失败仍只回收本次新建目录。
- 踩坑：ZIPFoundation 3.x 把 `Archive` 改成了 actor，条目类型是模块级 `Entry`，写 `Archive.Entry` 会编译失败（CI 抓到一次）。

### B35b 体积显示不足 1 KB 显示成 `0.5 KB`

- 事实：`DisplayFormat.byteSize` 用 KB 起步并保留一位小数，559 字节显示 `0.5 KB`，用户看不出到底多大、也看不出「是不是空文件」。
- 已修（2026-12-24）：不足 1 KB 一律输出 `NNN B`（`0 B` / `559 B` / `1023 B`），负数归 0；1 KB 以上口径不变（KB/MB/G）。

### B36 撤销栈跨目录不共享

- 位置：`LibraryUndoStore` 是 `DirectoryView` 的 `@State`（`LibraryView.swift:33`），而 `DirectoryView` 每个目录一个实例
- 后果：根目录删了文件，进入子文件夹后「撤销」按钮消失；同一份栈也不跨 App 重启。
- 修法：提升到 `RootTabView` 级共享实例；重启不持久化可以接受，但要在规格里写明。

### B37 带启动参数直进阅读器 / 回收站，App 直接回桌面

- 位置：`RootTabView.swift` 的修饰链——`.environment(inbox)` / `.environment(settings)` 原来写在 `.fullScreenCover`、`.sheet` **之前**
- 事实：弹层内容由 presentation 修饰器创建，是那一层的兄弟子树，拿不到「写在它前面」的 environment 注入。于是 `-frOpenFile`（阅读器）与 `-frRecycleBin`（回收站）两条路径下，`PDFReaderView` / `RecycleBinView` 读非可选的 `@Environment(SettingsStore.self)` 直接崩，CI 截到的是 iOS 桌面而不是 App。
- 为什么之前没暴露：Tab 内的三页都挂在 `Group` 之下，能拿到注入，所以「设置」「文件列表」截图一直正常；从 `LibraryView` 点开 PDF 也能拿到（它的祖先链里有那份注入）。只有 `RootTabView` 自己弹的两屏踩到。
- 修法：两个注入挪到整条修饰链最外层。同一处顺带定下纪律：**任何 `.environment()` 都要写在所有 presentation 修饰器之后**。
- 附带改动：阅读器 `showToolbar` 初值改为 `true`。原先默认隐藏、唯一唤出方式是「点正文」，而 fullScreenCover 里既无系统导航栏也无侧滑返回，一旦这一下没识别到，用户就被困在阅读器里。现在进阅读器即可见「返回」，点正文切换显隐。

### B38 书签面板里「加书签」，列表不刷新

- 位置：`PDFReaderView.swift` 的 `.sheet(isPresented: $showBookmarks)` → `BookmarkPanel(pages: bookmarks.pages(for: bookmarkKey), ...)`
- 事实：`BookmarkStore` 是普通类、不是 `ObservableObject`，sheet 内容只在弹出那一刻求值一次。在面板里点「加书签」，`BookmarkStore` 的 JSON 已经写进去了，但面板不重算 `pages`，列表一直是空的 ——用户看到的是「点了没反应」。
- 为什么单测抓不到：`BookmarkStoreTests` 只验存储层（`pages(for:)` / `toggle` 返回值），全部通过；这是纯视图刷新问题。
- 修法：面板自持 `@State private var pages`，`init` 从入参取初值；`onToggleCurrent` 签名改成 `() -> [Int]`，父层落盘后把最新列表回传，面板赋值刷新；左滑删除同步本地列表。
- 验证：`UITests` 断言改为两级 —— 先断言按钮翻成「移除当前页」，再断言列表出现「第 1 页」。

---

## 修复状态（2026-12-23 晚，10 条 UI 需求 + B38）

CI 证据：`tests` 51329864014 success（macOS `swift test` + Linux 纯逻辑）；`ios-simulator` 51329864053 success，`ui-test.log` 为 `TEST SUCCEEDED`（`testClickThroughMainFlow` passed 91.0s），artifact `17663191340`（`shots/01..06`、`走查录屏.mp4`、`ui-tap.log`、build 日志、unsigned ipa）。

| 需求 | 落点 | 实测证据 |
|---|---|---|
| ① 回收站进设置 | `SettingsView` 根页不再有清空入口，`RecycleBinView` 由 sheet 改下钻页 | 走查按「设置 → 回收站」进入并通过 |
| ② 设置三列下钻 | 回收站 / 文本设置 / 关于，`NavigationLink` + `SettingsEntryRow` | `05-设置.png` |
| ③ PDF 整屏 + 点页面切换工具条 | `statusBarHidden(true)`、上下对称 inset 让短页居中、`if showToolbar` 按需插入上下工具条 | `03-阅读器.png`；`ui-tap.log` geometry `inset top/bottom=152.56`、`offset=-152.67`、`docFrame.y≈0` |
| ④ 所有阅读页点击切换工具条 | PDF 同上；EPUB 走中间 44% 透明竖带 | PDF 由走查覆盖；EPUB 由编译门 + 代码路径确认（未点验） |
| ⑤ 工具栏 | AA / 目录 / 搜索 / 显示注释 / 书签（PDF）；TXT：字号 / 目录 / 搜索 / 朗读 / 书签 | `03-阅读器.png` + 走查逐项点按（**2026-12-31 起 TXT 无「画线」格**，见 ⑤-补） |
| ⑤-补 TXT 目录 / 画线 | `TXTOutlinePanel`（按页列目录，行 label「目录第 N 页」）；`HighlightStore`（字符区间旁挂 JSON）+ 长按选中浮层「画线这一段」 | 纯层 11 例 + 走查 03k/03l/03m（原「开模式点段落」已于 2026-12-31 撤掉，热区与 `TextPaginator.paragraphBoxes` 一起删） |
| ⑥ 文件库居中弹窗（新增文件夹 / 新增文件 / 导入） | `FRCenterDialog` + 三个入口；`LibraryStore.createFile` 补 `.txt` | 走查建「走查笔记.txt」并通过 |
| ⑦ 文件行右滑删除 | `swipeActions(edge: .trailing, allowsFullSwipe: true)` | 走查包含删除/恢复链路 |
| ⑧ 日期 `yyyy-mm-dd` | `DisplayFormat.date/dateTime` | `02-文件列表.png`（2026-12-23） |
| ⑨ 回收站只显示「剩余 dd 天」 | 行副标题单行文案 | `06-回收站.png`（剩余 30 天） |
| ⑩ 回收站批量 | 选择态 + 全选 + 批量恢复 / 彻底删除 | 走查覆盖勾选与恢复 |

### 深挖后新增的两条实测缺陷

- **B38**（见上）：书签面板加/删后列表不刷新。修法为面板自持 `@State pages`。
- **状态栏压正文**：工具条出现时状态栏还在，PDF 第一行正文被「11:12」那排图标压住。修法：阅读器固定 `statusBarHidden(true)`，顶部只由浮层胶囊负责。
- 「整页装得下仍贴顶」的观感问题一并改掉：默认是上下等量灰边、页面居中，放大后 `contentInset` 归零。

### 仍未做（明确列出，不当已完成）
- EPUB 工具条已补 **搜索**（`publication.search` 全文检索，去抖 300ms、最多 100 条带上下文）与 **书签**（`EpubBookmarkStore` 旁挂 JSON 存 Locator，同一位置二次点击取消，单本 200 上限，改名/移动跟随搬键）；**画线高亮**与**显示注释**仍未接——`显示注释` 按用户口径本就只给 PDF；画线要读 Readium 的 decoration + 文本选择桥接，单独排期，不做假按钮。**TXT 的画线走长按选中**（原「画线模式」已撤，见下节）。**T7「问 AI」已按用户决定整功能下线**（2026-12-31）：代码、设置入口、隐私清单条目全部删除，App 回到零出网。
- `06-回收站.png` 这张截图走的是 DEBUG 启动参数（`-frRecycleBin`）弹出的 sheet 路线；用户真实路径是设置页下钻，由 XCUITest 验证，截图不能代表路径形态。

---

## 修复状态（2026-12-25，TXT 目录 + 画线 + 旁挂数据跟随改名）

| 项 | 落点 | 验证 |
|---|---|---|
| TXT 目录 | `TXTOutlinePanel`（整页 cover，按页列「第 N 页 + 首句」，行 label 独立成「目录第 N 页」避免与工具条页码胶囊同前缀）；`TextParagraphs.preview` 做首句压平与截断 | 纯层 2 例（`preview` 空页 / 截断）；走查 `03k-文本目录.png` + 点第 2 页跳页断言 |
| TXT 画线 | 纯层 `HighlightStore`（`Span{location,length}` 存 UTF-16 字符区间、`toggle`/`rekey`/`remove(under:)`、单本 500 上限）+ `TextParagraphs.ranges`（段落切分，纯空白行不算段）；Core `TextPaginator.paragraphBoxes`（与绘制同一条 framesetter 量行，按字符归段，给 UIKit 左上坐标矩形）；UI 工具条「画线」开关 → 正文上叠段落热区（不足 44pt 补到 44pt 并上下居中）、底色写进富文本 `.backgroundColor` | 纯层 11 例（含部分重叠替换、改名搬键、UTF-16 偏移）；Core 2 例（热区落在页内、不混入别页段落）**由 macOS CI 跑**；走查 `03l/03m` |
| 书签 / 画线跟随改名 | 新增 Core `ReadingSidecars`（书签 / EPUB 书签 / 画线三份旁挂 JSON 统一搬键与清键），挂进 `SettingsStore.rekey` 与 `removeOverrides`——**放在 `mapping.isEmpty` 早退之前**，否则「没有自定义设置的文件」改名后书签/画线仍丢 | 纯层 `rekeyFollowsRename` / `removeUnderDropsFolderContents`；真实改名链路由走查覆盖 |

> 说明：书签的 `rekey` 之前**从未被任何调用点接线**（`BookmarkStore.rekey` 有实现、无调用），改名后书签会丢，和用户「改名要保留阅读记忆」的口径冲突；这轮顺手一起接上。

### 画线热区的三次返工（值得记下来）

| 版本 | 现象 | 结论 |
|---|---|---|
| 底色 `accentColor.opacity(0.08)` 实心填充 | 能画上线，但「还没画线的段落」看着像已经画过了 | 观感不合格 |
| 改成纯 `strokeBorder` 虚线 | `03l` 观感达标，但点段落中间没反应——**纯描边只有那 1pt 边线吃点击**；CI 走查 2e 两处断言失败（没画上 / 也没取消） | 交互回归 |
| 现在：`fill(opacity 0.02)` 打底 + 虚线描边，**外加兜底层 `SpatialTapGesture` 按坐标自己找段落**（与绘制同一套 44pt 补高矩形，倒序取后画的那段） | `03l` 空框不冒充画线，`03m` 第 7 段黄底 + 提示「已画线：第 7 段」，2e 全部通过 | 观感与命中共存 |

> `Color.clear` 与纯描边在 SwiftUI 里都可能不吃点击，靠 `.contentShape(Rectangle())` 也不一定救得回来；涉及「大块可点区域」，要么给一层肉眼不可见但真的绘制出来的实色，要么自己按坐标判命中。这次两条都做了。

> CI 记录：`51773033592`（`f606af8`）ios-simulator **success**，`shots/03k`、`03l`、`03m` 均已导出核对；同一提交的 `tests` 因 macOS runner 未分配被取消（Linux 纯逻辑 job success），属容量噪声，与代码无关。

---

## D. 查过、确认不是 bug 的点（避免重复排查）

| 点 | 结论 |
|---|---|
| 移动到自身或子孙目录 | `MoveTargetPicker` 在数据源层就 `FolderIndex.folders(..., excluding: [movingURL])` 排除，`FileOperator.move` 还有兜底 |
| 保存前批注被隐藏导致写不回 | `save` 里先 `restoreHiddenAnnotations()`，符合 §6.4 |
| 回收站「彻底删除」误调 moveToTrash | `RecycleBinView` 走的是 `purge`，单条与清空都有二次确认 |
| 剩余天数边界 | `ceil` 口径写死，恰好到点为 0（「今天到期」），`TrashStoreTests` 覆盖 |
| 文件夹被复制 | `FileOperator.duplicate` 对目录直接拒绝，菜单也不给文件夹「复制」 |
| 改后缀 | 只提示「可能导致文件无法打开」，不阻止，符合既定口径 |
| `.trash` 被 iCloud 备份 | 建目录时已设 `isExcludedFromBackup`，测试覆盖（非 Apple 平台只断言目录存在） |

---

## E. 建议修复顺序

1. **B01 + B02**（回收站两条，成对改：先写清单再搬文件 + 清单缺失不清扫）—— 唯一会真丢用户数据的一组，先用纯逻辑层单测锁死（临时目录即可复现，Windows 可跑）
2. **B03 + B04**（续读跳转 + 回收站不级联）—— 用户最容易察觉的「说好的功能没生效」
3. **B05**（导入移出主线程）
4. **B06 / B07 / B17**（手绘、签名、密码 PDF）—— 补入口，不动底层
5. **B08 / B09 / B12 / B13**（键改相对路径、替换确认、排序、撤销）
6. **B10 / B11 / B14 / B15 / B16**（搜索、多选、ZIP、收件箱、30 条上限）
7. **B18–B23**（格式与体验，按版本排）

### 2026-12-22 复查后的插入位置

- **最前**：**B24**（手绘/签名保存即丢）—— 一句话就能实测，一次过后就能确认是"验收即失败"级别；确认成立后再排 **B26**（删除复活）与 **B25**（加密丢失），三条都在批注写回这一块，一起改。
- 其次：**B27 + B28**（恢复/改名后进度与设置不跟随）—— 与用户反复强调的「改名要保留阅读记忆」是同一条线，和 B08 一起收口。
- 再次：**B29**（笔迹偏移）—— 与 B24 同文件，改 B24 时顺手对齐坐标约定。
- 其余：**B30–B36** 归入常规体验与规格对齐。

## F. 哪些能在 Windows 上直接验证

| 条目 | 验证方式 |
|---|---|
| B01、B02、B23 | 纯逻辑层，临时目录写 XCTest 即可，`pwsh -File scripts/test-pure.ps1` 能跑 |
| B04、B08、B13 | 需要先把级联/键映射逻辑从 UI 下沉到 `FileReaderPure` 或 Core，才能脱离 iOS 测 |
| B15 | 纯层 `InboxIntake` 可本机实测（14 例 + harness 8 项）；`onOpenURL` 实际投递必须真机/模拟器 |
| B18（EPUB） | 纯层 `EpubLocation` / `EpubStyle` 本机实测（11 例 + harness 11 项）；**Readium 渲染必须 macOS + 模拟器**，本机只能语法解析 |
| B03、B05、B06、B07、B17、B21、B22 | 必须真机或模拟器（PDFKit / SwiftUI 行为），本机只能做到「代码级判定」 |
| B34 | 纯逻辑（`FileNaming`），本机 `scripts/test-pure.ps1` 可跑，能先写成失败用例 |
| B24、B25、B26、B29 | PDFKit 行为，必须模拟器/真机；本机只能确认代码路径与"校验无法覆盖" |
| B27、B28、B30、B31、B32、B33、B35、B36 | 需 UI 或 SwiftData，本机只能做代码级判定；B33/B35 的规则部分可下沉纯层后测 |



## G. CI 提速：改了什么、实测多少（2026-12-28）

用户诉求是「GitHub 打包太慢」。基线 run `51773033592`（job 17.5 min）的逐步骤耗时是
编译 209s / 起模拟器并安装 212s / 塞文件截图 82s / UI 走查 320s / 打 ipa 173s。
据此做了八处改动，全部有实测对齐：

| 改动 | 依据 | 效果（实测） |
|---|---|---|
| `build-for-testing` 一次产出 App + UITest，UI 测试改 `test-without-building` | 原来「编译」与「UI 测试」各编一遍 App | 编译合并为一段，不再重复编 App |
| 缓存 `build/SourcePackages` + `~/.swiftpm` + SPM Caches（与 tests 同 key） | 原来每次都拉 Readium 那 11 个依赖 | 缓存 559MB，命中后 restore 约 15s |
| 编译前先 `simctl boot`（立即返回），`bootstatus` 挪到编译之后 | 冷启动 212s 全程串行挡在编译后 | 212s → 31s |
| 截图前等待 8s → 4s | 该步 82s 里大半是空等 | 82s → 51s |
| 真机 ipa 仅 `workflow_dispatch` 时编 | 平时不需要装真机 | 173s → 跳过 |
| 两个 workflow 加 `paths-ignore: docs/** **.md .claude/**` | 文档提交也整套跑 | 文档提交不再触发 |
| `COMPILER_INDEX_STORE_ENABLE: NO` | CI 没人用符号索引 | 并入编译耗时 |
| 回填 `ci/spm/Package.resolved` + `-onlyUsePackageVersionsFromResolvedFile` | 实测「Resolve Package Graph」静默占 185s | 411s → 383s（约 -30s） |

结果：job 从 **17.5 min → 约 12.9 min**（run `52217127422`，全绿，产出 `simulator-shots` 30MB）。

### 两个坑（下次别再踩）

- `xcodebuild test-without-building` **不能同时**带 `-xctestrun` 与 `-project`/`-scheme`，
  否则直接 `exit 78`，且只在 13s 内失败，看起来像「测试跑不起来」。
- `.gitignore` 里原有 `Package.resolved` 规则会把 `ci/spm/Package.resolved` 一起挡掉，
  必须 `git add -f` 或加否定规则，否则 CI 的 `test -f` 立刻失败。

### 第三轮：缓存编译产物 + 掐掉包图校验（17.5 min → 9.4 min）

前一轮剩下的大头是 `build-for-testing` 里两段没有输出的时间。实测定位后发现是两件事：

1. **xcodebuild 启动到第一行输出之间静默 150–270s** —— 它在做「包图校验/解析」，
   即使依赖都已缓存、版本已由 `Package.resolved` 固定也一样。
   → 加 `-disableAutomaticPackageResolution`（依赖已缓存、版本已定，不需要它再解析）。
   实测这段从 266s 降到 53s。
2. **真编译约 230s** —— 每次从零编。
   → 缓存 `build/Build/Intermediates.noindex` + `build/Build/Products`：
   key 带「Xcode 版本 + 依赖 hash + 源码 hash」，`restore-keys` 用「Xcode 版本 + 依赖 hash -」前缀，
   源码一改就命中最近一次产物、只重编改动文件（实测本次只编 14 个文件，95s）。

**缓存不能污染结论**（用户明确要求：靠 CI 截图验收）。所以缓存只是加速手段，加了两道闸：

- 产物里写 `.xcode-version.txt` 版本标记（放在被缓存的目录内，否则归档后丢失）；
- 恢复后校验：标记缺失、或标记与当前 Xcode 版本不一致 → `rm -rf build/Build` 整块丢弃重编。

最终实测（run `52252034554`，全绿，两块缓存都命中）：

| 步骤 | 基线 | 现在 |
|---|---|---|
| 编译 App + UITest | 209s + 170s（两次编） | **261s**（含 53s 启动 + 44s 解析 + 95s 增量编） |
| 起模拟器并安装 | 212s | 36s |
| 截图 | 82s | 44s |
| UI 点击走查 | 320s | 152s |
| 打真机 ipa | 173s | 跳过 |
| **job 总计** | **17.5 min** | **约 9.4 min** |

缓存没命中（首次 / 缓存被淘汰 / 换了 Xcode）时仍是一次全量编，约 12–13 min。

---

## 修复状态（2026-12-31，T7 下线 + TXT「画线」格撤掉）

- **T7「选中即问 AI」整功能下线**（用户决定「此功能干掉」，也不再扩到 PDF / EPUB）：删 `FileReaderCore/AI/AIAssistant.swift`、`FileReaderPure/AI/{AIAnswerParser,AIAskPrompt,AIAssistantConfig}.swift`、`FileReaderUI/Reader/AIAskView.swift`、`FileReaderUI/Settings/AIAssistantView.swift`、`Tests/FileReaderPureTests/AIAssistantTests.swift`；`SettingsStore` 去掉 `aiConfig / aiKey / updateAI`；`SettingsView` 去掉「问 AI」入口与关于页里那段隐私例外；`PrivacyInfo.xcprivacy` 的 `NSPrivacyCollectedDataTypeOtherUserContent` 整块删除（`NSPrivacyAccessedAPITypes` 三段不动）。App 回到零出网。
- **TXT「画线」格撤掉（U1 收口）**：`.text` 能力表改为 `[.textSettings, .outline, .search, .listen, .bookmarks]`；`ReaderToolbarState.isHighlightActive` 及其 UI 分支删除；正文上那层热区（`highlightOverlay` / `paragraphBoxes` / `SpatialTapGesture` 坐标兜底）与 `toggleHighlightMode / toggleHighlight / paragraphBox(at:) / refreshParagraphBoxes` 一并删；`TextPaginator.paragraphBoxes` 删除，Core 两例改测仍在用的 `boxes(for:)`。
- **仍然保留**：长按 0.45s → 浮层「画线这一段」（`HighlightStore` 未动）、PDF 手写签绘那一格（PDF 无文本选择替代路径）。
- 「剩余阅读时间」：用户明确不要（已有已读百分比），从未实现。
- 本地验证：`scripts/parse-check.ps1` 全部解析通过（Sources 95 / PureTests 31 / CoreTests 6 / EPUB 6 / UITests 1）；`scripts/test-pure.ps1` `Test run with 171 tests passed`。iOS 编译门、模拟器点击走查与像素回归由 CI 给结论（见 `docs/技术选型与竞品对照.md` §12.5）。

### 收尾：CI 两处门禁全绿（2026-12-31）

- **走查第 15 步那条失败的真因**：上一轮布局改造给 PDF 顶栏写了
  `isOutlineEnabled: (outlineRoot?.numberOfChildren ?? 0) > 0`，示例 PDF 只有一页、没有 `/Outlines`，
  「目录」被永久置灰，点了没反应，面板自然开不出来（截图 `03c` 里那个灰图标）。
  `PDFOutlinePanel` 本来就有「这份 PDF 没有目录，按页码跳转」的退路，能力被一个灰图标藏掉了。
  现在 PDF、EPUB 的「目录」都不再按有没有大纲置灰，空的时候由面板自己给空态说明（`b56e94f`）。
- **像素门禁那 1.460% / 1.319%**：不是回归，是顶栏固定改造 + 撤掉「画线」格之后布局真变了，
  旧基准（`7321d3b` / `52452643017`）已经不适用。基准按「确认一次、之后锁住」重拍（`4406882`）。
- **结果（commit `4406882`）**：`ios-simulator` run `52892719264` 全绿——
  第 15 步点击走查 success、第 17 步像素回归 `02 ok 0.000%` / `03h ok 0.000%`；
  `tests` run `52892719306`（attempt 2，首轮 macOS job 是排队超时被 cancel 的）两个 job 全 success。
