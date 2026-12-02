import SohoMonitorCore
import SwiftUI

// The shared card look (OnlySwitch-like): an icon, a large rounded figure, a name, pills, a thin bar and a sparkline,
// on native Liquid Glass. Pure rules (levels, clamping, formatting, sparkline scale) live in SohoMonitorCore.

/// Colour tokens: one accent per metric, warning and critical states. Apple system colours: they adapt to light,
/// dark and Increase Contrast on their own.
enum CardColor {
    static let cpu = Color.blue
    static let gpu = Color.purple
    static let memory = Color.green
    static let disk = Color.orange
    static let network = Color.cyan
    static let nas = Color.indigo
    /// The Claude gauge's colour in the app icon.
    static let claude = Color.purple
    static let warning = Color.orange
    static let critical = Color.red

    /// The accent when normal, orange or red otherwise.
    static func tint(_ level: MetricLevel, accent: Color) -> Color {
        switch level {
        case .normal: accent
        case .warning: warning
        case .critical: critical
        }
    }
}

/// A glass card, drawn with the tile opacity picked in the menu (see `tileBackground`).
struct GlassCard<Content: View>: View {
    var accent: Color
    var cornerRadius: CGFloat = 24
    /// Gap between the card's rows; the compact CPU and memory cards use less.
    var spacing: CGFloat = 8
    /// Inner margin; the compact CPU and memory cards use less vertical room.
    var padding = EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // A subtle accent sheen from the top-left corner over the glass.
            .tileBackground(cornerRadius: cornerRadius, sheen: [accent.opacity(0.16), .clear, .white.opacity(0.03)])
    }
}

extension EnvironmentValues {
    /// The tile opacity picked in the menu bar menu, set on the desktop panel's root view.
    @Entry var tileOpacity: TileOpacity = .standard
}

extension View {
    /// The background of a desktop panel tile: Liquid Glass, a window-coloured fill and a sheen (`sheen`, top-left to
    /// bottom-right), as the environment's `tileOpacity` resolves them (`TileOpacity.style`). Under Reduce
    /// Transparency: opaque, with a hairline border and no sheen, whatever the step.
    func tileBackground(cornerRadius: CGFloat, sheen: [Color]) -> some View {
        modifier(TileBackground(cornerRadius: cornerRadius, sheen: sheen))
    }
}

private struct TileBackground: ViewModifier {
    let cornerRadius: CGFloat
    let sheen: [Color]

    @Environment(\.tileOpacity) private var opacity
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let style = opacity.style(reduceTransparency: reduceTransparency)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let fill = Color(nsColor: .windowBackgroundColor).opacity(style.backing)
        let drawn = content.background {
            if style.glass {
                ZStack {
                    shape.fill(fill)
                    shape.fill(LinearGradient(colors: sheen, startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            } else {
                shape.fill(fill).overlay(shape.strokeBorder(.separator, lineWidth: 1))
            }
        }
        if style.glass {
            drawn.glassEffect(.regular, in: shape)
        } else {
            drawn
        }
    }
}

/// Icon and metric name on the left, the large figure on the right; the subtitle (chip name, "6.0 GB of 16.0 GB")
/// on its own line below, with the card's full width: next to the figure a half-width card had no room for it.
struct MetricHeader: View {
    var symbol: String
    var title: String
    var subtitle: String?
    var figure: String
    var tint: Color
    /// A smaller icon and figure and a tighter subtitle gap, for the compact CPU and memory cards.
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 1 : 4) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: compact ? 11 : 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: compact ? 22 : 26, height: compact ? 22 : 26)
                    .background(tint.gradient, in: .circle)
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(figure)
                    .font(.system(size: compact ? 24 : 26, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .fixedSize()
            }
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(subtitle)
            }
        }
    }
}

/// The small figure under a card's large one ("792.6 GB free"): never truncated, the subtitle gives way.
struct FigureCaption: View {
    var text: String
    /// A level colour (orange, red); nil is the plain secondary text.
    var tint: Color?

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            .lineLimit(1)
            .fixedSize()
    }
}

/// A small glass capsule with a short fact ("10 cores", "Swap 1.2 GB"); opaque under Reduce Transparency.
struct InfoPill: View {
    var text: String
    var tint: Color?
    var help: String?
    /// What VoiceOver reads when the visible text is a shortened form (the compact pressure pill); else the text.
    var spoken: String?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let label = HStack(spacing: 4) {
            if let tint {
                Circle().fill(tint.gradient).frame(width: 6, height: 6)
            }
            if let spoken {
                Text(text).truncationMode(.tail).accessibilityLabel(spoken)
            } else {
                Text(text).truncationMode(.tail)
            }
        }
        .font(.system(size: 10.5, weight: .medium, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .help(help ?? text)
        if reduceTransparency {
            label.background(Color(nsColor: .controlBackgroundColor), in: .capsule)
                .overlay(Capsule().strokeBorder(.separator, lineWidth: 1))
        } else {
            label.glassEffect(.regular, in: .capsule)
        }
    }
}

/// A thin capsule bar, filled to `fraction` (clamped; nil shows an empty track). Every horizontal bar of the panel
/// is this one, or the disk card's segmented bar drawn with the same height and track.
struct ThinBar: View {
    /// Shared with the disk card's segmented bar, so both cards' bars look alike.
    static let height: CGFloat = 5
    /// The empty part of the bar, shared with the disk card's segmented bar.
    static var track: some ShapeStyle { HierarchicalShapeStyle.primary.opacity(0.10) }

