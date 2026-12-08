import SwiftUI

enum Ink {
    static let base = Color(red: 0.040, green: 0.054, blue: 0.081)
    static let panel = Color(red: 0.083, green: 0.109, blue: 0.149)
    static let text = Color(red: 0.91, green: 0.94, blue: 0.98)
    static let muted = Color(red: 0.62, green: 0.68, blue: 0.76)
    static let faint = Color(red: 0.49, green: 0.56, blue: 0.66)
    static let aqua = Color(red: 0.34, green: 0.91, blue: 0.83)
    static let lilac = Color(red: 0.69, green: 0.60, blue: 1.0)
    static let amber = Color(red: 1.00, green: 0.77, blue: 0.43)
    static let sky = Color(red: 0.51, green: 0.77, blue: 1)
    static let coral = Color(red: 1, green: 0.63, blue: 0.54)
    static let lime = Color(red: 0.67, green: 0.88, blue: 0.60)
}

struct Surface<Content: View>: View {
    var tint: Color = Ink.sky
    var padding: CGFloat = 18
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.072), .white.opacity(0.018)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .background(Ink.panel.opacity(0.86), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.14), tint.opacity(0.09), .white.opacity(0.075)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    .allowsHitTesting(false)
            }
    }
}

struct Glyph: View {
    let name: String, color: Color
    var body: some View {
        Image(systemName: name)
            .font(.system(size: 13, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(color)
            .frame(width: 27, height: 27)
            .background(color.opacity(0.105), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }
}

struct CardTitle: View {
    let name: String, symbol: String, color: Color
    var body: some View {
        HStack(spacing: 9) {
            Glyph(name: symbol, color: color)
            Text(name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.text)
        }
    }
}

struct Meter: View {
    let percent: Double?, color: Color
    var height: CGFloat = 5
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.075))
                if let percent, percent > 0 {
                    Capsule().fill(LinearGradient(colors: [color.opacity(0.7), color], startPoint: .leading, endPoint: .trailing))
                        .frame(width: min(proxy.size.width, max(1, proxy.size.width * min(100, percent) / 100)))
                }
            }
        }.frame(height: height).accessibilityHidden(true)
    }
}

struct LargeValue: View {
    let value: String
    var unit: String = ""
    var size: CGFloat = 34
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value).font(.system(size: size, weight: .medium, design: .rounded)).monospacedDigit()
                .foregroundStyle(Ink.text)
            if !unit.isEmpty && value != "—" {
                Text(unit).font(.system(size: size * 0.48, weight: .medium, design: .rounded)).foregroundStyle(Ink.muted)
            }
        }.lineLimit(1).minimumScaleFactor(0.72)
    }
}

struct Legend: View {
    let text: String, color: Color
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.muted)
        }
    }
}

struct Readout: View {
    let label: String, value: String, color: Color, symbol: String
    var detail: String = ""
    var body: some View {
        Surface(tint: color) {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(name: label, symbol: symbol, color: color)
                LargeValue(value: value, size: 29)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension View {
    @ViewBuilder
    func silicaGlass<S: Shape>(tint: Color = .clear, regular: Bool = false, in shape: S) -> some View {
        #if SILICA_LIQUID_GLASS
        if #available(macOS 26.0, *) {
            glassEffect((regular ? Glass.regular : Glass.clear).tint(tint), in: shape)
        } else {
            background(.thinMaterial, in: shape).background(tint, in: shape)
        }
        #else
        background(.thinMaterial, in: shape).background(tint, in: shape)
        #endif
    }
}
