import Charts
import SwiftUI
import UIKit
import UniformTypeIdentifiers

let secondaryLilac = SpotterPalette.adaptive(0xebe6f5, 0x373049)
let secondaryTeal = SpotterPalette.adaptive(0xdbf0eb, 0x24443d)
let secondarySlate = SpotterPalette.adaptive(0xe6edf0, 0x303d41)

extension View {
    func secondaryCard(radius: CGFloat = 15) -> some View {
        background(SpotterPalette.card, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(SpotterPalette.line, lineWidth: 1).allowsHitTesting(false))
    }

    func secondaryPage() -> some View {
        frame(maxWidth: 620, alignment: .leading)
            .padding(.horizontal, 15)
            .padding(.top, 12)
            .padding(.bottom, 22)
            .frame(maxWidth: .infinity)
    }
}

struct SecondarySelectionMenu<Option: Hashable>: View {
    let label: String
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String

    var body: some View {
        SpotterMenuPicker(label, selection: $selection, options: options.map { ($0, title($0)) }) {
            HStack(spacing: 5) {
                Text(title(selection)).font(.subheadline.weight(.semibold)).lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(SpotterPalette.muted)
                    .accessibilityHidden(true)
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(SpotterPalette.ink)
        }
    }
}

struct SecondaryActionHeader<Actions: View>: View {
    let title: String
    @ViewBuilder let actions: Actions

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                heading.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                actionRow
            }
            VStack(alignment: .leading, spacing: 2) {
                heading
                ViewThatFits(in: .horizontal) {
                    actionRow
                    VStack(alignment: .leading, spacing: 0) { actions }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: some View {
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
    }

    private var actionRow: some View {
        HStack(spacing: 6) { actions }

            .fixedSize(horizontal: true, vertical: false)
    }
}

typealias SecondaryButtonStyle = SpotterControlButtonStyle

struct SecondaryBadge: View {
    let text: String
    var green = false

    var body: some View {
        Text(text).font(.caption2.weight(.semibold))
            .foregroundStyle(green ? SpotterPalette.ink : SpotterPalette.muted)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(green ? SpotterPalette.wash : SpotterPalette.background, in: Capsule())
    }
}

struct SecondaryTile: View {
    let icon: String
    var color = SpotterPalette.wash
    var size: CGFloat = 34
    var onBrightFill = false

    var body: some View {
        Image(systemName: icon).font(.system(size: min(18, size * 0.48), weight: .semibold))
            .foregroundStyle(onBrightFill ? SpotterPalette.deep : SpotterPalette.ink)
            .frame(width: size, height: size)
            .background(color, in: RoundedRectangle(cornerRadius: size * 0.27))
            .accessibilityHidden(true)
    }
}

struct SecondaryRow: View {
    let title: String
    var detail: String?
    let icon: String
    var color = secondarySlate
    var accessory: String? = "chevron.right"

    var body: some View {
        HStack(spacing: 12) {
            SecondaryTile(icon: icon, color: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(SpotterPalette.ink)
                if let detail { Text(detail).font(.caption).foregroundStyle(SpotterPalette.muted) }
            }
            Spacer(minLength: 5)
            if let accessory {
                Image(systemName: accessory).font(.footnote.weight(.semibold)).foregroundStyle(SpotterPalette.muted)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .frame(minHeight: 55)
        .contentShape(Rectangle())
    }
}

struct SecondaryGroup<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title).font(.caption.weight(.semibold)).foregroundStyle(SpotterPalette.muted).padding(.leading, 12) }
            VStack(alignment: .leading, spacing: 0) { content }.secondaryCard()
        }
    }
}

struct SecondaryNotice: View {
    let message: String
    var warning = false

    var body: some View {
        Text(message).font(.footnote)
            .foregroundStyle(warning ? SpotterPalette.danger : SpotterPalette.muted)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SpotterPalette.wash.opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
    }
}
