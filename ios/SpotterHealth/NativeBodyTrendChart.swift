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
            (start + fraction * (end - start)).formatted(.number.precision(.fractionLength(0...1)))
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

        return Chart {
            fatArea(scale: fatScale, segmentSizes: fatSegmentSizes)
            weightLine(scale: weightScale)

            if let date = selection?.wrappedValue,
               let period = snapshot.period(containing: date),
               let selected = snapshot.weight.point(in: period) ?? snapshot.bodyFat.point(in: period) {
                RuleMark(x: .value("当前时间", selected.plotDate))
                    .foregroundStyle(.primary.opacity(0.30))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
        }
        .chartXScale(domain: snapshot.dateDomain)
        .chartYScale(domain: 0.0...1.0)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { tick in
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
                    .accessibilityValue("\(point.value.formatted(.number.precision(.fractionLength(0...1)))) %")
            } else {
                AreaMark(x: x, yStart: baseline, yEnd: y, series: segment)
                    .foregroundStyle(fatFill)
                    .alignsMarkStylesWithPlotArea()
                    .accessibilityHidden(true)
                LineMark(x: x, y: y, series: segment)
                    .foregroundStyle(fatColor.opacity(0.54))
                    .lineStyle(StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
                    .accessibilityLabel(snapshot.periodLabel(at: point.periodStart))
                    .accessibilityValue("\(point.value.formatted(.number.precision(.fractionLength(0...1)))) %")
            }
        }
    }

    @ChartContentBuilder
    private func weightLine(scale: Scale) -> some ChartContent {
        ForEach(snapshot.weight.points) { point in
            let x: PlottableValue<Date> = .value("时间", point.plotDate)
            let y: PlottableValue<Double> = .value("体重", scale.position(point.value))
            LineMark(x: x, y: y, series: .value("曲线", "weight-\(point.segment)"))
                .foregroundStyle(weightColor)
                .lineStyle(StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                .accessibilityLabel(snapshot.periodLabel(at: point.periodStart))
                .accessibilityValue("\(point.value.formatted(.number.precision(.fractionLength(0...1)))) kg")

            PointMark(x: x, y: y)
                .foregroundStyle(weightColor)
                .symbolSize(snapshot.weight.points.count < 90 ? 16 : 8)
                .accessibilityHidden(true)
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

    private func axisDate(_ date: Date) -> String {
        let span = snapshot.calendar.dateComponents([.day], from: snapshot.firstDay, to: snapshot.lastDay).day ?? 0
        let locale = Locale(identifier: "zh_CN")
        if span > 1_095 { return date.formatted(.dateTime.year().locale(locale)) }
        if span > 365 { return date.formatted(.dateTime.year(.twoDigits).month(.defaultDigits).locale(locale)) }
        return date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits).locale(locale))
    }
}
