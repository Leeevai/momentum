import MomentumCore
import SwiftUI

// MARK: - Surfaces

/// A pane, as Cloudflare's dashboard draws one: a solid fill a step off the ground under a crisp
/// neutral border. No blur, shadow or sheen, so a screen of panes stays calm. A highlighted pane
/// (a running timer) draws its border in its tint instead. Named for the frosted glass the first
/// look used.
struct GlassCard: ViewModifier {
    var tint: Color?
    var cornerRadius: CGFloat = GlassTokens.surfaceRadius
    var padding: CGFloat = 16
    var isHighlighted = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        let tokens = GlassTokens(colorScheme)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(padding)
            .background(shape.fill(tokens.fill))
            .overlay {
                shape.strokeBorder(isHighlighted ? (tint ?? palette.colors.accent).opacity(0.6) : tokens.rim,
                                   lineWidth: GlassTokens.rimWidth)
            }
    }
}

extension View {
    func glassCard(tint: Color? = nil, cornerRadius: CGFloat = GlassTokens.surfaceRadius, padding: CGFloat = 16, highlighted: Bool = false) -> some View {
        modifier(GlassCard(tint: tint, cornerRadius: cornerRadius, padding: padding, isHighlighted: highlighted))
    }

    /// A section in a panel, after Kumo's layer card: its title, and a control on the trailing
    /// side, on a raised strip, over this view in a pane of its own. A highlighted panel draws
    /// its border in the tint.
    func panel(_ title: String, trailing: AnyView? = nil, tint: Color? = nil, padding: CGFloat = 16,
               highlighted: Bool = false) -> some View {
        modifier(Panel(title: title, trailing: trailing, tint: tint, padding: padding, isHighlighted: highlighted))
    }

    /// A pane that floats over other content (a toast, a celebration): the system's material, so
    /// it reads over anything, under a hairline, with a soft shadow that lifts it off the screen.
    func floatingPane(padding: CGFloat = 14) -> some View {
        modifier(FloatingPane(padding: padding))
    }
}

/// A section's title on a raised strip, and its content in a pane inside, the pane's corners
/// meeting the panel's. The title strip is one line of quiet text, so a screen of panels reads
/// as a list of labelled sections.
private struct Panel: ViewModifier {
    let title: String
    let trailing: AnyView?
    let tint: Color?
    let padding: CGFloat
    let isHighlighted: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        let tokens = GlassTokens(colorScheme)
        // The same shape for both: the inner pane's sides and foot lie under the panel's border,
        // so they draw as one line, and only its top edge shows, curving under the title.
        let outer = RoundedRectangle(cornerRadius: GlassTokens.surfaceRadius, style: .continuous)
        let inner = outer
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title)
                    .paneTitleStyle()
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                trailing
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            content
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(inner.fill(tokens.fill))
                .overlay(inner.strokeBorder(tokens.divider, lineWidth: GlassTokens.rimWidth))
        }
        .background(outer.fill(tokens.raised))
        .overlay {
            outer.strokeBorder(isHighlighted ? (tint ?? palette.colors.accent).opacity(0.6) : tokens.rim,
                               lineWidth: GlassTokens.rimWidth)
        }
    }
}

private struct FloatingPane: ViewModifier {
    var padding: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: GlassTokens.surfaceRadius, style: .continuous)
        content
            .padding(padding)
            .background(shape.fill(.regularMaterial))
            .overlay(shape.strokeBorder(GlassTokens(colorScheme).rim, lineWidth: 0.5))
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 16, y: 6)
    }
}

// MARK: - Dark mode

extension View {
    /// Pure black behind this view in dark mode, with lists and forms on it drawn without their
    /// own grey ground, so rows and fields sit as subtle fills on black. In light mode it changes
    /// nothing. For the roots that don't draw `Aurora`: the sidebar, sheets, Settings, the menu
    /// bar panel.
    func darkGround() -> some View {
        modifier(DarkGround())
    }
}

private struct DarkGround: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        content
            .scrollContentBackground(dark ? .hidden : .automatic)
            .background {
                if dark {
                    Color.black.ignoresSafeArea()
                }
            }
    }
}

