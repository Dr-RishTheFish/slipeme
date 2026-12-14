import AppKit
import SwiftUI

struct HandsFreeToolbarControl: View {
    var headPoseService: HeadPoseCaptureService
    @Binding var sensitivityRaw: String
    @Binding var invertMapping: Bool

    @State private var showPopover = false

    private let activeEmerald = Color(red: 0.15, green: 0.68, blue: 0.43)
    private let warningAmber = Color(red: 0.88, green: 0.60, blue: 0.15)
    private let errorCoral = Color(red: 0.90, green: 0.29, blue: 0.27)

    private var selectedSensitivity: HeadGestureSensitivity {
        HeadGestureSensitivity(rawValue: sensitivityRaw) ?? .balanced
    }

    private var sensitivityBinding: Binding<HeadGestureSensitivity> {
        Binding(
            get: { selectedSensitivity },
            set: { sensitivityRaw = $0.rawValue }
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            Button {
                headPoseService.setEnabled(!headPoseService.isEnabled)
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                        .overlay {
                            if isActivelyTracking {
                                Circle()
                                    .stroke(activeEmerald.opacity(0.35), lineWidth: 2.5)
                                    .frame(width: 11, height: 11)
                            }
                        }

                    Text("Hands-Free")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(headPoseService.isEnabled ? .primary : .secondary)
                }
                .padding(.leading, 10)
                .padding(.trailing, 7)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(headPoseService.isEnabled ? "Turn off Hands-Free head gestures" : "Enable Hands-Free head gestures (camera on-device only)")

            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(width: 1, height: 14)

            Button {
                showPopover.toggle()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 6)
                    .padding(.trailing, 9)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Hands-Free sensitivity & mapping settings")
            .popover(isPresented: $showPopover, arrowEdge: .bottom) {
                settingsPopover
            }
        }
        .background(
            headPoseService.isEnabled ? AnyShapeStyle(Color.primary.opacity(0.05)) : AnyShapeStyle(.regularMaterial),
            in: Capsule()
        )
        .overlay {
            Capsule()
                .strokeBorder(pillBorderColor, lineWidth: 1)
        }
    }

    private var settingsPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Hands-Free Controls")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(popoverStateText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(popoverStateColor)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("Sensitivity")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Picker("Sensitivity", selection: sensitivityBinding) {
                    ForEach(HeadGestureSensitivity.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(sensitivitySubtitle(for: selectedSensitivity))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Invert Mapping", isOn: $invertMapping)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.subheadline)

                Text(invertMapping ? "Nod Yes keeps · Shake No removes" : "Nod Yes removes · Shake No keeps")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if headPoseService.status == .permissionDenied {
                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Label("Camera access denied", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(errorCoral)

                    Text("Allow camera access in System Settings → Privacy & Security → Camera.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Button("Open Privacy Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else if headPoseService.status == .cameraUnavailable {
                Divider()

                Label("No camera available on this Mac", systemImage: "video.slash")
                    .font(.caption)
                    .foregroundStyle(errorCoral)
            }
        }
        .padding(14)
        .frame(width: 268)
    }

    private var popoverStateText: String {
        guard headPoseService.isEnabled else { return "Off" }
        switch headPoseService.status {
        case .permissionDenied:
            return "No Access"
        case .cameraUnavailable:
            return "Unavailable"
        default:
            return headPoseService.isPaused ? "Paused" : "On"
        }
    }

    private var popoverStateColor: Color {
        guard headPoseService.isEnabled else { return .secondary }
        switch headPoseService.status {
        case .permissionDenied, .cameraUnavailable:
            return errorCoral
        default:
            return headPoseService.isPaused ? warningAmber : activeEmerald
        }
    }

    private var isActivelyTracking: Bool {
        guard headPoseService.isEnabled, !headPoseService.isPaused else { return false }
        if case .tracking = headPoseService.status {
            return true
        }
        return false
    }

    private var statusDotColor: Color {
        guard headPoseService.isEnabled else {
            return .secondary.opacity(0.45)
        }
        switch headPoseService.status {
        case .tracking:
            return headPoseService.isPaused ? warningAmber : activeEmerald
        case .calibrating, .pausedLookingAway, .noFace, .inactive:
            return warningAmber
        case .permissionDenied, .cameraUnavailable:
            return errorCoral
        }
    }

    private var pillBorderColor: Color {
        guard headPoseService.isEnabled else {
            return Color.primary.opacity(0.09)
        }
        switch headPoseService.status {
        case .tracking where !headPoseService.isPaused:
            return activeEmerald.opacity(0.32)
        case .permissionDenied, .cameraUnavailable:
            return errorCoral.opacity(0.32)
        default:
            return Color.primary.opacity(0.16)
        }
    }

    private func sensitivitySubtitle(for sensitivity: HeadGestureSensitivity) -> String {
        switch sensitivity {
        case .responsive:
            return "Subtle motion (~6° nod · ~8° shake)"
        case .balanced:
            return "Natural everyday motion (~8° nod · ~11° shake)"
        case .deliberate:
            return "Intentional motion (~11° nod · ~14° shake)"
        }
    }
}

struct HandsFreeDeckBanner: View {
    let status: HeadPoseStatus
    let liveTilt: CGPoint
    let invertMapping: Bool
    let isPaused: Bool

    private let activeEmerald = Color(red: 0.15, green: 0.68, blue: 0.43)
    private let warningAmber = Color(red: 0.88, green: 0.60, blue: 0.15)
    private let errorCoral = Color(red: 0.90, green: 0.29, blue: 0.27)

    private var promptText: String {
        if invertMapping {
            return "Keep this file? · Nod Yes (→) · Shake No (←)"
        }
        return "Trash this file? · Nod Yes (←) · Shake No (→)"
    }

    private var clampedTiltOffset: CGSize {
        let maxRadius: CGFloat = 5.5
        let clampedX = max(-1.0, min(1.0, liveTilt.x))
        let clampedY = max(-1.0, min(1.0, liveTilt.y))
        return CGSize(width: clampedX * maxRadius, height: -clampedY * maxRadius)
    }

    private var inlineStatus: (text: String, color: Color)? {
        switch status {
        case .calibrating:
            return ("Centering pose…", warningAmber)
        case .pausedLookingAway:
            return ("Paused — looking away", warningAmber)
        case .noFace:
            return ("No face detected", warningAmber)
        case .permissionDenied:
            return ("Camera permission denied in System Settings", errorCoral)
        case .cameraUnavailable:
            return ("Camera unavailable", errorCoral)
        case .tracking:
            return isPaused ? ("Paused", .secondary) : nil
        case .inactive:
            return isPaused ? ("Paused", .secondary) : nil
        }
    }

    private var dotColor: Color {
        switch status {
        case .tracking where !isPaused:
            return activeEmerald
        case .permissionDenied, .cameraUnavailable:
            return errorCoral
        case .calibrating, .pausedLookingAway, .noFace, .inactive, .tracking:
            return warningAmber
        }
    }

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.05))
                        .frame(width: 18, height: 18)
                        .overlay {
                            Circle()
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                        }

                    Circle()
                        .fill(Color.primary.opacity(0.18))
                        .frame(width: 2.5, height: 2.5)

                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                        .offset(clampedTiltOffset)
                        .animation(.interpolatingSpring(stiffness: 260, damping: 24), value: liveTilt)
                }

                Text(promptText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
            }

            Group {
                if let inlineStatus {
                    Text(inlineStatus.text)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(inlineStatus.color)
                } else {
                    Text(" ")
                        .font(.caption2)
                }
            }
            .frame(height: 14)
        }
    }
}
