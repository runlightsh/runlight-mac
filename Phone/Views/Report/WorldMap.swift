import SwiftUI

/// The dashboard's world map, from the same files every Runlight install serves (Natural Earth through world-atlas,
/// in the Equal Earth projection), copied into the app from Runlight's packages/php/assets.
struct World: Decodable, Sendable {
    struct Shape: Decodable, Sendable {
        let id: String
        let d: String
    }

    let w: Double
    let h: Double
    let shapes: [Shape]
    var centres: [String: [Double]]?

    /// Where the live map puts a town, a state, or a province, on the same projection.
    struct Places: Decodable, Sendable {
        var cities: [String: [String: [Double]]]
        var regionCities: [String: [String: [Double]]]
        var regions: [String: [Double]]
    }

    static let shared: World? = load("world")
    static let places: Places? = load("places")

    private static func load<T: Decodable>(_ name: String) -> T? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// Each country's outline, read once from its SVG path, which uses only M, L, and Z.
    @MainActor static let paths: [(id: String, path: Path)] = (shared?.shapes ?? []).map { ($0.id, Self.path($0.d)) }

    static func path(_ d: String) -> Path {
        var path = Path()
        var command: Character = "M"
        var numbers: [Double] = []
        var current = ""
        func flushNumber() {
            if let value = Double(current) { numbers.append(value) }
            current = ""
        }
        func flushPoint() {
            guard numbers.count >= 2 else { return }
            let point = CGPoint(x: numbers[0], y: numbers[1])
            if command == "M" { path.move(to: point); command = "L" } else { path.addLine(to: point) }
            numbers.removeAll()
        }
        for character in d {
            switch character {
            case "M", "L":
                flushNumber(); flushPoint()
                command = character
            case "Z":
                flushNumber(); flushPoint()
                path.closeSubpath()
            case ",":
                flushNumber()
            case "-":
                flushNumber(); flushPoint()
                current = "-"
            default:
                current.append(character)
            }
            if numbers.count == 2 { flushPoint() }
        }
        flushNumber(); flushPoint()
        return path
    }

    /// The same key the dashboard uses for a place's name: no accents, lower case, words split by single spaces.
    static func placeKey(_ name: String) -> String {
        let plain = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        let words = plain.unicodeScalars.split { !CharacterSet.letters.union(.decimalDigits).contains($0) }.map { String(String.UnicodeScalarView($0)) }
        return words.joined(separator: " ")
    }

    /// Where a town goes on the map: its own dot, else its state or province, else its country, as the dashboard does.
    func spot(country: String, region: String?, city: String) -> (key: String, at: CGPoint)? {
        let key = city.isEmpty ? "" : Self.placeKey(city)
        let places = Self.places
        if !key.isEmpty, let at = (region.flatMap { places?.regionCities[$0]?[key] }) ?? places?.cities[country]?[key], at.count == 2 {
            return ("\(country)|\(region ?? "")|\(key)", CGPoint(x: at[0], y: at[1]))
        }
        if let region, let at = places?.regions[region], at.count == 2 { return ("\(country)|\(region)", CGPoint(x: at[0], y: at[1])) }
        if let at = centres?[country], at.count == 2 { return (country, CGPoint(x: at[0], y: at[1])) }
        return nil
    }
}

/// Countries shaded by their visitors, in the dashboard's six steps, on a square-root scale so a few big countries
/// don't wash out the rest. Tapping a country with visitors filters the screen by it.
struct CountryMap: View {
    let rows: [BreakdownRow]
    let onTap: (String) -> Void
    @State private var picked: String?

    var body: some View {
        if let world = World.shared {
            let visitors = Dictionary(rows.map { ($0.value, $0.visitors) }, uniquingKeysWith: +)
            let peak = rows.map(\.visitors).max() ?? 0
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { geometry in
                    let scale = geometry.size.width / world.w
                    ZStack(alignment: .topLeading) {
                        ForEach(World.paths, id: \.id) { shape in
                            let count = visitors[shape.id] ?? 0
                            shape.path
                                .applying(CGAffineTransform(scaleX: scale, y: scale))
                                .fill(Self.colour(count, peak: peak))
                            shape.path
                                .applying(CGAffineTransform(scaleX: scale, y: scale))
                                .stroke(picked == shape.id ? Dash.ink : Dash.card, lineWidth: picked == shape.id ? 1.2 : 0.5)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        let point = CGPoint(x: location.x / scale, y: location.y / scale)
                        let hit = World.paths.first { $0.path.contains(point) }?.id
                        picked = hit
                    }
                }
                .aspectRatio(world.w / world.h, contentMode: .fit)
                .accessibilityElement()
                .accessibilityLabel("World map. " + rows.prefix(5).map { "\(Locale.current.localizedString(forRegionCode: $0.value) ?? $0.value) \($0.visitors)" }.joined(separator: ", "))
                HStack(spacing: 4) {
                    if let picked {
                        let count = visitors[picked] ?? 0
                        Text("\(DimensionText.flag(picked) ?? "") \(Locale.current.localizedString(forRegionCode: picked) ?? picked)")
                            .fontWeight(.semibold)
                            .foregroundStyle(Dash.ink)
                        Text(count > 0 ? "\(count.formatted(.number)) visitors" : "No visitors")
                            .foregroundStyle(Dash.muted)
                        if count > 0 {
                            Button("Filter") { onTap(picked); self.picked = nil }
                                .font(.footnote.weight(.semibold))
                                .padding(.leading, 4)
                        }
                    }
                    Spacer()
                    Text("Fewer")
                    ForEach(1...6, id: \.self) { step in
                        RoundedRectangle(cornerRadius: 2).fill(Dash.steps[step - 1]).frame(width: 11, height: 11)
                    }
                    Text("More")
                }
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(Dash.faint)
            }
        }
    }

