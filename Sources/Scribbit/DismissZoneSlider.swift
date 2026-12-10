import SwiftUI
import ScribbitCore

/// One distance track from the note's edge with two handles: where the hover
/// dismiss countdown starts (the safe margin) and where it reaches full speed.
/// Values are normalized by `DismissZone`, so dragging the margin past the
/// full-speed handle pushes it along.
struct DismissZoneSlider: View {
    let zone: DismissZone
    let changed: (DismissZone) -> Void

    private enum Handle { case margin, fullSpeed }
    @State private var dragging: Handle?
    private let thumb: CGFloat = 14
    private let space = "dismissZoneTrack"

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { proxy in
                let usable = max(1, proxy.size.width - thumb)
                let x = { (points: CGFloat) in thumb / 2 + points / DismissZone.trackLength * usable }
                let points = { (location: CGFloat) in (location - thumb / 2) / usable * DismissZone.trackLength }
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary).frame(height: 4)
                    Rectangle()
                        .fill(LinearGradient(colors: [Color.accentColor.opacity(0.15), Color.accentColor],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(0, x(zone.fullSpeed) - x(zone.margin)), height: 4)
                        .offset(x: x(zone.margin))
                    Capsule().fill(Color.accentColor)
                        .frame(width: max(0, proxy.size.width - x(zone.fullSpeed)), height: 4)
                        .offset(x: x(zone.fullSpeed))
                    handle("Safe margin", zone.marginLabel, zone.margin) {
                        changed(DismissZone(margin: $0, fullSpeed: zone.fullSpeed))
                    }
                    .offset(x: x(zone.margin) - thumb / 2)
                    handle("Full speed from", DismissZone.label(zone.fullSpeed), zone.fullSpeed) {
                        changed(DismissZone(margin: zone.margin, fullSpeed: $0))
                    }
                    .offset(x: x(zone.fullSpeed) - thumb / 2)
                }
                .frame(height: proxy.size.height)
                .contentShape(Rectangle())
                .coordinateSpace(name: space)
                // One drag for the whole track picks the nearer handle. When
                // they overlap it goes by direction: left moves the margin,
                // right moves full speed, so neither can get stuck under the other.
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(space))
                    .onChanged { drag in
                        let handle = dragging ?? {
                            let start = drag.startLocation.x
                            let toMargin = abs(start - x(zone.margin)), toFull = abs(start - x(zone.fullSpeed))
                            if abs(toMargin - toFull) < 1 { return drag.translation.width < 0 ? .margin : .fullSpeed }
                            return toMargin < toFull ? .margin : .fullSpeed
                        }()
                        dragging = handle
                        let value = points(drag.location.x)
                        changed(handle == .margin ? DismissZone(margin: value, fullSpeed: zone.fullSpeed)
                                                  : DismissZone(margin: zone.margin, fullSpeed: value))
                    }
                    .onEnded { _ in dragging = nil })
            }
            .frame(height: thumb + 4)
            HStack {
                Text(zone.closesOnExit ? "Safe \(zone.marginLabel)" : zone.marginLabel)
                Spacer()
                if zone.closesOnExit {
                    Text(zone.ramp == 0 ? "Full speed past it" : "Full speed from \(DismissZone.label(zone.fullSpeed))")
                }
            }
            .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dismissZoneSlider")
    }

    private func handle(_ label: String, _ valueLabel: String, _ value: CGFloat,
                        set: @escaping (CGFloat) -> Void) -> some View {
        Circle()
            .fill(.white)
            .overlay(Circle().strokeBorder(.black.opacity(0.15), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
            .frame(width: thumb, height: thumb)
            .contentShape(Circle().inset(by: -6))
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(valueLabel)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: set(value + DismissZone.step)
                case .decrement: set(value - DismissZone.step)
                @unknown default: break
                }
            }
    }
}
