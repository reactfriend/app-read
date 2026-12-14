import Foundation
import SwiftData

/// 文档 §12：本地存储 = 文件系统（正文）+ SwiftData（旁挂记录）。
///
/// SwiftData 只放「丢了不影响文件本身」的东西：最近阅读、待同步标记。
/// 文件索引不进库——列表永远现读 `FileManager`，库坏了最多丢阅读记录。
public enum PersistenceSchema {

    public static let models: [any PersistentModel.Type] = [
        RecentFile.self,
        PendingAnnotationSync.self
    ]

    public static var schema: Schema {
        Schema(models)
    }

    /// - Parameter inMemory: 单测用内存库，不落盘。
    public static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema, configurations: configuration)
    }

    /// App 入口用的共享容器。磁盘库建不起来时退回内存库：
    /// 宁可这次启动丢阅读记录，也不能让 App 打不开文件。
    public static let shared: ModelContainer = {
        if let container = try? makeContainer() { return container }
        if let fallback = try? makeContainer(inMemory: true) { return fallback }
        fatalError("SwiftData 内存库也无法创建")
    }()
}