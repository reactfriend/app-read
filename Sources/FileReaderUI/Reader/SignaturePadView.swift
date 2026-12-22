#if !os(macOS)
import SwiftUI
import UIKit

/// 手写签名面板（文档 §6.2）：框内写完点「插入」，转成透明底图片交给阅读器落成注释。
///
/// 笔画按 0…1 归一化保存，渲染时再乘以输出尺寸，因此画布多大都不影响签名清晰度。
struct SignaturePadView: View {

    let onCancel: () -> Void
    let onFinish: (UIImage) -> Void

    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []

    private let canvasHeight: CGFloat = 260

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Tokens.Spacing.l) {
                canvas
                Text("签名会以图片注释插入当前页右下角，随批注一起保存到 PDF。")
                    .font(Tokens.textStyle(.footnote))
                    .foregroundStyle(Tokens.UI.secondaryLabel)
                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle("手写签名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("清除", action: clear)
                        .disabled(isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("插入") {
                        if let image = render() { onFinish(image) }
                    }
                    .disabled(isEmpty)
                }
            }
        }
    }

    private var isEmpty: Bool {
        strokes.isEmpty && current.isEmpty
    }

    private var canvas: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                for stroke in strokes + (current.isEmpty ? [] : [current]) where stroke.count > 1 {
                    var path = Path()
                    path.move(to: point(stroke[0], in: size))
                    for value in stroke.dropFirst() { path.addLine(to: point(value, in: size)) }
                    context.stroke(
                        path,
                        with: .color(Tokens.UI.signatureInk),
                        style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
                    )
                }
            }
            // 纸面固定白色、笔画固定黑色：屏幕上看到的和写进 PDF 的保持一致
            .background(Tokens.UI.signaturePaper)
            .clipShape(RoundedRectangle(cornerRadius: Tokens.cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Tokens.cornerRadius, style: .continuous)
                    .strokeBorder(Tokens.UI.separator)
            }
            .overlay {
                if isEmpty {
                    Text("在框内手写签名")
                        .foregroundStyle(Tokens.UI.secondaryLabel)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        current.append(normalize(value.location, in: proxy.size))
                    }
                    .onEnded { _ in
                        if current.count > 1 { strokes.append(current) }
                        current = []
                    }
            )
        }
        .frame(height: canvasHeight)
    }

    private func clear() {
        strokes = []
        current = []
    }

    private func normalize(_ value: CGPoint, in size: CGSize) -> CGPoint {
        guard size.width > 0, size.height > 0 else { return .zero }
        return CGPoint(
            x: min(max(value.x / size.width, 0), 1),
            y: min(max(value.y / size.height, 0), 1)
        )
    }

    private func point(_ value: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: value.x * size.width, y: value.y * size.height)
    }

    /// 透明底 + 黑色笔画：压在 PDF 上不会盖住正文。
    private func render() -> UIImage? {
        let size = CGSize(width: 600, height: 220)
        let all = strokes + (current.isEmpty ? [] : [current])
        guard all.contains(where: { $0.count > 1 }) else { return nil }

        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            cg.setStrokeColor(UIColor.black.cgColor)
            cg.setLineWidth(4)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            for stroke in all where stroke.count > 1 {
                cg.beginPath()
                cg.move(to: point(stroke[0], in: size))
                for value in stroke.dropFirst() { cg.addLine(to: point(value, in: size)) }
                cg.strokePath()
            }
        }
    }
}
#endif
