import Foundation

/// TXT 解码（文档 §9：TXT 走原生阅读，不是 QuickLook）。
///
/// 中文 TXT 的环境很杂：记事本存 UTF-8（可能带 BOM）、Windows 老文件是 GB18030、
/// Mac 上导出的是 UTF-16。策略是「按可能性从高到低试，第一个解得通的胜出」，
/// 全部失败才返回 nil，由调用方提示「编码不支持」而不是丢一堆乱码给用户。
///
/// 纯 Foundation 实现，Windows / Linux 可单测。GB18030 / Big5 用的是
/// NSStringEncoding 的原始值（0x80000632 / 0x80000A03），Foundation 在 Apple 平台会映射到
/// CFString 的对应转换器；其他平台解不通就自然落到下一个候选。
public enum TextFileDecoder {

    /// GB18030（兼容 GBK / GB2312）。
    public static let gb18030 = String.Encoding(rawValue: 0x8000_0632)
    /// Big5（繁体）。
    public static let big5 = String.Encoding(rawValue: 0x8000_0A03)

    /// 依次尝试的顺序：UTF-8 最常见且最严格（非法字节直接失败，不会误判），
    /// 再排 UTF-16（BOM 能帮它赢在 UTF-8 之前，但无 BOM 时容易被误判，所以放后面），
    /// 最后才是中文遗留编码。
    public static let candidateEncodings: [String.Encoding] = [
        .utf8,
        .utf16,
        .utf16LittleEndian,
        .utf16BigEndian,
        gb18030,
        big5
    ]

    /// 解码一段数据；带 BOM 的输入会去掉那个不可见的 `U+FEFF`，否则正文第一行会莫名缩进半格。
    public static func decode(_ data: Data) -> String? {
        guard !data.isEmpty else { return "" }
        for encoding in candidateEncodings {
            guard let text = String(data: data, encoding: encoding) else { continue }
            return strippingBOM(text)
        }
        return nil
    }

    /// 直接读文件。文件读不出来（权限、已被删）与编码不支持都返回 nil，调用方按一种错误处理即可。
    public static func text(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }

    /// 去掉开头的 BOM（也去掉解码器偶尔留下的连续 BOM）。
    public static func strippingBOM(_ text: String) -> String {
        var result = text
        while result.unicodeScalars.first == "\u{FEFF}" {
            result.removeFirst()
        }
        return result
    }
}
