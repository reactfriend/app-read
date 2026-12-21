# FileReader Bug 清单

- 基线：`b54a3bb`（工作区 clean，含拆分后的 `FileReaderPure` 层）
- 取证方式：源码逐处走查（行号可回到原文件核对）+ Windows 本机 `swift test` 纯逻辑层 71 例实跑
- 未覆盖：UI 层未在 iOS 真机/模拟器运行（本机无 Xcode）。标 ⚠️ 的条目属「代码级可判定、未实机复现」，其余均可由现有单测或纯逻辑层补测验证
- 分级：**P0** 数据丢失或核心承诺失效；**P1** 用户可感知的流程断裂；**P2** 边界、健壮性与体验瑕疵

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

- 事实：TXT 有独立路由判断，但最终仍进 `QuickLookReaderView`。字号、主题、亮度、进度全部不生效，规格 §9 对 TXT 的要求（分页、字号、进度）未落地。

### B20 阅读器没有页码、跳页与目录

- 位置：`PDFReaderView` 工具条（返回 / 批注显隐 / 设置 / 批注列表）
- 事实：规格 §10 要求底部显示「当前页 / 总页」并支持跳页、PDF 大纲目录。当前两者都没有，长文档只能一路滑。

### B21 保存批注后会把「显示批注」强制打开

- 位置：`PDFAnnotationController.save`（`:289-308`）先 `restoreHiddenAnnotations()`，再 `isAnnotationDisplayEnabled = true`
- 事实：隐藏态是用户手动设的；保存后 UI 状态被改回显示。
- 后果：读者习惯隐藏批注看书，每次保存退出再进来，页面又满是高亮。
- 修法：保存前恢复显示（PDFKit 写回的必要条件），保存后按保存前的可见性重新 `setAnnotationsHidden`，并同步工具条标题。

### B22 最近阅读的行不会因外部删除而自愈

- 位置：`RecentView.reload`（只读持久化记录）、`RootTabView.launch`（启动时 `reconcile` 一次）
- 事实：App 运行中被「文件」App 或 iCloud 删掉的文件，会一直在最近阅读里显示，点进去才提示不存在并清理。
- 修法：`RecentView` 出现时（`.task` / `scenePhase == .active`）调一次 `PersistenceCascade.reconcile` 再 reload。

### B23 体积上限在 `fileSize` 读不到时形同失效

- 位置：`LibraryStore.swift:126-127`、`:201`
- 事实：`fileSize` 为 `nil`（iCloud 未下载的占位文件、部分安全作用域 URL）时按 `0` 处理，`validateFileSize(0)` 必然通过。
- 后果：>500MB 的文件绕过校验被复制进沙盒，可能撞上空间预检失败或写到一半失败。
- 修法：读不到体积时改用 `totalFileAllocatedSize` / `fileAllocatedSize`，仍读不到就按「未知体积」放行但在复制后复查实际字节数，超限则删除并提示。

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

## F. 哪些能在 Windows 上直接验证

| 条目 | 验证方式 |
|---|---|
| B01、B02、B23 | 纯逻辑层，临时目录写 XCTest 即可，`pwsh -File scripts/test-pure.ps1` 能跑 |
| B04、B08、B13 | 需要先把级联/键映射逻辑从 UI 下沉到 `FileReaderPure` 或 Core，才能脱离 iOS 测 |
| B15 | 纯层 `InboxIntake` 可本机实测（14 例 + harness 8 项）；`onOpenURL` 实际投递必须真机/模拟器 |
| B18（EPUB） | 纯层 `EpubLocation` / `EpubStyle` 本机实测（11 例 + harness 11 项）；**Readium 渲染必须 macOS + 模拟器**，本机只能语法解析 |
| B03、B05、B06、B07、B17、B21、B22 | 必须真机或模拟器（PDFKit / SwiftUI 行为），本机只能做到「代码级判定」 |
