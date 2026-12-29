#if !os(macOS)
import Foundation
import Observation
import FileReaderCore

/// 全局设置 + 文件级覆盖的持久化。存 UserDefaults（JSON），不引入数据库。
///
/// 文件级覆盖的键一律是**库内相对路径**（如 `报告/年报.pdf`），不是绝对路径：
/// 沙盒容器 UUID 会变、用户会改名移动，绝对路径一旦变就丢设置（BUG 清单 B08）。
@Observable
public final class SettingsStore {

    public private(set) var global: ReaderSettings
    /// 「问 AI」的开关 / 地址 / 模型 / 授权版本（T7）。默认关闭，没有授权就没有发送入口。
    public private(set) var aiConfig: AIAssistantConfig
    private var overrides: [String: ReaderSettings.Override]

    /// 库根（Documents）。键相对它计算，所以换设备/换容器不影响。
    private let rootURL: URL

    private let defaults: UserDefaults
    private let globalKey = "reader.settings.global"
    private let overrideKey = "reader.settings.overrides"
    private let aiKey = "reader.ai.config"

    public init(defaults: UserDefaults = .standard, rootURL: URL? = nil) {
        self.defaults = defaults
        self.rootURL = rootURL
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        self.global = Self.decode(ReaderSettings.self, from: defaults.data(forKey: globalKey)) ?? ReaderSettings()
        self.aiConfig = Self.decode(AIAssistantConfig.self, from: defaults.data(forKey: aiKey)) ?? AIAssistantConfig()

        let stored = Self.decode([String: ReaderSettings.Override].self, from: defaults.data(forKey: overrideKey)) ?? [:]
        let migrated = Self.migrated(stored, rootURL: self.rootURL)
        self.overrides = migrated
        // 老版本按绝对路径存过：迁移后立刻落盘，避免每次启动都重算
        if migrated != stored { persist() }
    }

    // MARK: - 读取

    /// 从 `defaults` 重读全局默认与全部覆盖（BUG 清单 B28）。
    ///
    /// 每个 `persist()` 都是全量覆写，所以任何一次写之前都得先看到磁盘上的最新真相：
    /// 否则阅读器里刚写的文件级覆盖，会被文件库那份陈旧副本的 `rekey` 直接抹掉。
    public func reload() {
        global = Self.decode(ReaderSettings.self, from: defaults.data(forKey: globalKey)) ?? global
        aiConfig = Self.decode(AIAssistantConfig.self, from: defaults.data(forKey: aiKey)) ?? aiConfig
        let stored = Self.decode([String: ReaderSettings.Override].self, from: defaults.data(forKey: overrideKey)) ?? [:]
        let migrated = Self.migrated(stored, rootURL: rootURL)
        overrides = migrated
        if migrated != stored { persist() }
    }

    public func settings(for fileURL: URL) -> ReaderSettings {
        global.resolved(with: overrides[key(for: fileURL)])
    }

    public func hasOverride(for fileURL: URL) -> Bool {
        !(overrides[key(for: fileURL)]?.isEmpty ?? true)
    }

    // MARK: - 修改

    /// 设置页：改全局默认，并清空所有文件级覆盖（文档 §10）。
    public func updateGlobal(_ settings: ReaderSettings) {
        reload()
        global = settings
        overrides.removeAll()
        persist()
    }

    /// 阅读器内：只作用于当前文件，存差异项。
    public func setOverride(for fileURL: URL, settings: ReaderSettings) {
        reload()
        let key = key(for: fileURL)
        guard !key.isEmpty else { return }
        let diff = settings.difference(from: global)
        if diff.isEmpty {
            overrides.removeValue(forKey: key)
        } else {
            overrides[key] = diff
        }
        persist()
    }

    public func clearOverride(for fileURL: URL) {
        reload()
        overrides.removeValue(forKey: key(for: fileURL))
        persist()
    }

    /// 设置页：「问 AI」开关 / 地址 / 模型 / 授权版本。只存配置，不存正文与密钥。
    public func updateAI(_ config: AIAssistantConfig) {
        reload()
        aiConfig = config
        defaults.set(Self.encode(config), forKey: aiKey)
    }

    // MARK: - 跟随改名 / 移动（BUG 清单 B08 / B27）

    /// 改名或移动后把设置带到新路径；`oldURL` 是文件夹时连子树一并迁。
    public func rekey(from oldURL: URL, to newURL: URL) {
        rekey(relativePath: key(for: oldURL), to: key(for: newURL))
    }

    /// 回收站恢复只拿得到「原相对路径 + 新落位 URL」，所以再留一个这类入口（B27）。
    public func rekey(relativePath oldPath: String, toURL newURL: URL) {
        rekey(relativePath: oldPath, to: key(for: newURL))
    }

    /// 库内相对路径（不是绝对路径）。读不到库内位置时返回空串。
    public func relativePath(of url: URL) -> String {
        key(for: url)
    }

    /// 两侧都用相对路径的底层实现。`oldPath` 是文件夹时按前缀迁整个子树。
    public func rekey(relativePath oldPath: String, to newPath: String) {
        guard !oldPath.isEmpty, !newPath.isEmpty, oldPath != newPath else { return }
        // 书签 / EPUB 书签 / 画线也挂在这一步：没有设置覆盖的文件同样要带走阅读痕迹，
        // 所以放在下面的 `mapping.isEmpty` 早退之前
        ReadingSidecars.rekey(from: oldPath, to: newPath)

        reload()
        let mapping = SettingsScope.rekeyed(overrides.keys, from: oldPath, to: newPath)
        guard !mapping.isEmpty else { return }

        var next: [String: ReaderSettings.Override] = [:]
        for (rawKey, value) in overrides {
            next[mapping[rawKey] ?? rawKey] = value
        }
        overrides = next
        persist()
    }

    /// 彻底删除（回收站 purge / 清空回收站）后清键，别让死键一直攒着。
    public func removeOverrides(under url: URL) {
        removeOverrides(relativePath: key(for: url))
    }

    /// 回收站只拿得到相对路径（文件已不在原位），单独留一个按相对路径清理的入口。
    public func removeOverrides(relativePath: String) {
        let base = relativePath.hasPrefix("/")
            ? key(for: URL(fileURLWithPath: relativePath))
            : relativePath
        // 文件真被清掉了：书签 / EPUB 书签 / 画线也别留着死键
        ReadingSidecars.remove(under: base)

        reload()
        let doomed = SettingsScope.keysToRemove(under: base, in: overrides.keys)
        guard !doomed.isEmpty else { return }
        for item in doomed { overrides.removeValue(forKey: item) }
        persist()
    }

    // MARK: - 键与迁移

    private func key(for fileURL: URL) -> String {
        SettingsScope.key(for: fileURL, in: rootURL)
    }

    /// 把历史绝对路径键折算成相对键；库外的键无法再命中，直接丢弃。
    private static func migrated(
        _ stored: [String: ReaderSettings.Override],
        rootURL: URL
    ) -> [String: ReaderSettings.Override] {
        let mapping = SettingsScope.migratedKeys(from: stored.keys, root: rootURL)
        var result: [String: ReaderSettings.Override] = [:]
        for (rawKey, value) in stored {
            guard let newKey = mapping[rawKey] else { continue }
            result[newKey] = value
        }
        return result
    }

    // MARK: - 存储

    private func persist() {
        defaults.set(Self.encode(global), forKey: globalKey)
        defaults.set(Self.encode(overrides), forKey: overrideKey)
    }

    private static func encode<T: Encodable>(_ value: T) -> Data? {
        try? JSONEncoder().encode(value)
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
#endif