    var fraction: Double?
    var tint: Color
    /// A non-zero fraction is never drawn narrower than this, so a 1 % quota still shows (the Claude card).
    var minimumFill: CGFloat = 0
    /// No animation by default: a value that changes every second (CPU, memory) keeps a spring alive, and each of
    /// its frames is a SwiftUI update and a redraw inside the card's glass (audit #103, F1). Bars whose value
    /// changes rarely (Claude weekly quota, NAS volumes) pass `.smooth`.
    var animation: Animation? = nil

    var body: some View {
        GeometryReader { proxy in
            let share = fraction.flatMap(MetricFraction.clamped) ?? 0
            Capsule()
                .fill(tint.gradient)
                .frame(width: share > 0 ? max(minimumFill, proxy.size.width * share) : 0)
        }
        .frame(height: Self.height)
        .background(Self.track, in: .capsule)
        .clipShape(.capsule)
        .animation(animation, value: fraction)
    }
}

/// History line with a soft fill below it. Fewer than two points: a flat baseline, never a crash. Drawn by shapes
/// that get their size at drawing time, without a `GeometryReader` (#107).
struct Sparkline: View {
    var values: [Double]
    var domain: SparklineScale.Domain = .unit
    /// Points the full width stands for, so the line grows from the right while the history fills up.
    var capacity: Int
    var tint: Color
    /// Drawing height; the compact CPU and memory cards use a shorter one.
    var height: CGFloat = 30

    var body: some View {
        let heights = SparklineScale.normalized(values, domain: domain)
        ZStack(alignment: .topLeading) {
            if heights.count >= 2 {
                SparklineShape(heights: heights, capacity: capacity, closed: true)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.35), tint.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                SparklineShape(heights: heights, capacity: capacity, closed: false)
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            } else {
                SparklineBaseline().stroke(.primary.opacity(0.12), lineWidth: 1)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The history as a line (`closed` false) or as the area under it (`closed` true), right-aligned: the full width
/// stands for `capacity` points. Needs at least two heights (0...1).
private struct SparklineShape: Shape {
    var heights: [Double]
    var capacity: Int
    var closed: Bool

    func path(in rect: CGRect) -> Path {
        let step = rect.width / CGFloat(max(1, capacity - 1))
        let start = rect.width - step * CGFloat(heights.count - 1)
        let points = heights.enumerated().map { index, level in
            CGPoint(x: start + step * CGFloat(index), y: rect.height * (1 - CGFloat(level)))
        }
        var path = Path()
        guard let first = points.first, let last = points.last else { return path }
        if closed {
            path.move(to: CGPoint(x: first.x, y: rect.height))
            for point in points { path.addLine(to: point) }
            path.addLine(to: CGPoint(x: last.x, y: rect.height))
            path.closeSubpath()
        } else {
            path.addLines(points)
        }
        return path
    }
}

/// The flat line of a history with fewer than two points.
private struct SparklineBaseline: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.height - 0.5))
        path.addLine(to: CGPoint(x: rect.width, y: rect.height - 0.5))
        return path
    }
}

extension View {
    /// Calls `action` with the pointer's location (view coordinates, origin top-left) while it is over the view, and
    /// with nil when it leaves. Unlike `onHover` / `onContinuousHover`, which never fired in the desktop panel (an
    /// agent app is not active, its panel never key), it uses an always-active AppKit tracking area. Clicks and drags
    /// go through to the view below.
    func onPointer(_ action: @escaping @MainActor (CGPoint?) -> Void) -> some View {
        overlay(PointerTracker(action: action))
    }
}

private struct PointerTracker: NSViewRepresentable {
    let action: @MainActor (CGPoint?) -> Void

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.action = action
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.action = action
    }

    final class TrackingView: NSView {
        var action: (@MainActor (CGPoint?) -> Void)?

        override var isFlipped: Bool { true }

        // Transparent to clicks: only the tracking area matters.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas { removeTrackingArea(area) }
            addTrackingArea(
                NSTrackingArea(
                    rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
                    owner: self))
        }

        override func mouseEntered(with event: NSEvent) { report(event) }
        override func mouseMoved(with event: NSEvent) { report(event) }
        override func mouseExited(with event: NSEvent) { action?(nil) }

        // Removed while under the pointer: no exit arrives, so report one, after the SwiftUI update that removed it.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window == nil, let action else { return }
            Task { @MainActor in action(nil) }
        }

        private func report(_ event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            action?(bounds.contains(point) ? point : nil)
        }
    }
}

/// Pills that wrap onto as many lines as needed.
struct PillRow: View {
    var pills: [InfoPill]

    /// Extra gap, on top of the card's row spacing, between a pill row and a row of text next to it: the glass edge
    /// refracts what lies just outside it, so text 7 pt away showed as ghost text inside the pill (#90; renders from
    /// the NAS fixtures: ghost up to +3 pt, faint at +5 pt, none from +8 pt).
    static let textClearance: CGFloat = 8

    var body: some View {
        FlowLayout(spacing: 5, lineSpacing: 5) {
            ForEach(Array(pills.enumerated()), id: \.offset) { _, pill in pill }
        }
    }
}
