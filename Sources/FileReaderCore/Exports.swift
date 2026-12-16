// `FileReaderCore` 对外的大量公共类型其实是纯逻辑层（`FileRoute`、`ReaderSettings`、`TrashEntry`…）。
// 这里把 `FileReaderPure` 重新导出，让 `FileReaderUI` 与测试继续只写 `import FileReaderCore`
// 就能看到全部符号，不必逐个文件补 import。

@_exported import FileReaderPure