import Charts
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct SecondarySVGPath {
    private let bytes: [UInt8]
    private var index = 0

    init(_ source: String) { bytes = Array(source.utf8) }

    mutating func parse() -> Path? {
        var path = Path()
        var point = CGPoint.zero
        var start = CGPoint.zero
        var command: UInt8 = 0
        while true {
            skipSeparators()
            guard index < bytes.count else { return path.isEmpty ? nil : path }
            if (65...90).contains(bytes[index]) || (97...122).contains(bytes[index]) {
                command = bytes[index]
                index += 1
            }
            let relative = command >= 97
            let base = relative ? point : .zero
            switch command {
            case 77, 109: // M, m
                guard let next = pair(base) else { return nil }
                path.move(to: next)
                point = next
                start = next
                command = relative ? 108 : 76
            case 76, 108: // L, l
                guard let next = pair(base) else { return nil }
                path.addLine(to: next)
                point = next
            case 72, 104: // H, h
                guard let x = number() else { return nil }
                point.x = base.x + x
                path.addLine(to: point)
            case 86, 118: // V, v
                guard let y = number() else { return nil }
                point.y = base.y + y
                path.addLine(to: point)
            case 67, 99: // C, c
                guard let first = pair(base), let second = pair(base), let next = pair(base) else { return nil }
                path.addCurve(to: next, control1: first, control2: second)
                point = next
            case 81, 113: // Q, q
                guard let control = pair(base), let next = pair(base) else { return nil }
                path.addQuadCurve(to: next, control: control)
                point = next
            case 65, 97: // A, a
                guard let rx = number(), let ry = number(), let angle = number(),
                      let large = flag(), let sweep = flag(), let next = pair(base) else { return nil }
                Self.addArc(to: &path, from: point, target: next, rx: rx, ry: ry, rotation: angle, large: large, sweep: sweep)
                point = next
            case 90, 122: // Z, z
                path.closeSubpath()
                point = start
                command = 0
            default: return nil
            }
        }
    }

    private mutating func skipSeparators() {
        while index < bytes.count, bytes[index] == 44 || bytes[index] <= 32 { index += 1 }
    }

    private mutating func number() -> CGFloat? {
        skipSeparators()
        let begin = index
        if index < bytes.count, bytes[index] == 43 || bytes[index] == 45 { index += 1 }
        while index < bytes.count, (48...57).contains(bytes[index]) { index += 1 }
        if index < bytes.count, bytes[index] == 46 {
            index += 1
            while index < bytes.count, (48...57).contains(bytes[index]) { index += 1 }
        }
        if index < bytes.count, bytes[index] == 69 || bytes[index] == 101 {
            index += 1
            if index < bytes.count, bytes[index] == 43 || bytes[index] == 45 { index += 1 }
            while index < bytes.count, (48...57).contains(bytes[index]) { index += 1 }
        }
        guard index > begin, let value = Double(String(decoding: bytes[begin..<index], as: UTF8.self)), value.isFinite else { return nil }
        return CGFloat(value)
    }

    private mutating func pair(_ base: CGPoint) -> CGPoint? {
        guard let x = number(), let y = number() else { return nil }
        return CGPoint(x: base.x + x, y: base.y + y)
    }

    private mutating func flag() -> Bool? {
        skipSeparators()
        guard index < bytes.count, bytes[index] == 48 || bytes[index] == 49 else { return nil }
        let value = bytes[index] == 49
        index += 1
        return value
    }

    // SVG 2, Appendix B.2: convert the ellipse endpoints to a transformed unit circle.
    private static func addArc(to path: inout Path, from begin: CGPoint, target end: CGPoint,
                               rx: CGFloat, ry: CGFloat, rotation: CGFloat, large: Bool, sweep: Bool) {
        guard begin != end else { return }
        var radiusX = abs(rx)
        var radiusY = abs(ry)
        guard radiusX > 0, radiusY > 0 else { path.addLine(to: end); return }
        let radians = rotation.truncatingRemainder(dividingBy: 360) * .pi / 180
        let cosine = cos(radians)
        let sine = sin(radians)
        let dx = (begin.x - end.x) / 2
        let dy = (begin.y - end.y) / 2
        let x = cosine * dx + sine * dy
        let y = -sine * dx + cosine * dy
        let radiusScale = max(1, hypot(x / radiusX, y / radiusY))
        radiusX *= radiusScale
        radiusY *= radiusScale
        let unitX = x / radiusX
        let unitY = y / radiusY
        let distance = unitX * unitX + unitY * unitY
        guard distance > 0 else { path.addLine(to: end); return }
        let multiplier = (large == sweep ? -1.0 : 1.0) * sqrt(max(0, 1 / distance - 1))
        let centerX = multiplier * unitY * radiusX
        let centerY = -multiplier * unitX * radiusY
        let from = atan2((y - centerY) / radiusY, (x - centerX) / radiusX)
        let to = atan2((-y - centerY) / radiusY, (-x - centerX) / radiusX)
        var delta = to - from
        if sweep && delta < 0 { delta += 2 * .pi }
        if !sweep && delta > 0 { delta -= 2 * .pi }
        let transform = CGAffineTransform(a: cosine * radiusX, b: sine * radiusX,
                                          c: -sine * radiusY, d: cosine * radiusY,
                                          tx: cosine * centerX - sine * centerY + (begin.x + end.x) / 2,
                                          ty: sine * centerX + cosine * centerY + (begin.y + end.y) / 2)
        path.addRelativeArc(center: .zero, radius: 1, startAngle: .radians(from), delta: .radians(delta), transform: transform)
    }
}

