import AppKit
import SwiftUI

/// The rows redraw every sample; asking LaunchServices for each icon every
/// time would cost more than the sampling itself.
@MainActor
enum AppIconCache {
    private static var icons: [String: NSImage] = [:]
    private static let generic = NSWorkspace.shared.icon(for: .unixExecutable)

    static func icon(bundlePath: String?) -> NSImage {
        guard let bundlePath else { return generic }
        if let cached = icons[bundlePath] { return cached }
        if icons.count >= 64 { icons.removeAll() }
        let icon = NSWorkspace.shared.icon(forFile: bundlePath)
        icons[bundlePath] = icon
        return icon
    }

    /// Called when the panel closes: the icons are cheap to look up again.
    static func removeAll() { icons.removeAll() }
}

struct AppIcon: View {
    let bundlePath: String?
    var size: CGFloat = Tokens.Panel.icon

    var body: some View {
        Image(nsImage: AppIconCache.icon(bundlePath: bundlePath))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Marks code nobody vouches for. Not a verdict: homebrew tools and local
/// builds look the same.
struct UnidentifiedTag: View {
    let identity: CodeIdentity?

    var body: some View {
        if let identity, identity.isUnidentified {
            Text(identity.origin == .adHoc ? "Ad hoc" : "Unsigned")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Palette.warning)
                .padding(.horizontal, 5)
                .frame(height: 14)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Palette.warning.opacity(0.16)))
                .fixedSize()
                .help("Not signed by an identified developer")
        }
    }
}

/// An app row that lights up under the pointer and opens the app's details.
struct AppRowButton<Content: View>: View {
    let action: (() -> Void)?
    @ViewBuilder let content: Content
    @State private var isHovered = false

    var body: some View {
        let row = HStack(spacing: 8) { content }
            .padding(.horizontal, 6)
            .frame(height: Tokens.Panel.rowHeight)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isHovered ? Palette.hover : .clear))
            .contentShape(Rectangle())
        if let action {
            Button(action: action) { row }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
                .accessibilityHint("Shows details")
        } else {
            row
        }
    }
}

/// The apps that use the most of something, and what is left for macOS.
struct AppList: View {
    let model: PanelModel
    let note: String
    let color: Color
    /// Full length of the bars; nil measures against the largest row.
    var maximum: Double?
    let format: (Double) -> String

    var body: some View {
        let store = model.store
        let scale = maximum ?? max(store.rows.first?.value ?? 0, .leastNonzeroMagnitude)

        CardTitle(title: "Apps", note: model.cursor == nil ? note : "\(note), now")
            .padding(.bottom, 4)
        VStack(spacing: 0) {
            if store.rows.isEmpty {
                Text("Nothing to show yet")
                    .font(.panelNote)
                    .foregroundStyle(Palette.secondary)
                    .frame(height: Tokens.Panel.rowHeight)
            }
            ForEach(store.rows) { row in
                AppRowButton(action: row.pid == nil ? nil : { store.inspectedID = row.id }) {
                    AppIcon(bundlePath: row.bundlePath)
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                    UnidentifiedTag(identity: store.identities[row.id])
                    trailing(row.value, scale: scale, color: color)
                }
            }
            if let remainder = store.remainder {
                AppRowButton(action: nil) {
                    Image(systemName: "gearshape.2.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondary)
                        .frame(width: Tokens.Panel.icon)
                        .accessibilityHidden(true)
                    Text("macOS and others").lineLimit(1).foregroundStyle(Palette.secondary)
                    trailing(remainder, scale: scale, color: Palette.neutral)
                }
            }
        }
        .font(.panelBody)
        .padding(.horizontal, -6)
        // Hold the space while the first reading comes in, so the panel doesn't jump.
        .frame(minHeight: store.rows.isEmpty ? Tokens.Panel.rowHeight * CGFloat(Tokens.Panel.topN) : nil, alignment: .topLeading)
    }

    @ViewBuilder
    private func trailing(_ value: Double, scale: Double, color: Color) -> some View {
        Spacer(minLength: 4)
        Text(format(value)).monospacedDigit().lineLimit(1).fixedSize()
        Meter(fraction: value / scale, color: color, height: 4).frame(width: 44)
    }
}
