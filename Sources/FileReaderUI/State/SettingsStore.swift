import Foundation
import Observation
import FileReaderCore

/// 全局设置 + 文件级覆盖的持久化。存 UserDefaults（JSON），不引入数据库。
@Observable
public final class SettingsStore {

    public private(set) var global: ReaderSettings
    private var overrides: [String: ReaderSettings.Override]

    private let defaults: UserDefaults
    private let globalKey = "reader.settings.global"
    private let overrideKey = "reader.settings.overrides"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.global = Self.decode(ReaderSettings.self, from: defaults.data(forKey: globalKey)) ?? ReaderSettings()
        self.overrides = Self.decode([String: ReaderSettings.Override].self, from: defaults.data(forKey: overrideKey)) ?? [:]
    }

    // MARK: - 读取

    public func settings(for fileURL: URL) -> ReaderSettings {
        global.resolved(with: overrides[fileURL.path])
    }

    public func hasOverride(for fileURL: URL) -> Bool {
        !(overrides[fileURL.path]?.isEmpty ?? true)
    }

    // MARK: - 修改

    /// 设置页：改全局默认，并清空所有文件级覆盖（文档 §10）。
    public func updateGlobal(_ settings: ReaderSettings) {
        global = settings
        overrides.removeAll()
        persist()
    }

    /// 阅读器内：只作用于当前文件，存差异项。
    public func setOverride(for fileURL: URL, settings: ReaderSettings) {
        let diff = settings.difference(from: global)
        if diff.isEmpty {
            overrides.removeValue(forKey: fileURL.path)
        } else {
            overrides[fileURL.path] = diff
        }
        persist()
    }

    public func clearOverride(for fileURL: URL) {
        overrides.removeValue(forKey: fileURL.path)
        persist()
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