struct SecondaryAnatomy: View {
    let counts: [String: Int]
    var assistingCounts: [String: Int]? = nil
    var subjectFigure: Figure? = nil
    @State private var manualFigure = Figure.male
    @State private var artwork = [String: Drawing]()
    @State private var selected: String?
    @State private var loaded = false

    typealias Figure = NativeAnatomyVariant

    private var figure: Figure { subjectFigure ?? manualFigure }

    private enum Side: String, CaseIterable {
        case front, back
        var title: String { self == .front ? "正面" : "背面" }
    }

    private struct Source: Decodable { let viewBox: String; let regions: [String: [String]] }
    fileprivate struct Region: Sendable { let key: String; let paths: [Path] }
    struct Drawing: Sendable {
        fileprivate let box: CGRect
        fileprivate let regions: [Region]

        func placement(in size: CGSize) -> (scale: CGFloat, offset: CGPoint) {
            let scale = min(size.width / box.width, size.height / box.height)
            return (scale, CGPoint(x: (size.width - box.width * scale) / 2 - box.minX * scale,
                                   y: (size.height - box.height * scale) / 2 - box.minY * scale))
        }
    }

    private static let colors = [0xd5e3ff, 0xb3c9ff, 0x8caaff, 0x4f72cb, 0x273e9c].map { SpotterPalette.color(UInt32($0)) }
    private static let primaryFill = colors[4]
    private static let assistingFill = colors[2]
    private static let neutral = SpotterPalette.color(0xdce4ef)
    private static let exterior = SpotterPalette.color(0xf3f6fc)
    private static let outline = SpotterPalette.color(0xf7f9fe)
    nonisolated private static let aliases = [
        "upper-chest": "chest", "lower-chest": "chest", "upper-abs": "abs", "lower-abs": "abs",
        "front-deltoid": "front-delts", "rear-deltoid": "rear-delts", "deltoids": "side-delts",
        "upper-trapezius": "trapezius", "lower-trapezius": "trapezius", "inner-quad": "quadriceps",
        "outer-quad": "quadriceps", "rhomboids": "upper-back", "rotator-cuff": "rear-delts"
    ]
    nonisolated static func expandedMuscles(_ muscles: [String: Int]) -> [String: Int] {
        var expanded = muscles
        for (region, group) in aliases where expanded[region] == nil { expanded[region] = muscles[group] }
        return expanded
    }
    private static let names = [
        "chest": "胸大肌", "upper-chest": "胸大肌上束", "lower-chest": "胸大肌中下束", "serratus": "前锯肌",
        "trapezius": "斜方肌", "upper-trapezius": "上斜方肌", "lower-trapezius": "下斜方肌", "lats": "背阔肌",
        "upper-back": "上背", "lower-back": "下背／竖脊肌", "rhomboids": "菱形肌", "rotator-cuff": "肩袖",
        "front-delts": "三角肌前束", "side-delts": "三角肌中束", "rear-delts": "三角肌后束", "biceps": "肱二头肌",
        "triceps": "肱三头肌", "forearm": "前臂", "abs": "腹直肌", "upper-abs": "上腹", "lower-abs": "下腹",
        "obliques": "腹斜肌", "gluteal": "臀肌", "quadriceps": "股四头肌", "inner-quad": "股四头肌内侧",
        "outer-quad": "股四头肌外侧", "hamstring": "腘绳肌", "adductors": "大腿内收肌", "hip-flexors": "髋屈肌",
        "calves": "小腿后侧", "tibialis": "胫骨前肌"
    ]

