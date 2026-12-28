import SwiftUI
import UIKit

@MainActor
struct NativeBodyTrendShareView<TrendChart: View>: View {
    let title: String
    let rangeLabel: String
    let groupingLabel: String
    let latestWeight: Double?
    let latestBodyFat: Double?
    private let chart: (Color, Color) -> TrendChart

    @Environment(\.dismiss) private var dismiss
    @Environment(\.spotterInteractionMotion) private var motion
    @State private var saving = false
    @State private var status: String?
    @State private var output: ShareOutput?

    private struct ShareOutput: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    private let theme = ShareTheme.sketch
    private let weightColor = SpotterPalette.color(0x245d9b)
    private let fatColor = SpotterPalette.color(0x9b4267)
    private let posterSize = CGSize(width: 780, height: 450)

    init(title: String = "体重与体脂", rangeLabel: String, groupingLabel: String,
         latestWeight: Double?, latestBodyFat: Double?,
         @ViewBuilder chart: @escaping (Color, Color) -> TrendChart) {
        self.title = title
        self.rangeLabel = rangeLabel
        self.groupingLabel = groupingLabel
        self.latestWeight = latestWeight
        self.latestBodyFat = latestBodyFat
        self.chart = chart
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("趋势分享卡")
                    .font(.headline.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .spotterGlass(in: Circle(), tint: theme.tile.opacity(0.48), interactive: motion != nil && !saving)
                }
                .buttonStyle(.spotterPress)
                .accessibilityLabel("关闭分享卡")
                .disabled(saving)
            }
            .padding(.horizontal, 13)
            .padding(.top, 11)
            .padding(.bottom, 7)
            .background(theme.tile)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1).allowsHitTesting(false) }

            GeometryReader { proxy in
                let scale = min(1, max(1, proxy.size.width - 20) / posterSize.width)
                ScrollView {
                    poster
                        .scaleEffect(scale, anchor: .topLeading)
                        .frame(width: posterSize.width * scale, height: posterSize.height * scale, alignment: .topLeading)
                        .padding(10)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityIdentifier("body-trend-share-preview")
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        }
        .foregroundStyle(theme.ink)
        .background(theme.paper.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(saving)
        .sheet(item: $output) { ShareActivity(image: $0.image).presentationDetents([.medium, .large]) }
    }

    private var poster: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .bottom, spacing: 22) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(rangeLabel)
                        .font(.system(size: 14, weight: .bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(theme.highlight, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(theme.ink))
                        .rotationEffect(.degrees(-1.2))
                    Text(title)
                        .font(.system(size: 36, weight: .heavy))
                        .background(alignment: .bottomTrailing) {
                            Rectangle().fill(theme.highlight).frame(height: 11).padding(.leading, 20).padding(.bottom, 3)
                        }
                        .accessibilityAddTraits(.isHeader)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 8) {
                    measurement("最新体重", value: latestWeight, unit: "kg", color: weightColor)
                    measurement("最新体脂率", value: latestBodyFat, unit: "%", color: fatColor)
                }
                .frame(width: 292)
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(groupingLabel)
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("训练搭子")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(theme.quiet)
                chart(weightColor, fatColor).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(14)
            .frame(maxHeight: .infinity)
            .background(theme.tile, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.ink).allowsHitTesting(false))
        }
        .padding(19)
        .foregroundStyle(theme.ink)
        .frame(width: posterSize.width, height: posterSize.height, alignment: .topLeading)
        .background { SharePosterPaper(theme: theme) }
    }

    private func measurement(_ name: String, value: Double?, unit: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.quiet)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 4) { measurementValue(value, color: color); measurementUnit(value, unit: unit) }
                VStack(alignment: .leading, spacing: 0) { measurementValue(value, color: color); measurementUnit(value, unit: unit) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(theme.tile, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(color.opacity(0.5)).allowsHitTesting(false))
        .accessibilityElement(children: .combine)
    }

    private func measurementValue(_ value: Double?, color: Color) -> some View {
        Text(value?.formatted(.number.precision(.fractionLength(0...1)).rounded(rule: .toNearestOrAwayFromZero)) ?? "—")
            .font(.system(size: 31, weight: .heavy))
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
    }

    private func measurementUnit(_ value: Double?, unit: String) -> some View {
        Text(value == nil ? "无记录" : unit)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(theme.quiet)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let status {
                Text(status).font(.footnote).foregroundStyle(theme.quiet)
                    .accessibilityIdentifier("body-trend-share-status")
            }
            HStack(spacing: 9) {
                Button {
                    Task { await saveImage() }
                } label: {
                    Label(saving ? "正在保存" : "保存图片", systemImage: "arrow.down.to.line")
                }
                .buttonStyle(ShareControlStyle(theme: theme, isOutput: true))
                Button {
                    status = nil
                    if let image = renderImage() { output = ShareOutput(image: image) }
                    else { status = "生成图片失败，请再试一次。" }
                } label: {
                    Label("分享图片", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(ShareControlStyle(theme: theme, isOutput: true, highlighted: true))
            }
            .spotterGlassToolbar()
            .disabled(saving)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(theme.tile)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1).allowsHitTesting(false) }
    }

    private func renderImage() -> UIImage? {
        let content = poster
            .environment(\.dynamicTypeSize, .medium)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(posterSize)
        renderer.isOpaque = true
        renderer.scale = 3
        return renderer.uiImage
    }

    private func saveImage() async {
        guard !saving else { return }
        saving = true
        status = nil
        defer { saving = false }
        guard let image = renderImage() else {
            status = "生成图片失败，请再试一次。"
            return
        }
        status = await saveSpotterShareImage(image)
    }
}
