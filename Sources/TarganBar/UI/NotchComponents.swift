//
//  NotchComponents.swift
//  TarganBar
//
//  Shared UI primitives for the notch shell and tabs.
//

import SwiftUI

struct TarganScrubberBar: View {
    let progress: Double
    var height: CGFloat = 4
    var interactive: Bool = true
    var continuous: Bool = false
    var onSeek: ((Double) -> Void)? = nil

    @State private var isHovering = false
    @State private var dragProgress: Double?

    private var displayed: Double {
        min(1.0, max(0.0, dragProgress ?? progress))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(isHovering ? 0.24 : 0.16))

                Capsule(style: .continuous)
                    .fill(Color.white.opacity(isHovering || dragProgress != nil ? 1.0 : 0.90))
                    .frame(width: max(0, geo.size.width * displayed))
            }
            .frame(height: (isHovering || dragProgress != nil) ? height + 2 : height)
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .onHover { hovering in
                guard interactive else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    isHovering = hovering
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard interactive, geo.size.width > 1 else { return }
                        let ratio = min(1.0, max(0.0, value.location.x / geo.size.width))
                        dragProgress = ratio
                        if continuous {
                            onSeek?(ratio)
                        }
                    }
                    .onEnded { value in
                        guard interactive, geo.size.width > 1 else { return }
                        let ratio = min(1.0, max(0.0, value.location.x / geo.size.width))
                        dragProgress = nil
                        onSeek?(ratio)
                    }
            )
        }
        .frame(height: 12)
    }
}

struct TarganBadge: View {
    let text: String
    var fontSize: CGFloat = 9.5

    var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: .semibold))
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(Color.white.opacity(0.11)))
            .foregroundStyle(.white.opacity(0.88))
    }
}

struct TarganIconCircleButton: View {
    let systemImage: String
    let help: String
    var size: CGFloat = 24
    var iconSize: CGFloat = 11
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(.white.opacity(0.76))
                .frame(width: size, height: size)
                .background(Circle().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct TarganActionPill: View {
    let title: String
    let systemImage: String
    var prominent: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11.5, weight: prominent ? .semibold : .medium))
                .foregroundStyle(prominent ? Color.black : Color.white)
                .padding(.horizontal, prominent ? 12 : 11)
                .padding(.vertical, 6)
                .background(Capsule(style: .continuous).fill(prominent ? Color.white : Color.white.opacity(0.10)))
        }
        .buttonStyle(.plain)
    }
}

struct TarganVolumeControlBar: View {
    @ObservedObject private var dev = DeviceAudioEngine.shared
    var showPercent: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                dev.toggleMute()
            } label: {
                Image(systemName: dev.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(dev.isMuted ? Color.orange : .white.opacity(0.86))
            }
            .buttonStyle(.plain)

            TarganScrubberBar(progress: Double(dev.volume), height: 4, interactive: true, continuous: true) { ratio in
                dev.setVolume(Float(ratio))
            }

            if showPercent {
                Text("\(Int((dev.volume * 100).rounded()))%")
                    .font(.system(size: 10.5, design: .monospaced))
                    .frame(width: 34, alignment: .trailing)
            }
        }
    }
}

struct TarganKeycapHint: View {
    let keys: String
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.76))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                )
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }
}

struct SparklineShape: Shape {
    let values: [Double]
    var closed: Bool = false

    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard values.count >= 2 else {
            if !closed {
                p.move(to: CGPoint(x: 0, y: rect.midY))
                p.addLine(to: CGPoint(x: rect.width, y: rect.midY))
            }
            return p
        }

        let stepX = rect.width / CGFloat(max(1, values.count - 1))
        if closed {
            p.move(to: CGPoint(x: 0, y: rect.height))
        }
        for (idx, v) in values.enumerated() {
            let clamped = min(100, max(0, v))
            let x = CGFloat(idx) * stepX
            let y = rect.height - (CGFloat(clamped) / 100.0) * (rect.height - 4) - 2
            if idx == 0 && !closed {
                p.move(to: CGPoint(x: x, y: y))
            } else {
                p.addLine(to: CGPoint(x: x, y: y))
            }
        }
        if closed {
            p.addLine(to: CGPoint(x: rect.width, y: rect.height))
            p.closeSubpath()
        }
        return p
    }
}

extension View {
    func targanCardSurface(cornerRadius: CGFloat = 14) -> some View {
        self
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.white.opacity(0.058))
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.035), Color.clear],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.18),
                                Color.white.opacity(0.07),
                                Color.white.opacity(0.04)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.6
                    )
            )
    }
}

func formatDuration(_ sec: Double) -> String {
    let total = max(0, Int(sec))
    return String(format: "%02d:%02d", total / 60, total % 60)
}