    var body: some View {
        VStack(spacing: 8) {
            if subjectFigure == nil {
                SpotterSegments("肌群图体型", options: Figure.allCases, value: $manualFigure, title: \.title)
            }
            if loaded, !artwork.isEmpty {
                HStack(spacing: 9) {
                    ForEach(Side.allCases, id: \.self) { side in
                        if let drawing = artwork["\(figure.rawValue)-\(side.rawValue)"] { diagram(drawing, side: side) }
                    }
                }
                Text(selected.map(description) ?? "点图上任一区域可以查看名称")
                    .font(.caption).foregroundStyle(SpotterPalette.muted)
                legend
            } else if loaded { SecondaryNotice(message: "肌肉图暂时无法读取。") }
            else { ProgressView("正在读取肌肉图…") }
        }
        .onChange(of: figure) { _ in selected = nil }
        .task {
            artwork = await Task.detached(priority: .utility) { Self.loadArtwork() }.value
            loaded = true
        }
    }

    private func name(_ region: String) -> String? { Self.names[region] ?? Self.aliases[region].flatMap { Self.names[$0] } }

    private func count(_ region: String) -> Int {
        if assistingCounts != nil { return counts[region, default: 0] }
        return counts[region] ?? Self.aliases[region].flatMap { counts[$0] } ?? 0
    }

    private func description(_ region: String) -> String {
        let label = name(region) ?? region
        let primary = count(region)
        guard let assistingCounts else { return "\(label) · \(primary) 组" }
        let assisting = assistingCounts[region, default: 0]
        var roles = [String]()
        if primary > 0 { roles.append("主要参与 \(primary) 组") }
        if assisting > 0 { roles.append("辅助参与 \(assisting) 组") }
        return "\(label) · \(roles.isEmpty ? "未参与" : roles.joined(separator: "，"))"
    }

    @ViewBuilder private var legend: some View {
        if assistingCounts != nil {
            HStack(spacing: 6) {
                colorChip(Self.primaryFill)
                Text("主要参与")
                colorChip(Self.assistingFill).padding(.leading, 6)
                Text("辅助参与")
            }
            .font(.caption).foregroundStyle(SpotterPalette.muted)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("深蓝色表示主要参与，浅蓝色表示辅助参与")
        } else {
            HStack(spacing: 4) {
                Text("未训练")
                colorChip(Self.neutral)
                Text("少")
                ForEach(Self.colors.indices, id: \.self) { index in colorChip(Self.colors[index]) }
                Text("多")
            }
            .font(.caption2).foregroundStyle(SpotterPalette.muted)
            .accessibilityLabel("蓝色越深代表完成组数越多")
        }
    }

