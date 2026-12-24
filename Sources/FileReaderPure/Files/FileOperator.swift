import Foundation

/// 文件操作错误，文案直接用于 alert。
public enum FileOperationError: Error, Equatable, Sendable {
    case itemNotFound
    case notADirectory(String)
    case notAFile(String)
    case destinationInsideSelf
    case invalidName(String)
    case nameConflict(String)
    case rootTooFull(String)
    case failed(String)

    public var message: String {
        switch self {
        case .itemNotFound:
            return "文件已不存在，可能已被其他操作删除"
        case .notADirectory(let name):
            return "「\(name)」不是文件夹，不能作为移动目标"
        case .notAFile(let name):
            return "「\(name)」是文件夹，暂不支持复制文件夹"
        case .destinationInsideSelf:
            return "不能把文件夹移动到自己或自己的子文件夹里"
        case .invalidName(let reason):
            return reason
        case .nameConflict(let name):
            return "同层已存在「\(name)」，请换一个名称"
        case .rootTooFull(let reason):
            return reason
        case .failed(let reason):
            return "操作失败：\(reason)"
        }
    }
}

/// 文件库的文件操作：重命名 / 移动 / 复制。
///
/// 命名口径按文档 §4.1 分两类：
/// - 用户主动输入（重命名）冲突时**阻止**并提示，保持原名；
/// - 系统自动落位（移动）冲突时自动改名 `名称 1.ext` 递增。
///
/// 文件夹不参与复制（文档口径），`duplicate` 遇到文件夹直接拒绝。
public struct FileOperator {

    public let rootURL: URL
    private let fileManager: FileManager

    public init(rootURL: URL, fileManager: FileManager = .default) {
        self.rootURL = rootURL
        self.fileManager = fileManager
    }

    // MARK: - 重命名

    /// 用户主动重命名。允许改后缀（UI 负责风险提示），但同名冲突一律阻止。
    @discardableResult
    public func rename(_ url: URL, to rawName: String) throws -> URL {
        let name: String
        do {
            name = try FileNaming.validateUserInput(rawName)
        } catch let error as FileNamingError {
            throw FileOperationError.invalidName(error.message)
        }

        guard fileManager.fileExists(atPath: url.path) else { throw FileOperationError.itemNotFound }
        let current = url.lastPathComponent
        if name == current { return url }

        let parent = url.deletingLastPathComponent()
        let siblings = (try? fileManager.contentsOfDirectory(atPath: parent.path)) ?? []
        let taken = siblings
            .filter { $0 != current }
            .contains { $0.compare(name, options: .caseInsensitive) == .orderedSame }
        if taken { throw FileOperationError.nameConflict(name) }

        let destination = parent.appendingPathComponent(name, isDirectory: isDirectory(url))

        // 仅改大小写（a.txt → A.txt）在大小写不敏感的文件系统上会因「已存在」失败，走一次中转
        if current.compare(name, options: .caseInsensitive) == .orderedSame {
            let temp = parent.appendingPathComponent(".rename-\(UUID().uuidString)")
            do {
                try fileManager.moveItem(at: url, to: temp)
                do {
                    try fileManager.moveItem(at: temp, to: destination)
                } catch {
                    try? fileManager.moveItem(at: temp, to: url)
                    throw FileOperationError.failed(error.localizedDescription)
                }
            } catch let error as FileOperationError {
                throw error
            } catch {
                throw FileOperationError.failed(error.localizedDescription)
            }
            return destination
        }

        do {
            try fileManager.moveItem(at: url, to: destination)
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
        return destination
    }

    // MARK: - 移动

    /// 把文件或文件夹移动到指定目录。目标已是当前父目录时视为无操作。
    @discardableResult
    public func move(_ url: URL, into directory: URL) throws -> URL {
        guard fileManager.fileExists(atPath: url.path) else { throw FileOperationError.itemNotFound }

        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue else {
            throw FileOperationError.notADirectory(directory.lastPathComponent)
        }

        // 文件夹不能移进自己或自己的子孙；文件也一并拦，避免路径拼接意外
        if PathRelation.isSameOrDescendant(directory, of: url) {
            throw FileOperationError.destinationInsideSelf
        }

        let parent = url.deletingLastPathComponent()
        if PathRelation.normalizedPath(parent) == PathRelation.normalizedPath(directory) {
            return url
        }

        let siblings = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        // 文档 §5 的根目录 30 项上限（B33）：导入与新建文件夹都拦了，
        // 「移动到根目录」这条同层入口若不拦，上限就只是摆设。
        if PathRelation.normalizedPath(directory) == PathRelation.normalizedPath(rootURL),
           let violation = ImportLimits.validateRootItems(existing: siblings.count, adding: 1) {
            throw FileOperationError.rootTooFull(violation.message)
        }
        let split = FileNaming.split(url.lastPathComponent)
        let candidate = FileNaming.uniqueName(
            base: isDirectory(url) ? url.lastPathComponent : split.base,
            pathExtension: isDirectory(url) ? nil : split.pathExtension,
            existing: siblings
        )
        let destination = directory.appendingPathComponent(candidate, isDirectory: isDirectory(url))

        do {
            try fileManager.moveItem(at: url, to: destination)
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
        return destination
    }

    // MARK: - 复制

    /// 在同目录复制一份，命名 `名称 副本.ext`，再冲突则 `名称 副本 2.ext`。
    @discardableResult
    public func duplicate(_ url: URL) throws -> URL {
        guard fileManager.fileExists(atPath: url.path) else { throw FileOperationError.itemNotFound }
        if isDirectory(url) { throw FileOperationError.notAFile(url.lastPathComponent) }

        let parent = url.deletingLastPathComponent()
        let siblings = (try? fileManager.contentsOfDirectory(atPath: parent.path)) ?? []
        let split = FileNaming.split(url.lastPathComponent)
        let candidate = FileNaming.uniqueName(
            base: split.base,
            pathExtension: split.pathExtension,
            existing: siblings,
            strategy: .pasteCopy
        )
        let destination = parent.appendingPathComponent(candidate)

        do {
            try fileManager.copyItem(at: url, to: destination)
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
        return destination
    }

    // MARK: - 内部

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        _ = fileManager.fileExists(atPath: url.path, isDirectory: &isDir)
        return isDir.boolValue
    }
}