    static func colour(_ count: Int, peak: Int) -> Color {
        guard count > 0, peak > 0 else { return Dash.barHover }
        // The dashboard's steps: the square root of the share of the busiest country, in sixths, rounded up.
        let step = max(1, Int(((Double(count) / Double(peak)).squareRoot() * 6).rounded(.up)))
        return Dash.steps[min(6, step) - 1]
    }
}

/// The world with a dot where people are now, sized by how many, and a fainter one where someone was in the last
/// half hour, as the dashboard's live map.
struct LiveMap: View {
    let live: Realtime
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Dot: Identifiable {
        let id: String
        let at: CGPoint
        var count: Int
    }

    var body: some View {
        if let world = World.shared {
            let dots = Self.dots(world, live)
            let past = Self.past(world, live, now: Set(dots.map(\.id)))
            let peak = max(1, dots.map(\.count).max() ?? 1)
            let here = Set((live.countries ?? []).map(\.value))
            GeometryReader { geometry in
                let scale = geometry.size.width / world.w
                ZStack(alignment: .topLeading) {
                    ForEach(World.paths, id: \.id) { shape in
                        shape.path
                            .applying(CGAffineTransform(scaleX: scale, y: scale))
                            .fill(Dash.ink.opacity(here.contains(shape.id) ? 0.14 : 0.08))
                    }
                    ForEach(past) { dot in
                        Circle()
                            .fill(Dash.faint.opacity(0.55))
                            .frame(width: 5.2 * scale, height: 5.2 * scale)
                            .position(x: dot.at.x * scale, y: dot.at.y * scale)
                    }
                    ForEach(dots.sorted { $0.count > $1.count }) { dot in
                        let radius = (3.2 + (Double(dot.count) / Double(peak)).squareRoot() * 5.5) * scale
                        Circle()
                            .fill(Palette.lamp)
                            .frame(width: radius * 2, height: radius * 2)
                            .scaleEffect(pulse ? 2.4 : 1)
                            .opacity(pulse ? 0 : 0.45)
                            .position(x: dot.at.x * scale, y: dot.at.y * scale)
                        Circle()
                            .fill(Dash.ink)
                            .overlay(Circle().strokeBorder(Dash.sunk, lineWidth: 1.5))
                            .frame(width: radius * 2, height: radius * 2)
                            .position(x: dot.at.x * scale, y: dot.at.y * scale)
                    }
                }
            }
            .aspectRatio(world.w / world.h, contentMode: .fit)
            .background(RoundedRectangle(cornerRadius: Dash.radiusSmall, style: .continuous).fill(Dash.sunk))
            .clipShape(RoundedRectangle(cornerRadius: Dash.radiusSmall, style: .continuous))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 2.4).repeatForever(autoreverses: false)) { pulse = true }
            }
            .accessibilityElement()
            .accessibilityLabel("Live map. " + (live.countries ?? []).map { "\(Locale.current.localizedString(forRegionCode: $0.value) ?? $0.value) \($0.visitors)" }.joined(separator: ", "))
        }
    }

    private static func dots(_ world: World, _ live: Realtime) -> [Dot] {
        var found: [String: Dot] = [:]
        if let cities = live.cities {
            for city in cities {
                guard let spot = world.spot(country: city.country, region: city.region, city: city.city) else { continue }
                found[spot.key, default: Dot(id: spot.key, at: spot.at, count: 0)].count += city.visitors
            }
        } else {
            for country in live.countries ?? [] {
                guard let spot = world.spot(country: country.value, region: nil, city: "") else { continue }
                found[spot.key, default: Dot(id: spot.key, at: spot.at, count: 0)].count += country.visitors
            }
        }
        return Array(found.values)
    }

    private static func past(_ world: World, _ live: Realtime, now: Set<String>) -> [Dot] {
        let regionOf = Dictionary((live.cities ?? []).map { ("\($0.country)|\($0.city)", $0.region ?? "") }, uniquingKeysWith: { a, _ in a })
        var found: [String: Dot] = [:]
        for item in live.recent ?? [] {
            guard let country = item.country, !country.isEmpty else { continue }
            let city = item.city ?? ""
            let region = regionOf["\(country)|\(city)"]
            guard let spot = world.spot(country: country, region: region, city: city), !now.contains(spot.key) else { continue }
            found[spot.key] = Dot(id: spot.key, at: spot.at, count: 0)
        }
        return Array(found.values)
    }
}