extension View {
    /// Where content scrolls under the toolbar, fades it out rather than drawing the hard edge,
    /// whose line shows on a black window (macOS 26 and iOS 26); unchanged elsewhere.
    @ViewBuilder
    func softScrollEdge(when condition: Bool) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, iOS 26.0, *), condition {
            scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

// MARK: - Buttons

/// A square icon button with rounded corners, as the dashboard's are. Prominent ones are a flat
/// fill of the tint; others a pane under a border, with the symbol in the tint. Presses squash a
/// touch. Named for the round buttons the first look used.
struct CircleButtonStyle: ButtonStyle {
    var tint: Color = .accent
    var size: CGFloat = 32
    var prominent = true

    func makeBody(configuration: Configuration) -> some View {
        CircleButton(configuration: configuration, tint: tint, size: size, prominent: prominent)
    }

    private struct CircleButton: View {
        let configuration: ButtonStyleConfiguration
        let tint: Color
        let size: CGFloat
        let prominent: Bool
        @Environment(\.self) private var environment
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            let tokens = GlassTokens(colorScheme)
            let shape = RoundedRectangle(cornerRadius: min(GlassTokens.controlRadius, size * 0.28), style: .continuous)
            configuration.label
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(prominent ? tint.foreground(in: environment) : tint)
                .frame(width: size, height: size)
                .background {
                    shape.fill(prominent ? AnyShapeStyle(tint) : AnyShapeStyle(tokens.fill))
                        .overlay(shape.fill(Color.primary.opacity(isHovered ? 0.06 : 0)))
                        .overlay {
                            if !prominent {
                                shape.strokeBorder(tokens.rim, lineWidth: GlassTokens.rimWidth)
                            }
                        }
                }
                .scaleEffect(configuration.isPressed ? GlassTokens.pressScale : 1)
                .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
                .contentShape(shape)
                .onHover { isHovered = $0 }
                .animation(GlassTokens.motion, value: configuration.isPressed)
                .animation(.easeOut(duration: 0.15), value: isHovered)
        }
    }
}

// MARK: - Live values

/// Renders `content` with the current time: every second while `isLive`, otherwise once.
/// Keeps the per-second redraw confined to the views that show a running timer, and each tick
/// jumps to the new second without animating: a ring's spring or a rolling digit started every
/// second never comes to rest, and kept the window redrawing at its full rate for as long as a
/// timer ran. Changes that aren't ticks (a logged amount, a timer stopping) still animate.
struct LiveClock<Content: View>: View {
    var isLive: Bool
    var fallback: Date
    @ViewBuilder var content: (Date) -> Content

    var body: some View {
        if isLive {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                content(context.date)
                    .transaction { transaction in
                        transaction.disablesAnimations = true
                        transaction.animation = nil
                    }
            }
        } else {
            content(fallback)
        }
    }
}

/// A running session's elapsed time, or time left for a planned session.
struct SessionClockText: View {
    let session: FocusSession
    var countsDown = true

    var body: some View {
        LiveClock(isLive: session.isRunning, fallback: .now) { now in
            Text(label(at: now))
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: countsDown && session.plannedDuration != nil))
        }
    }

    private func label(at now: Date) -> String {
        if countsDown, let remaining = session.remaining(at: now) {
            return remaining >= 0 ? Formatting.clock(remaining) : "+" + Formatting.clock(-remaining)
        }
        return Formatting.clock(session.elapsed(at: now))
    }
}

// MARK: - Small pieces

extension View {
    /// A section's or a pane's title: small, medium weight and secondary, with no icon, as a
    /// dashboard panel's header is.
    func paneTitleStyle() -> some View {
        font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
    }
}

/// A section's heading: quiet text, with an optional control on the trailing side.
struct SectionTitle: View {
    let title: String
    var trailing: AnyView?

    init(_ title: String, trailing: AnyView? = nil) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        HStack {
            Text(title)
                .paneTitleStyle()
            Spacer()
            trailing
        }
    }
}

/// A number with its label above and a caption below, for a row of stats in one pane.
struct StatTile: View {
    let title: String
    let value: String
    var caption: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(caption ?? " ")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Stats side by side in one pane, wrapping onto more rows at narrow widths.
struct StatGrid<Content: View>: View {
    var minimum: CGFloat = 130
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 16, alignment: .topLeading)], alignment: .leading, spacing: 14) {
            content
        }
        .glassCard()
    }
}

/// A small label in a pill, for a status or a kind, as the dashboard's badges are: neutral, or a
/// soft wash of a color with the text in a shade of it that reads.
struct Badge: View {
    let text: String
    var systemImage: String?
    /// The badge's color; neutral when nil.
    var tint: Color?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .imageScale(.small)
            }
            Text(text)
                .lineLimit(1)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint?.opacity(colorScheme == .dark ? 0.2 : 0.12) ?? Color.primary.opacity(0.06)))
    }
}

/// A goal's category, as a neutral badge.
struct CategoryPill: View {
    let text: String

    var body: some View {
        Badge(text: text)
    }
}

struct EmptyStateView<Actions: View>: View {
    let systemImage: String
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.title3.weight(.semibold))
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)
            actions
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }
}

/// Lays children out left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row {
        var indices: [Int] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty && rows[rows.count - 1].width + spacing + size.width > width {
                let previous = rows[rows.count - 1]
                rows.append(Row(y: previous.y + previous.height + spacing))
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
