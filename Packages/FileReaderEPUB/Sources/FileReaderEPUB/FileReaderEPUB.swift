import SwiftUI
import FileReaderUI

/// `FileReaderEPUB` 对外的唯一入口：把 Readium 阅读页注册到 UI 层的工厂。
///
/// 调用点在 `App/FileReaderApp.swift` 的 `init()`——必须在第一个 `ReaderView`
/// 渲染前完成注册，否则会先闪一下「引擎未加载」再变成正文。
public enum FileReaderEPUB {

    /// 幂等：重复调用只覆盖同一个入口，不会叠加。
    @MainActor
    public static func register() {
        EpubReaderFactory.register { fileURL in
            AnyView(EpubReaderView(fileURL: fileURL))
        }
    }
}