    private func colorChip(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 13, height: 9).accessibilityHidden(true)
    }

    private func fill(_ region: String, highest: Int) -> Color {
        let total = count(region)
        if let assistingCounts {
            if total > 0 { return Self.primaryFill }
            if assistingCounts[region, default: 0] > 0 { return Self.assistingFill }
        } else if total > 0 {
            let level = max(0, min(4, Int(ceil(Double(total) / Double(highest) * 5)) - 1))
            return Self.colors[level]
        }
        return name(region) == nil ? Self.exterior : Self.neutral
    }

    private func diagram(_ drawing: Drawing, side: Side) -> some View {
        let highest = max(1, counts.values.max() ?? 0)
        let accessible = drawing.regions.filter { region in
            name(region.key) != nil && (count(region.key) > 0 || (assistingCounts?[region.key] ?? 0) > 0)
        }.map { description($0.key) }
        return VStack(spacing: 4) {
            GeometryReader { geometry in
                Canvas { context, size in
                    let placement = drawing.placement(in: size)
                    var canvas = context
                    canvas.translateBy(x: placement.offset.x, y: placement.offset.y)
                    canvas.scaleBy(x: placement.scale, y: placement.scale)
                    for region in drawing.regions {
                        let color = fill(region.key, highest: highest)
                        for path in region.paths {
                            canvas.fill(path, with: .color(color))
                            canvas.stroke(path, with: .color(Self.outline), lineWidth: 2.3)
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { event in
                    let placement = drawing.placement(in: geometry.size)
                    guard placement.scale > 0 else { return }
                    let point = CGPoint(x: (event.location.x - placement.offset.x) / placement.scale,
                                        y: (event.location.y - placement.offset.y) / placement.scale)
                    if let region = drawing.regions.last(where: { name($0.key) != nil && $0.paths.contains { $0.contains(point) } }) {
                        selected = region.key
                        UIAccessibility.post(notification: .announcement, argument: description(region.key))
                    }
                })
            }
            .frame(height: 193)
            .accessibilityLabel("\(figure == .female ? "女性" : "男性")\(side.title)肌肉解剖图")
            .accessibilityValue(accessible.isEmpty ? "未训练" : accessible.joined(separator: "，"))
            .accessibilityAddTraits(.isImage)
            Text(side.title).font(.caption2).foregroundStyle(SpotterPalette.muted).accessibilityHidden(true)
        }.frame(maxWidth: .infinity)
    }

    nonisolated static func loadArtwork() -> [String: Drawing] { artworkCache }

    nonisolated private static let artworkCache: [String: Drawing] = {
        guard let url = Bundle.main.url(forResource: "anatomy", withExtension: "json"),
              let data = try? Data(contentsOf: url), let source = try? JSONDecoder().decode([String: Source].self, from: data) else { return [:] }
        let json = String(decoding: data, as: UTF8.self)
        let figureStarts = source.keys.compactMap { key in
            json.range(of: "\"\(key)\"").map { (key, $0.lowerBound) }
        }.sorted { $0.1 < $1.1 }
        let layers = ["head", "hair", "feet", "hands", "knees", "ankles", "neck", "gluteal", "quadriceps", "chest", "abs", "trapezius", "upper-back", "deltoids"]
        var drawings = [String: Drawing]()
        for (index, location) in figureStarts.enumerated() {
            let (key, start) = location
            guard let figure = source[key] else { continue }
            let size = figure.viewBox.split(separator: " ").compactMap { Double($0) }
            guard size.count == 4, size[2] > 0, size[3] > 0 else { continue }
            let end = figureStarts.indices.contains(index + 1) ? figureStarts[index + 1].1 : json.endIndex
            let original = json[start..<end]
            // The web keeps original JSON order for regions outside its explicit layer list.
            let positions = figure.regions.keys.reduce(into: [String: String.Index]()) { result, name in
                result[name] = original.range(of: "\"\(name)\"")?.lowerBound
            }
            let keys = figure.regions.keys.sorted { left, right in
                let a = layers.firstIndex(of: left) ?? layers.count
                let b = layers.firstIndex(of: right) ?? layers.count
                return a == b ? (positions[left] ?? end) < (positions[right] ?? end) : a < b
            }
            var regions = [Region]()
            for name in keys {
                let commands = figure.regions[name, default: []]
                let paths = commands.compactMap { command in
                    var parser = SecondarySVGPath(command)
                    return parser.parse()
                }
                guard paths.count == commands.count else { break }
                regions.append(Region(key: name, paths: paths))
            }
            guard regions.count == keys.count else { continue }
            drawings[key] = Drawing(box: CGRect(x: size[0], y: size[1], width: size[2], height: size[3]), regions: regions)
        }
        return drawings
    }()

    static func poster(_ artwork: [String: Drawing], figure: Figure, intensity: [String: Double], tile: Color) -> some View {
        HStack(spacing: 0) {
            ForEach(Side.allCases, id: \.self) { side in
                if let drawing = artwork["\(figure.rawValue)-\(side.rawValue)"] {
                    Canvas { context, size in
                        let frame = CGSize(width: max(1, size.width - 25), height: max(1, size.height - 25))
                        let placement = drawing.placement(in: frame)
                        let scale = placement.scale
                        var offset = placement.offset
                        offset.x += (size.width - frame.width) / 2
                        offset.y += 3
                        var canvas = context
                        canvas.translateBy(x: offset.x, y: offset.y)
                        canvas.scaleBy(x: scale, y: scale)
                        for region in drawing.regions {
                            let value = intensity[region.key, default: 0]
                            let fill = value >= 70 ? colors[4] : value >= 35 ? colors[2] : value > 0 ? colors[1] : neutral
                            for path in region.paths {
                                canvas.fill(path, with: .color(fill))
                                canvas.stroke(path, with: .color(tile), lineWidth: 0.7 / scale)
                            }
                        }
                        let bounds = drawing.box.applying(CGAffineTransform(scaleX: scale, y: scale))
                            .offsetBy(dx: offset.x, dy: offset.y)
                        let labels = callouts[side] ?? []
                        for lane in labels.indices {
                            let onLeft = lane == 0
                            let entries = labels[lane].sorted { $0.point(figure).y < $1.point(figure).y }
                            let textX: CGFloat = onLeft ? 3 : size.width - 3
                            let minGap: CGFloat = 10
                            var lastY = bounds.minY + 4
                            for (index, callout) in entries.enumerated() {
                                let point = callout.point(figure)
                                let tip = CGPoint(x: offset.x + point.x * scale, y: offset.y + point.y * scale)
                                let y = min(bounds.maxY - 3 - CGFloat(entries.count - 1 - index) * minGap,
                                            max(tip.y, lastY + minGap))
                                lastY = y
                                let score = intensity[callout.region, default: 0]
                                let ink = score > 0 ? colors[4] : SpotterPalette.color(0x596a87)
                                let label = context.resolve(Text(callout.title)
                                    .font(.system(size: 7, weight: score >= 70 ? .bold : .medium)).foregroundColor(ink))
                                let labelWidth = label.measure(in: CGSize(width: size.width, height: size.height)).width
                                let direction: CGFloat = onLeft ? 1 : -1
                                let lineStart = textX + direction * (labelWidth + 1)
                                var line = Path()
                                line.move(to: CGPoint(x: lineStart, y: y))
                                line.addLine(to: CGPoint(x: lineStart + direction * 2, y: y))
                                line.addLine(to: tip)
                                context.stroke(line, with: .color(ink.opacity(score > 0 ? 0.60 : 0.32)), lineWidth: 0.5)
                                context.draw(label, at: CGPoint(x: textX, y: y), anchor: onLeft ? .leading : .trailing)
                            }
                        }
                        context.draw(Text(side.title).font(.system(size: 8, weight: .semibold))
                            .foregroundColor(SpotterPalette.color(0x596a87)), at: CGPoint(x: size.width / 2, y: size.height - 9))
                    }
                    .accessibilityLabel(side.title + "肌群图")
                    .accessibilityAddTraits(.isImage)
                }
            }
        }
        .frame(height: 187)
    }

    private struct Callout {
        let region: String
        let title: String
        let male: CGPoint
        let female: CGPoint
        init(_ region: String, _ title: String, _ maleX: CGFloat, _ maleY: CGFloat, _ femaleX: CGFloat, _ femaleY: CGFloat) {
            self.region = region
            self.title = title
            male = CGPoint(x: maleX, y: maleY)
            female = CGPoint(x: femaleX, y: femaleY)
        }
        func point(_ figure: Figure) -> CGPoint { figure == .male ? male : female }
    }

    private static let callouts: [Side: [[Callout]]] = [
        .front: [[.init("upper-chest", "上胸", 307, 341, 276, 326),
                  .init("lower-chest", "中下胸", 307, 402, 274, 376),
                  .init("serratus", "前锯肌", 275, 431, 248, 484),
                  .init("biceps", "二头", 202, 450, 180, 402),
                  .init("upper-abs", "腹部", 335, 508, 300, 460),
                  .init("outer-quad", "股四", 260, 868, 232, 878)],
                 [.init("front-deltoid", "前束", 481, 339, 412, 302),
                  .init("deltoids", "中束", 492, 350, 438, 292),
                  .init("forearm", "前臂", 574, 591, 516, 558),
                  .init("adductors", "内收肌", 422, 778, 366, 770),
                  .init("tibialis", "胫前肌", 450, 1087, 390, 1124)]],
        .back: [[.init("rear-deltoid", "后束", 948, 354, 1029, 296),
                 .init("triceps", "三头", 940, 481, 1019, 438),
                 .init("lower-back", "下背", 1049, 563, 1119, 530),
                 .init("hamstring", "腿后侧", 998, 878, 1073, 886),
                 .init("calves", "小腿", 987, 1061, 1063, 1094)],
                [.init("trapezius", "斜方肌", 1125, 319, 1191, 290),
                 .init("upper-back", "上背", 1183, 390, 1237, 334),
                 .init("lats", "背阔肌", 1152, 493, 1211, 450),
                 .init("gluteal", "臀肌", 1138, 707, 1199, 694)]]
    ]
}

struct SecondaryMusclePanel: View {
    let entries: [NativeWorkoutEntry]
    var subjectFigure: NativeAnatomyVariant? = nil
    /// 本人在动作资料里设过的肌群，见 `NativeWorkoutStore.personalMuscles(for:)`。
    var personalMuscles: [String: [String: Int]] = [:]
    var participationOnly = false
    @State private var layer = Layer.primary
    @State private var catalogue: Catalog?
    @State private var unavailable = false

    private enum Layer: String, CaseIterable { case primary = "主要训练", secondary = "辅助参与" }
    private struct Catalog: Sendable {
        let byID: [String: [String: Int]]
        let byName: [String: [String: Int]]
        let guides: [String: [String: Int]]

        /// 动作库里没有同名条目的常见动作，与网页内置的动作说明相同。
        static let common: [String: [String: Int]] = [
            "坐姿划船": ["upper-back": 100, "biceps": 40],
            "高位下拉": ["upper-back": 100, "biceps": 40],
            "哑铃肩推": ["front-delts": 100, "triceps": 40, "abs": 40],
            "哑铃弯举": ["biceps": 100],
            "罗马尼亚硬拉": ["hamstring": 100, "gluteal": 100, "upper-back": 40, "abs": 40]
        ]

        func muscles(_ move: NativeJSON, name: String, personal: [String: [String: Int]]) -> [String: Int] {
            let key = SecondaryMusclePanel.nameKey(name)
            return personal[key] ?? guides[SecondaryMusclePanel.nameKey(move["sourceName"].string)] ?? guides[key]
                ?? byID[move["catalogueId"].string] ?? byName[key] ?? Self.common[key] ?? [:]
        }
    }
    private struct MuscleCatalogue: Decodable {
        struct Move: Decodable { let id: String; let name: String; let en: String; let target: String; let muscles: [String: Int] }
        let rows: [Move]
    }
    private struct Guide: Decodable { let muscles: [String: Int] }
    private static let groups: [(String, Set<String>)] = [
        ("胸部", ["chest", "upper-chest", "lower-chest", "serratus"]),
        ("背部", ["lats", "upper-back", "lower-back", "rhomboids", "trapezius", "upper-trapezius", "lower-trapezius"]),
        ("臀腿", ["gluteal", "quadriceps", "inner-quad", "outer-quad", "hamstring", "adductors", "hip-flexors", "abductors"]),
        ("肩部", ["front-delts", "side-delts", "rear-delts", "rotator-cuff"]),
        ("手臂", ["biceps", "triceps", "forearm"]),
        ("核心", ["abs", "upper-abs", "lower-abs", "obliques"]),
        ("小腿", ["calves", "tibialis"])
    ]

    var body: some View {
        Group {
            if participationOnly { content }
            else { content.padding(12).secondaryCard() }
        }
        .task {
            let loaded = await Task.detached(priority: .utility) { Self.loadCatalogue() }.value
            catalogue = loaded
            unavailable = loaded == nil
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !participationOnly {
                Text("肌群训练分布").font(.headline)
                Text("按完成的正式组计数，不含热身。每组可能训练多个肌群。").font(.caption).foregroundStyle(SpotterPalette.muted)
                SpotterSegments("肌群参与程度", options: Layer.allCases, value: $layer, title: \.rawValue)
            }
            if let catalogue {
                if participationOnly {
                    let (primary, assisting) = participation(catalogue)
                    SecondaryAnatomy(counts: primary, assistingCounts: assisting, subjectFigure: subjectFigure)
                } else {
                    let (totals, counts) = distribution(catalogue)
                    let highest = max(1, totals.max() ?? 0)
                    SecondaryAnatomy(counts: counts, subjectFigure: subjectFigure)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
                        ForEach(Self.groups.indices, id: \.self) { index in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(Self.groups[index].0).font(.caption.weight(.semibold))
                                Text("\(totals[index]) 组").font(.caption2).foregroundStyle(SpotterPalette.muted)
                                ProgressView(value: Double(totals[index]), total: Double(highest)).tint(SpotterPalette.color(0x4f72cb))
                            }.padding(8).background(SpotterPalette.wash.opacity(0.43), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            } else if unavailable { SecondaryNotice(message: "暂时无法读取肌群标注。") }
            else { ProgressView("正在读取肌群标注…") }
        }
    }

    /// 自己设的肌群排在动作库前面，和网页一样按动作名对应。
    nonisolated static func personalMuscles(_ profiles: [NativeJSON]) -> [String: [String: Int]] {
        var result = [String: [String: Int]]()
        for profile in profiles {
            let muscles = profile["guide"]["muscles"].object.mapValues { Int($0.number) }.filter { $0.value > 0 }
            let key = nameKey(NativeExerciseLabel(profile).name)
            if !key.isEmpty, !muscles.isEmpty { result[key] = muscles }
        }
        return result
    }

    nonisolated private static func nameKey(_ name: String) -> String {
        name.precomposedStringWithCompatibilityMapping.lowercased().filter { !$0.isWhitespace }
    }

    nonisolated private static func loadCatalogue() -> Catalog? { catalogueCache }

    nonisolated private static let catalogueCache: Catalog? = {
        let decoder = JSONDecoder()
        guard let url = Bundle.main.url(forResource: "index", withExtension: "json"), let data = try? Data(contentsOf: url),
              let value = try? decoder.decode(MuscleCatalogue.self, from: data) else { return nil }
        var byID = [String: [String: Int]]()
        var byName = [String: [String: Int]]()
        var ambiguous = Set<String>()
        for move in value.rows {
            let muscles = move.muscles.isEmpty && move.target == "shins" ? ["tibialis": 100] : move.muscles
            guard !muscles.isEmpty else { continue }
            byID[move.id] = muscles
            for name in Set([nameKey(move.name), nameKey(move.en)]) where !name.isEmpty && !ambiguous.contains(name) {
                if let previous = byName[name], previous != muscles {
                    byName.removeValue(forKey: name)
                    ambiguous.insert(name)
                } else { byName[name] = muscles }
            }
        }
        var guides = [String: [String: Int]]()
        if let url = Bundle.main.url(forResource: "training-guides", withExtension: "json"),
           let data = try? Data(contentsOf: url), let source = try? decoder.decode([String: Guide].self, from: data) {
            for (name, guide) in source { guides[nameKey(name)] = guide.muscles }
        }
        return Catalog(byID: byID, byName: byName, guides: guides)
    }()

    nonisolated static func posterIntensity(_ entries: [NativeWorkoutEntry], personalMuscles: [String: [String: Int]] = [:]) -> [String: Double] {
        guard let catalogue = loadCatalogue() else { return [:] }
        var scores = [String: (loaded: Double, unloaded: Double, primary: Bool)]()
        for entry in entries {
            guard let session = entry.session else { continue }
            let rows = session.rows
            for (index, move) in session.plan.exercises.enumerated() where rows.indices.contains(index) {
                let label = NativeExerciseLabel(move)
                guard !label.warmup else { continue }
                let perSide = NativeWorkoutSession.isPerSideLoad(move)
                var totalLoad = 0.0
                var unloaded = 0.0
                for line in rows[index] where line["done"].bool && line["kind"].string != "warmup" {
                    let load = NativeWorkoutSession.setVolumeKg(line, move: move, perSide: perSide)
                    totalLoad += load
                    if load == 0 && (line["reps"].number > 0 || line["seconds"].number > 0 || line["right"]["reps"].number > 0) {
                        unloaded += 1
                    }
                }
                guard totalLoad > 0 || unloaded > 0 else { continue }
                let muscles = SecondaryAnatomy.expandedMuscles(catalogue.muscles(move, name: label.name, personal: personalMuscles))
                for (name, strength) in muscles where strength > 0 && name != "cardiovascular system" {
                    let weight = Double(strength) / 100
                    let previous = scores[name, default: (0, 0, false)]
                    scores[name] = (previous.loaded + totalLoad * weight, previous.unloaded + unloaded * weight,
                                    previous.primary || strength >= 75)
                }
            }
        }
        let peakLoad = scores.values.map(\.loaded).max() ?? 0
        let peakUnloaded = scores.values.map(\.unloaded).max() ?? 0
        return scores.mapValues { score in
            let loaded = peakLoad > 0 ? 100 * score.loaded / peakLoad : 0
            let unloaded = peakUnloaded > 0 ? (peakLoad > 0 ? 34 : 100) * score.unloaded / peakUnloaded : 0
            let intensity = max(loaded, unloaded)
            return score.primary ? intensity : min(intensity, 34)
        }
    }

    private func forEachCompletedMovement(_ catalogue: Catalog, perform: ([String: Int], Int) -> Void) {
        for entry in entries {
            guard let session = entry.session else { continue }
            let rows = session.rows
            for (index, move) in session.plan.exercises.enumerated() where rows.indices.contains(index) {
                let label = NativeExerciseLabel(move)
                guard !label.warmup else { continue }
                let count = rows[index].filter { $0["done"].bool && $0["kind"].string != "warmup" }.count
                guard count > 0 else { continue }
                perform(catalogue.muscles(move, name: label.name, personal: personalMuscles), count)
            }
        }
    }

    private func participation(_ catalogue: Catalog) -> (primary: [String: Int], assisting: [String: Int]) {
        var primary = [String: Int]()
        var assisting = [String: Int]()
        forEachCompletedMovement(catalogue) { muscles, count in
            for (region, strength) in SecondaryAnatomy.expandedMuscles(muscles) where strength > 0 && region != "cardiovascular system" {
                if strength >= 75 { primary[region, default: 0] += count }
                else { assisting[region, default: 0] += count }
            }
        }
        return (primary, assisting)
    }

    private func distribution(_ catalogue: Catalog) -> ([Int], [String: Int]) {
        var totals = Array(repeating: 0, count: Self.groups.count)
        var regionCounts = [String: Int]()
        forEachCompletedMovement(catalogue) { muscles, count in
            // 只标了胸大肌的动作也算进上束和下束，和「参与」视图一样。
            let regions = Set(SecondaryAnatomy.expandedMuscles(muscles).compactMap { name, value -> String? in
                name != "cardiovascular system" && value > 0 && (layer == .primary ? value >= 75 : value < 75) ? name : nil
            })
            for region in regions { regionCounts[region, default: 0] += count }
            for index in Self.groups.indices where !Self.groups[index].1.isDisjoint(with: regions) { totals[index] += count }
        }
        return (totals, regionCounts)
    }
}
