import Charts
import SwiftUI

struct NativeBodyTrendChart: View {
    private struct Scale {
        let start: Double
        let end: Double

        init(points: [NativeBodyTrendSnapshot.Point], minimumSpan: Double) {
            let values = points.map(\.value)
            let minValue = values.min() ?? 0
            let maxValue = values.max() ?? minimumSpan
            let midpoint = (minValue + maxValue) / 2
            let span = max(minimumSpan, (maxValue - minValue) * 1.24)
            start = floor((midpoint - span / 2) * 2) / 2
            end = ceil((midpoint + span / 2) * 2) / 2
        }

        func position(_ value: Double) -> Double { (value - start) / (end - start) }
        func label(at fraction: Double) -> String {
            (start + fraction * (end - start)).formatted(.number.precision(.fractionLength(0...1)).rounded(rule: .toNearestOrAwayFromZero))
        }
    }

    let snapshot: NativeBodyTrendSnapshot
    let weightColor: Color
    let fatColor: Color
    var selection: Binding<Date?>? = nil

    private let gridTicks = [0.0, 0.25, 0.50, 0.75, 1.0]
    private var fatFill: LinearGradient {
        LinearGradient(colors: [fatColor.opacity(0.50), fatColor.opacity(0.10)], startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 15) {
                legend("体重 · kg", color: weightColor, shaded: false, available: !snapshot.weight.points.isEmpty)
                legend("体脂率 · %", color: fatColor, shaded: true, available: !snapshot.bodyFat.points.isEmpty)
            }

            if #available(iOS 17.0, *), let selection {
                plot.chartXSelection(value: selection)
            } else {
                plot
            }
        }
    }

    private var plot: some View {
        let weightScale = Scale(points: snapshot.weight.points, minimumSpan: 2)
        let fatScale = Scale(points: snapshot.bodyFat.points, minimumSpan: 1)
        let fatSegmentSizes = Dictionary(grouping: snapshot.bodyFat.points, by: \.segment).mapValues(\.count)
        let weightSegmentSizes = Dictionary(grouping: snapshot.weight.points, by: \.segment).mapValues(\.count)

        return Chart {
            fatArea(scale: fatScale, segmentSizes: fatSegmentSizes)
            weightLine(scale: weightScale, segmentSizes: weightSegmentSizes)
        }
        .chartXScale(domain: snapshot.dateDomain)
        .chartYScale(domain: 0.0...1.0)
        .chartXAxis {
            AxisMarks(values: dateTicks) { tick in
                if let date = tick.as(Date.self) {
                    AxisValueLabel {
                        Text(axisDate(date)).font(.caption2).foregroundStyle(.primary.opacity(0.65))
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: gridTicks) { tick in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75, dash: [3, 4]))
                    .foregroundStyle(.secondary.opacity(0.24))
                if !snapshot.weight.points.isEmpty, let fraction = tick.as(Double.self) {
                    AxisValueLabel {
                        Text(weightScale.label(at: fraction)).font(.caption2.monospacedDigit())
                            .foregroundStyle(weightColor)
                    }
                }
            }
            if !snapshot.bodyFat.points.isEmpty {
                AxisMarks(position: .trailing, values: gridTicks) { tick in
                    if let fraction = tick.as(Double.self) {
                        AxisValueLabel {
                            Text(fatScale.label(at: fraction)).font(.caption2.monospacedDigit())
                                .foregroundStyle(fatColor)
                        }
                    }
                }
            }
        }
        .chartOverlay { proxy in
            // 手指划动时只重画这条线。放在图里会连同全部数据点一起重建。
            if let selection { NativeBodyTrendMarker(proxy: proxy, snapshot: snapshot, selection: selection) }
        }
        .accessibilityLabel("体重和体脂率趋势图")
    }

    @ChartContentBuilder
    private func fatArea(scale: Scale, segmentSizes: [Int: Int]) -> some ChartContent {
        ForEach(snapshot.bodyFat.points) { point in
            let x: PlottableValue<Date> = .value("时间", point.plotDate)
            let y: PlottableValue<Double> = .value("体脂率", scale.position(point.value))
            let segment: PlottableValue<String> = .value("曲线", "fat-\(point.segment)")
            let baseline: PlottableValue<Double> = .value("刻度下缘", 0.0)
            if segmentSizes[point.segment] == 1 {
                BarMark(x: x, yStart: baseline, yEnd: y, width: .fixed(5))
                    .foregroundStyle(fatFill)
                    .accessibilityHidden(true)
                PointMark(x: x, y: y)
                    .foregroundStyle(fatColor.opacity(0.70))
                    .symbolSize(25)
                    .accessibilityLabel(snapshot.periodLabel(at: point.periodStart))
                    .accessibilityValue("\(point.value.formatted(.number.precision(.fractionLength(0...1)).rounded(rule: .toNearestOrAwayFromZero))) %")
            } else {
                AreaMark(x: x, yStart: baseline, yEnd: y, series: segment)
                    .foregroundStyle(fatFill)
                    .alignsMarkStylesWithPlotArea()
                    .accessibilityHidden(true)
                LineMark(x: x, y: y, series: segment)
                    .foregroundStyle(fatColor.opacity(0.54))
                    .lineStyle(StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
                    .accessibilityLabel(snapshot.periodLabel(at: point.periodStart))
                    .accessibilityValue("\(point.value.formatted(.number.precision(.fractionLength(0...1)).rounded(rule: .toNearestOrAwayFromZero))) %")
            }
        }
    }

    @ChartContentBuilder
    private func weightLine(scale: Scale, segmentSizes: [Int: Int]) -> some ChartContent {
        ForEach(snapshot.weight.points) { point in
            let x: PlottableValue<Date> = .value("时间", point.plotDate)
            let y: PlottableValue<Double> = .value("体重", scale.position(point.value))
            LineMark(x: x, y: y, series: .value("曲线", "weight-\(point.segment)"))
                .foregroundStyle(weightColor)
                .lineStyle(StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                .accessibilityLabel(snapshot.periodLabel(at: point.periodStart))
                .accessibilityValue("\(point.value.formatted(.number.precision(.fractionLength(0...1)).rounded(rule: .toNearestOrAwayFromZero))) kg")

            // 单独一天连不成线，圆点必须保留。
            if snapshot.weight.points.count <= 180 || segmentSizes[point.segment] == 1 {
                PointMark(x: x, y: y)
                    .foregroundStyle(weightColor)
                    .symbolSize(snapshot.weight.points.count < 90 ? 16 : 8)
                    .accessibilityHidden(true)
            }
        }
    }

    private func legend(_ title: String, color: Color, shaded: Bool, available: Bool) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color.opacity(shaded ? 0.34 : 1))
                .frame(width: 15, height: shaded ? 9 : 3)
                .accessibilityHidden(true)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(color)
        }
        .opacity(available ? 1 : 0.55)
    }

    /// 只有几天时按天标日期。自动刻度会按小时排，同一天重复好几次。
    private var dateTicks: AxisMarkValues {
        let span = snapshot.calendar.dateComponents([.day], from: snapshot.firstDay, to: snapshot.lastDay).day ?? 0
        return span < 4 ? .stride(by: .day, calendar: snapshot.calendar) : .automatic(desiredCount: 4)
    }

    private func axisDate(_ date: Date) -> String {
        let span = snapshot.calendar.dateComponents([.day], from: snapshot.firstDay, to: snapshot.lastDay).day ?? 0
        let locale = Locale(identifier: "zh_CN")
        if span > 1_095 { return date.formatted(.dateTime.year().locale(locale)) }
        if span > 365 { return date.formatted(.dateTime.year(.twoDigits).month(.defaultDigits).locale(locale)) }
        return date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits).locale(locale))
    }
}

private struct NativeBodyTrendMarker: View {
    let proxy: ChartProxy
    let snapshot: NativeBodyTrendSnapshot
    @Binding var selection: Date?

    var body: some View {
        GeometryReader { geometry in
            if let date = selection, let period = snapshot.period(containing: date),
               let selected = snapshot.weight.point(in: period) ?? snapshot.bodyFat.point(in: period),
               let x = proxy.position(forX: selected.plotDate) {
                let area = geometry[proxy.plotAreaFrame]
                Path { path in
                    path.move(to: CGPoint(x: area.minX + x, y: area.minY))
                    path.addLine(to: CGPoint(x: area.minX + x, y: area.maxY))
                }
                .stroke(.primary.opacity(0.30), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
