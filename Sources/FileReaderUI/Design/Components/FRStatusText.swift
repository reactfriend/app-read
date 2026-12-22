#if !os(macOS)
import SwiftUI

/// 一句状态文字：正常提示走次要灰，出错走系统红。
///
/// 原来重命名面板写 `foregroundStyle(.red)`、批量改名写一遍、密码面板写三元表达式，
/// 三处的字号和色值还不完全一致。这里只留两种语义，深浅色都由系统色自己处理。
struct FRStatusText: View {

    enum Kind {
        case hint
        case error
    }

    let text: String
    var kind: Kind = .hint

    var body: some View {
        Text(text)
            .font(Tokens.textStyle(.footnote))
            .foregroundStyle(kind == .error ? Tokens.UI.danger : Tokens.UI.secondaryLabel)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
