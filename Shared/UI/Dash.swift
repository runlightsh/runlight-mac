import SwiftUI

/// The dashboard's own colours and shapes, from its style.css, so the iPhone screen reads as the same product.
enum Dash {
    static let page = Color(light: 0xF5F5F6, dark: 0x0A0A0C)
    static let card = Color(light: 0xFFFFFF, dark: 0x131316)
    static let sunk = Color(light: 0xFAFAFA, dark: 0x18181C)
    static let ink = Color(light: 0x0A0A0B, dark: 0xFFFFFF)
    static let muted = Color(light: 0x52525B, dark: 0xA1A1AA)
    static let faint = Color(light: 0x6B6B73, dark: 0x8A8A94)
    static let line = Color(light: 0xE6E6E9, dark: 0x25252B)
    static let bar = Color(light: 0xF2F2F4, dark: 0x1D1D22)
    static let barHover = Color(light: 0xE8E8EB, dark: 0x27272D)
    static let warn = Color(light: 0xB45309, dark: 0xFBBF24)

    /// The series colours, in the dashboard's order.
    static let series: [Color] = [
        Color(light: 0x2A78D6, dark: 0x3987E5), Color(light: 0xEB6834, dark: 0xD95926), Color(light: 0x1BAF7A, dark: 0x199E70),
        Color(light: 0xEDA100, dark: 0xC98500), Color(light: 0xE87BA4, dark: 0xD55181), Color(light: 0x008300, dark: 0x008300),
        Color(light: 0x4A3AA7, dark: 0x9085E9), Color(light: 0xE34948, dark: 0xE66767),
    ]
    static var s1: Color { series[0] }

    /// The heatmap's six steps, fewest to most.
    static let steps: [Color] = [
        Color(light: 0xCDE2FB, dark: 0x14294A), Color(light: 0x9EC5F4, dark: 0x1A3D70), Color(light: 0x6DA7EC, dark: 0x215699),
        Color(light: 0x3987E5, dark: 0x2B6FC4), Color(light: 0x256ABF, dark: 0x3A8AEB), Color(light: 0x184F95, dark: 0x5EA6FF),
    ]

    static let good = Color(light: 0x15803D, dark: 0x4ADE80)
    static let improve = Color(light: 0xC2410C, dark: 0xFB923C)
    static let poor = Color(light: 0xB91C1C, dark: 0xF87171)
    static let goodSoft = Color(light: 0xDCFCE7, dark: 0x1B3A26)
    static let improveSoft = Color(light: 0xFFEDD5, dark: 0x3A2617)
    static let poorSoft = Color(light: 0xFEE2E2, dark: 0x3A1B1B)

    static let radius: CGFloat = 14
    static let radiusSmall: CGFloat = 9
}

/// The dashboard's small bordered tab group. It hugs its tabs when they fit; when they don't (five tabs, or
/// larger text), the group stretches to the width it has and its tabs scroll sideways inside it, keeping the
/// picked one in view, so it never runs past the edge of its box.
struct DashTabs<Value: Hashable>: View {
    let tabs: [(title: String, value: Value)]
    @Binding var selection: Value

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Dash.radiusSmall, style: .continuous) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row
                .padding(2)
                .background(shape.fill(Dash.sunk))
                .overlay(shape.strokeBorder(Dash.line))
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    // Room after the last tab, so it can scroll clear of the fade that hints there are more.
                    row.padding(2).padding(.trailing, 20)
                }
                .mask {
                    HStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .leading, endPoint: .trailing).frame(width: 24)
                    }
                }
                .background(shape.fill(Dash.sunk))
                .clipShape(shape)
                .overlay(shape.strokeBorder(Dash.line))
                .onAppear { proxy.scrollTo(selection, anchor: .center) }
                .onChange(of: selection) { _, picked in
                    withAnimation(.snappy) { proxy.scrollTo(picked, anchor: .center) }
                }
            }
        }
    }

    private var row: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.value) { tab in
                let selected = tab.value == selection
                Button {
                    selection = tab.value
                } label: {
                    Text(tab.title)
                        .font(.subheadline.weight(selected ? .medium : .regular))
                        .foregroundStyle(selected ? Dash.ink : Dash.muted)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Dash.card)
                                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Dash.line))
                                    .shadow(color: .black.opacity(0.05), radius: 1, y: 1)
                            }
                        }
                }
                .buttonStyle(.plain)
                .id(tab.value)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
    }
}

/// A bordered button the size of the dashboard's small ones, such as Show more and Filter.
struct DashButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline)
            .foregroundStyle(Dash.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(RoundedRectangle(cornerRadius: Dash.radiusSmall, style: .continuous).fill(configuration.isPressed ? Dash.bar : Dash.card))
            .overlay(RoundedRectangle(cornerRadius: Dash.radiusSmall, style: .continuous).strokeBorder(Dash.line))
    }
}

extension ButtonStyle where Self == DashButtonStyle {
    static var dash: DashButtonStyle { DashButtonStyle() }
}

/// The share of each row as one bar in the series colours, with a legend under it, as the dashboard draws
/// channels, devices, and AI agents.
struct ShareStrip: View {
    struct Part: Identifiable {
        let id: String
        let label: String
        let value: Double
    }

    let parts: [Part]

    var body: some View {
        let total = max(parts.reduce(0) { $0 + $1.value }, 1)
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                        Rectangle()
                            .fill(Dash.series[index % Dash.series.count])
                            .frame(width: max(0, (geometry.size.width - CGFloat(parts.count - 1) * 2) * part.value / total))
                    }
                }
            }
            .frame(height: 10)
            .clipShape(Capsule())
            FlowLayout(spacing: 12, lineSpacing: 4) {
                ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(Dash.series[index % Dash.series.count]).frame(width: 9, height: 9)
                        Text(part.label).foregroundStyle(Dash.muted)
                        Text(NumberText.share(part.value / total)).fontWeight(.semibold).foregroundStyle(Dash.ink)
                    }
                    .font(.footnote)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Lays its views out in rows, wrapping to the next when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = Self.size(of: view, within: width)
            if x > 0, x + size.width > width {
                y += line + lineSpacing
                x = 0
                line = 0
            }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = Self.size(of: view, within: bounds.width)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += line + lineSpacing
                x = bounds.minX
                line = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }

    /// A view's natural size, or, when that is wider than a whole line, its size at the line's width, so a long
    /// piece of text wraps or truncates inside the layout instead of running past its edge.
    private static func size(of view: LayoutSubview, within width: CGFloat) -> CGSize {
        let natural = view.sizeThatFits(.unspecified)
        guard width.isFinite, natural.width > width else { return natural }
        return view.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }
}
