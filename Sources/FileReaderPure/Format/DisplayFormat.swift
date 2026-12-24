import Foundation

/// 全 App 统一的日期与体积写法。
///
/// 定这两个格式的理由：列表、信息面板、回收站、最近阅读都在显示同一类值，
/// 各写一套就会出现「列表 22/12/2026、信息面板 2026年12月22日」这种不一致。
///
/// - 日期：`yyyy-MM-dd`，处处一致、只到天，不显示时分秒（需求：日期不要精确到时分秒）。
/// - 体积：不足 1 KB 直接用字节（`559 B`）；再往上是 `KB` / `MB` / `G` 三个单位
///   （1024 进制，与「文件」显示一致），个位数保留一位小数（`1.2 MB`），
///   两位数以上取整（`12 MB`），避免 `1.0 KB` 这类噪声。
public enum DisplayFormat {

    // MARK: - 日期

    public static func date(_ date: Date) -> String {
        formatter("yyyy-MM-dd").string(from: date)
    }

    /// 历史调用点还在用 `dateTime` 这个名字；口径已统一成「只到天」，
    /// 保留入口是为了不再扩散一遍改名（调用方语义上仍是「某个时间点的日期」）。
    public static func dateTime(_ date: Date) -> String {
        self.date(date)
    }

    /// 每次新建：`DateFormatter` 不是 `Sendable`，挂在全局常量上会在 Swift 6 并发检查里报错。
    /// 单行渲染的开销可以接受，格式化也不是热路径。
    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    // MARK: - 相对时间

    /// 「最近阅读」右侧那一段。系统自带的相对格式跟着语言走，中文界面里会冒出
    /// `13 seconds ago`，所以自己算：一周内说多久之前，再往前直接给日期。
    public static func relative(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        // 时钟回拨或未来时间：不写「-3 分钟前」，直接给日期
        guard seconds >= 0 else { return self.date(date) }

        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
        if seconds < 86_400 { return "\(Int(seconds / 3600)) 小时前" }
        if seconds < 7 * 86_400 { return "\(Int(seconds / 86_400)) 天前" }
        return self.date(date)
    }

    // MARK: - 体积

    public static func byteSize(_ bytes: Int64) -> String {
        let kb = 1024.0
        let count = max(Double(bytes), 0)

        // 不足 1 KB 直接给字节：`0.5 KB` 看不出是 512 B 还是 559 B，
        // 而小文件恰恰是用户会去核对体积的那一类（空笔记、签名戳）。
        if count < kb { return "\(Int64(max(bytes, 0))) B" }

        let value: Double
        let unit: String
        if count >= kb * kb * kb {
            value = count / (kb * kb * kb)
            unit = "G"
        } else if count >= kb * kb {
            value = count / (kb * kb)
            unit = "MB"
        } else {
            value = count / kb
            unit = "KB"
        }

        // 个位数留一位小数，其余取整；四舍五入后落到 10 的（如 9.97 → 10.0）也按取整写。
        let rounded = value < 9.95 ? String(format: "%.1f", value) : String(format: "%.0f", value)
        return "\(rounded) \(unit)"
    }
}
