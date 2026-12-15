import AppKit
import AVFoundation
import SwiftUI

struct HandsFreeToolbarControl: View {
    var headPoseService: HeadPoseCaptureService
    @Binding var sourceModeRaw: String
    @Binding var sensitivityRaw: String
    @Binding var invertMapping: Bool

    @State private var showPopover = false
    @State private var showConsent = false
    @State private var calibrateOnStart = false

    private let activeEmerald = Color(red: 0.15, green: 0.68, blue: 0.43)
    private let warningAmber = Color(red: 0.88, green: 0.60, blue: 0.15)
    private let errorCoral = Color(red: 0.90, green: 0.29, blue: 0.27)

    private var selectedSourceMode: HandsFreeSourceMode {
        HandsFreeSourceMode(rawValue: sourceModeRaw) ?? .auto
    }

    private var sourceModeBinding: Binding<HandsFreeSourceMode> {
        Binding(
            get: { selectedSourceMode },
            set: { sourceModeRaw = $0.rawValue }
        )
    }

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
                if headPoseService.isEnabled {
                    headPoseService.stop()
                } else {
                    calibrateOnStart = false
                    showConsent = true
                }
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

                    if headPoseService.isEnabled && headPoseService.activeSource != .none {
                        Image(systemName: headPoseService.activeSource == .airPods ? "airpodspro" : "camera")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(sourceIconColor)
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
            .help(headPoseService.isEnabled ? "Turn off Hands-Free head gestures" : "Enable Hands-Free head gestures (AirPods or Camera, on-device only)")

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
            .help("Hands-Free source, sensitivity & mapping settings")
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
        .alert("Enable Hands-Free?", isPresented: $showConsent) {
            Button("Cancel", role: .cancel) {}
            Button("I agree") {
                if calibrateOnStart {
                    headPoseService.startGuidedCalibration()
                } else {
                    headPoseService.setEnabled(true)
                }
            }
        } message: {
            Text("Slipeme uses camera face landmarks or AirPods motion on this device to recognize nods and shakes until you turn Hands-Free off. Auto can switch to the camera. Keep others out of view. No video or raw samples are saved or shared. Calibration saves thresholds and a date until reset or replaced. Review the queue before confirming.")
        }
    }

    private var settingsPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            Link("Privacy, use & license ↗", destination: URL(string: "https://github.com/Dr-RishTheFish/slipeme/blob/main/PRIVACY.md")!)
                .font(.caption)
            HStack {
                Text("Hands-Free Controls")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(popoverStateText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(popoverStateColor)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("Tracking Source")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Picker("Tracking Source", selection: sourceModeBinding) {
                    ForEach(HandsFreeSourceMode.allCases) { mode in
                        Text(mode.shortTitle).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                HStack(spacing: 5) {
                    Image(systemName: sourceStatusSymbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(sourceStatusColor)
                    Text(sourceStatusLine)
                        .font(.caption2)
                        .foregroundStyle(sourceStatusColor)
                }
            }

            Divider()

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

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Calibration")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(headPoseService.activeCalibration != nil ? "Personal profile active" : "Using preset defaults")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(headPoseService.activeCalibration != nil ? activeEmerald : .secondary)
                }

                HStack(spacing: 6) {
                    Button {
                        showPopover = false
                        if headPoseService.isEnabled {
                            headPoseService.startGuidedCalibration()
                        } else {
                            calibrateOnStart = true
                            showConsent = true
                        }
                    } label: {
                        Label("Calibrate…", systemImage: "scope")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Recenter") {
                        headPoseService.recenterPose()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!headPoseService.isEnabled || headPoseService.isPaused)

                    if headPoseService.activeCalibration != nil {
                        Button("Reset") {
                            headPoseService.resetCalibration()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            if headPoseService.status == .permissionDenied {
                Divider()

                let isAirPodsMode = headPoseService.activeSource == .airPods || selectedSourceMode == .airPodsOnly
                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        isAirPodsMode ? "Motion access denied" : "Camera access denied",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(errorCoral)

                    Text(
                        isAirPodsMode
                            ? "Allow Motion & Fitness access in System Settings → Privacy & Security."
                            : "Allow camera access in System Settings → Privacy & Security → Camera."
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    Button("Open Privacy Settings") {
                        let settingsURLString = isAirPodsMode
                            ? "x-apple.systempreferences:com.apple.preference.security?Privacy_Motion"
                            : "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
                        if let url = URL(string: settingsURLString) {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else if headPoseService.status == .cameraUnavailable {
                Divider()

                let isAirPodsMode = headPoseService.activeSource == .airPods || selectedSourceMode == .airPodsOnly
                Label(
                    isAirPodsMode ? "Spatial AirPods motion unavailable" : "No camera available on this Mac",
                    systemImage: isAirPodsMode ? "airpodspro" : "video.slash"
                )
                .font(.caption)
                .foregroundStyle(errorCoral)
            }
        }
        .padding(14)
        .frame(width: 280)
    }

    private var sourceStatusSymbol: String {
        if headPoseService.activeSource == .airPods {
            return "airpodspro"
        }
        if headPoseService.activeSource == .camera {
            return "camera"
        }
        return selectedSourceMode == .cameraOnly ? "camera" : "airpodspro"
    }

    private var sourceStatusColor: Color {
        if headPoseService.activeSource == .airPods && headPoseService.isAirPodsConnected && !headPoseService.isPaused {
            return activeEmerald
        }
        return .secondary
    }

    private var sourceStatusLine: String {
        if headPoseService.isEnabled {
            switch headPoseService.activeSource {
            case .airPods:
                if headPoseService.isAirPodsConnected {
                    return headPoseService.isPaused ? "AirPods Connected · Paused" : "AirPods Connected · Gyro Active"
                }
                return "Connect Spatial AirPods"
            case .camera:
                if selectedSourceMode == .auto {
                    return "Using FaceTime Camera · Connect AirPods for gyro"
                }
                return "Using FaceTime Camera"
            case .none:
                break
            }
        }

        switch selectedSourceMode {
        case .auto:
            return headPoseService.isAirPodsConnected
                ? "AirPods Connected · Gyro ready"
                : "Auto · Uses AirPods when connected, else Camera"
        case .airPodsOnly:
            return headPoseService.isAirPodsConnected
                ? "AirPods Connected · Gyro ready"
                : "Connect Spatial AirPods"
        case .cameraOnly:
            return "Uses FaceTime Camera"
        }
    }

    private var sourceIconColor: Color {
        switch headPoseService.status {
        case .tracking where !headPoseService.isPaused:
            return .primary
        case .permissionDenied, .cameraUnavailable:
            return errorCoral
        default:
            return .secondary
        }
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
            return "Subtle double-nod (~4.5°) · ~8° shake"
        case .balanced:
            return "Natural double-nod (~6°) · ~11° shake"
        case .deliberate:
            return "Intentional double-nod (~8°) · ~14° shake"
        }
    }
}

struct HandsFreeDeckBanner: View {
    let status: HeadPoseStatus
    let liveTilt: CGPoint
    let invertMapping: Bool
    let isPaused: Bool
    var activeSource: ActiveTrackingSource = .none

    @Environment(HeadPoseCaptureService.self) private var envHeadPoseService: HeadPoseCaptureService?

    private let activeEmerald = Color(red: 0.15, green: 0.68, blue: 0.43)
    private let readyBlue = Color(red: 0.20, green: 0.56, blue: 0.98)
    private let warningAmber = Color(red: 0.88, green: 0.60, blue: 0.15)
    private let errorCoral = Color(red: 0.90, green: 0.29, blue: 0.27)

    private var resolvedSource: ActiveTrackingSource {
        if activeSource != .none {
            return activeSource
        }
        return envHeadPoseService?.activeSource ?? .none
    }

    private var resolvedNodProgress: Int {
        envHeadPoseService?.nodProgress ?? 0
    }

    private var isReadyForGesture: Bool {
        envHeadPoseService?.isReadyForGesture ?? false
    }

    private var promptText: String {
        if invertMapping {
            return "Keep this file? · Double-Nod Yes (→) · Shake No (←)"
        }
        return "Trash this file? · Double-Nod Yes (←) · Shake No (→)"
    }

    private var clampedTiltOffset: CGSize {
        let maxRadius: CGFloat = 5.5
        let clampedX = max(-1.0, min(1.0, liveTilt.x))
        let clampedY = max(-1.0, min(1.0, liveTilt.y))
        return CGSize(width: clampedX * maxRadius, height: -clampedY * maxRadius)
    }

    private var inlineStatus: (text: String, color: Color)? {
        let isAirPods = resolvedSource == .airPods
        switch status {
        case .calibrating:
            return ("Centering pose…", warningAmber)
        case .pausedLookingAway:
            return ("Paused — looking away", warningAmber)
        case .noFace:
            return (isAirPods ? "Connect Spatial AirPods" : "No face detected", warningAmber)
        case .permissionDenied:
            return (
                isAirPods
                    ? "Motion permission denied in System Settings"
                    : "Camera permission denied in System Settings",
                errorCoral
            )
        case .cameraUnavailable:
            return (isAirPods ? "Headphone motion unavailable" : "Camera unavailable", errorCoral)
        case .tracking:
            return isPaused ? ("Paused", .secondary) : nil
        case .inactive:
            return isPaused ? ("Paused", .secondary) : nil
        }
    }

    private var dotColor: Color {
        switch status {
        case .tracking where !isPaused:
            return isReadyForGesture ? readyBlue : warningAmber
        case .permissionDenied, .cameraUnavailable:
            return errorCoral
        case .calibrating, .pausedLookingAway, .noFace, .inactive, .tracking:
            return warningAmber
        }
    }

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.05))
                        .frame(width: 18, height: 18)
                        .overlay {
                            Circle()
                                .strokeBorder(
                                    resolvedNodProgress == 1 ? errorCoral.opacity(0.85) : Color.primary.opacity(0.14),
                                    lineWidth: resolvedNodProgress == 1 ? 1.75 : 1
                                )
                                .scaleEffect(resolvedNodProgress == 1 ? 1.24 : 1.0)
                                .animation(.spring(response: 0.24, dampingFraction: 0.65), value: resolvedNodProgress)
                        }

                    Circle()
                        .fill(Color.primary.opacity(0.18))
                        .frame(width: 2.5, height: 2.5)

                    Circle()
                        .fill(resolvedNodProgress == 1 ? errorCoral : dotColor)
                        .frame(width: 6, height: 6)
                        .offset(clampedTiltOffset)
                        .animation(.interpolatingSpring(stiffness: 260, damping: 24), value: liveTilt)
                }

                if resolvedSource != .none {
                    HStack(spacing: 3) {
                        Image(systemName: resolvedSource.symbolName)
                            .font(.system(size: 10, weight: .semibold))
                        Text(resolvedSource.label)
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(resolvedSource == .airPods ? activeEmerald : .secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        resolvedSource == .airPods ? activeEmerald.opacity(0.11) : Color.primary.opacity(0.06),
                        in: Capsule()
                    )
                    .overlay {
                        Capsule()
                            .strokeBorder(
                                resolvedSource == .airPods ? activeEmerald.opacity(0.25) : Color.primary.opacity(0.08),
                                lineWidth: 1
                            )
                    }
                }

                Text(promptText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(1)

                if let envHeadPoseService {
                    Rectangle()
                        .fill(Color.primary.opacity(0.10))
                        .frame(width: 1, height: 12)

                    Button {
                        envHeadPoseService.startGuidedCalibration()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "scope")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Calibrate")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(envHeadPoseService.calibrationStep != .idle)
                    .help("Run quick 3-step head gesture calibration")
                }
            }
            .padding(.horizontal, 10)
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
                } else if resolvedNodProgress == 1 {
                    Text("Nod 1/2 — dip once more to confirm")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(errorCoral)
                } else if !isReadyForGesture, case .tracking = status, !isPaused {
                    Text("Wait…")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(warningAmber)
                } else if isReadyForGesture {
                    Text("Ready")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(readyBlue)
                } else {
                    Text(" ")
                        .font(.caption2)
                }
            }
            .frame(height: 14)
        }
    }
}

/// Compact floating camera preview showing live mirrored video + real-time Vision face-mapping overlay.
struct CameraFaceMappingOverlayCard: View {
    var headPoseService: HeadPoseCaptureService
    @State private var isCollapsed = false

    private let readyBlue = Color(red: 0.20, green: 0.56, blue: 0.98)
    private let warningAmber = Color(red: 0.88, green: 0.60, blue: 0.15)
    private let errorCoral = Color(red: 0.90, green: 0.29, blue: 0.27)

    private var accentColor: Color {
        if headPoseService.nodProgress == 1 {
            return errorCoral
        }
        switch headPoseService.status {
        case .tracking:
            return headPoseService.isReadyForGesture ? readyBlue : warningAmber
        case .calibrating, .pausedLookingAway, .noFace, .inactive:
            return warningAmber
        case .permissionDenied, .cameraUnavailable:
            return errorCoral
        }
    }

    private var badgeLabel: String {
        if headPoseService.nodProgress == 1 {
            return "NOD 1/2"
        }
        switch headPoseService.status {
        case .tracking:
            return headPoseService.isReadyForGesture ? "READY" : "WAIT…"
        case .calibrating:
            return "CENTERING"
        case .pausedLookingAway:
            return "LOOKING AWAY"
        case .noFace:
            return "NO FACE"
        default:
            return "CAMERA"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isCollapsed {
                ZStack(alignment: .topLeading) {
                    if let session = headPoseService.previewSession {
                        CameraPreviewLayerView(session: session)
                            .frame(width: 144, height: 108)
                            .clipped()
                    } else {
                        Rectangle()
                            .fill(Color.black.opacity(0.65))
                            .frame(width: 144, height: 108)
                            .overlay {
                                ProgressView()
                                    .controlSize(.small)
                            }
                    }

                    if let mapping = headPoseService.faceMapping {
                        faceMappingCanvas(mapping)
                            .frame(width: 144, height: 108)
                            .allowsHitTesting(false)
                    }

                    HStack(spacing: 4) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(accentColor)
                                .frame(width: 5.5, height: 5.5)
                            Text(badgeLabel)
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2.5)
                        .background(.black.opacity(0.55), in: Capsule())

                        Spacer(minLength: 4)

                        Button {
                            headPoseService.startGuidedCalibration()
                        } label: {
                            Image(systemName: "scope")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(4.5)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(headPoseService.calibrationStep != .idle)
                        .help("Calibrate head gestures")

                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                isCollapsed = true
                            }
                        } label: {
                            Image(systemName: "eye.slash")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(4.5)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Hide camera preview")
                    }
                    .padding(5)
                }
                .frame(width: 144, height: 108)
            } else {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        isCollapsed = false
                    }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(accentColor)
                            .frame(width: 6, height: 6)
                        Image(systemName: "video")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Show Face Map")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: isCollapsed ? 20 : 12, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: isCollapsed ? 20 : 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: isCollapsed ? 20 : 12, style: .continuous)
                .strokeBorder(accentColor.opacity(0.45), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
    }

    private func faceMappingCanvas(_ mapping: FaceMappingSnapshot) -> some View {
        Canvas { context, size in
            let rect = CGRect(
                x: mapping.faceBox.minX * size.width,
                y: mapping.faceBox.minY * size.height,
                width: mapping.faceBox.width * size.width,
                height: mapping.faceBox.height * size.height
            )
            let boxPath = RoundedRectangle(cornerRadius: 6, style: .continuous).path(in: rect)
            context.stroke(boxPath, with: .color(accentColor.opacity(0.85)), lineWidth: 1.5)

            let leftEyePt = CGPoint(x: mapping.leftEye.x * size.width, y: mapping.leftEye.y * size.height)
            let rightEyePt = CGPoint(x: mapping.rightEye.x * size.width, y: mapping.rightEye.y * size.height)
            let eyeMidPt = CGPoint(x: (leftEyePt.x + rightEyePt.x) * 0.5, y: (leftEyePt.y + rightEyePt.y) * 0.5)
            let nosePt = CGPoint(x: mapping.noseTip.x * size.width, y: mapping.noseTip.y * size.height)

            var tLine = Path()
            tLine.move(to: leftEyePt)
            tLine.addLine(to: rightEyePt)
            tLine.move(to: eyeMidPt)
            tLine.addLine(to: nosePt)
            context.stroke(tLine, with: .color(.white.opacity(0.75)), lineWidth: 1.2)

            for eyePt in [leftEyePt, rightEyePt] {
                let dotRect = CGRect(x: eyePt.x - 2.5, y: eyePt.y - 2.5, width: 5, height: 5)
                context.fill(Path(ellipseIn: dotRect), with: .color(.white))
            }

            let noseRect = CGRect(x: nosePt.x - 3.5, y: nosePt.y - 3.5, width: 7, height: 7)
            context.fill(Path(ellipseIn: noseRect), with: .color(accentColor))
            context.stroke(Path(ellipseIn: noseRect), with: .color(.white), lineWidth: 1)
        }
    }
}

private struct CameraPreviewLayerView: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> PreviewLayerNSView {
        let view = PreviewLayerNSView()
        view.updateSession(session)
        return view
    }

    func updateNSView(_ nsView: PreviewLayerNSView, context: Context) {
        nsView.updateSession(session)
    }

    final class PreviewLayerNSView: NSView {
        private let previewLayer = AVCaptureVideoPreviewLayer()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            previewLayer.videoGravity = .resizeAspect
            layer = previewLayer
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func layout() {
            super.layout()
            previewLayer.frame = bounds
            if let connection = previewLayer.connection, connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
        }

        func updateSession(_ session: AVCaptureSession) {
            if previewLayer.session !== session {
                previewLayer.session = session
            }
            if let connection = previewLayer.connection, connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
        }
    }
}


struct HandsFreeCalibrationOverlay: View {
    var headPoseService: HeadPoseCaptureService

    var body: some View {
        ZStack {
            Color.black.opacity(0.16)
                .ignoresSafeArea()

            HandsFreeCalibrationCard(headPoseService: headPoseService)
        }
    }
}

struct HandsFreeCalibrationCard: View {
    var headPoseService: HeadPoseCaptureService

    private let activeEmerald = Color(red: 0.15, green: 0.68, blue: 0.43)
    private let readyBlue = Color(red: 0.20, green: 0.56, blue: 0.98)
    private let errorCoral = Color(red: 0.90, green: 0.29, blue: 0.27)

    private var sourceLabel: String {
        switch headPoseService.activeSource {
        case .airPods:
            return "AirPods"
        case .camera:
            return "Camera"
        case .none:
            return headPoseService.sourceMode == .airPodsOnly ? "AirPods" : "Camera"
        }
    }

    private var sourceSymbol: String {
        headPoseService.activeSource == .airPods ? "airpodspro" : "camera"
    }

    private var activeStepNumber: Int {
        switch headPoseService.calibrationStep {
        case .idle:
            return 0
        case .neutral:
            return 1
        case .nod:
            return 2
        case .shake:
            return 3
        case .completed:
            return 4
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Label("Head Gesture Calibration", systemImage: "scope")
                    .font(.headline)

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: sourceSymbol)
                        .font(.system(size: 10, weight: .semibold))
                    Text(sourceLabel)
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06), in: Capsule())
            }

            HStack(spacing: 6) {
                ForEach(1...3, id: \.self) { step in
                    Capsule()
                        .fill(stepPillColor(for: step))
                        .frame(height: 4)
                }
            }

            stepContent

            HStack(spacing: 8) {
                Spacer()
                if case .completed = headPoseService.calibrationStep {
                    Button("Redo") {
                        headPoseService.startGuidedCalibration()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)

                    Button("Done") {
                        headPoseService.cancelGuidedCalibration()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel") {
                        headPoseService.cancelGuidedCalibration()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(22)
        .frame(width: 390)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.22), radius: 24, y: 10)
    }

    @ViewBuilder
    private var stepContent: some View {
        switch headPoseService.calibrationStep {
        case .idle:
            EmptyView()

        case .neutral(let progress):
            VStack(alignment: .leading, spacing: 10) {
                Text("Step 1/3 · Hold still looking at screen")
                    .font(.subheadline.weight(.semibold))

                Text("Establishing your comfortable neutral posture…")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ProgressView(value: min(1, max(0, progress)))
                    .tint(readyBlue)
            }

        case .nod(let progress, let peakAmplitude):
            VStack(alignment: .leading, spacing: 10) {
                Text("Step 2/3 · Double-Nod")
                    .font(.subheadline.weight(.semibold))

                Text(
                    progress >= 0.5
                        ? "1 of 2 nods detected — dip once more!"
                        : "Nod comfortably down & back up twice (0/2)"
                )
                .font(.caption)
                .foregroundStyle(progress >= 0.5 ? activeEmerald : .secondary)

                ProgressView(value: min(1, max(0, progress)))
                    .tint(readyBlue)

                liveMetricBar(
                    label: "Peak dip",
                    degrees: peakAmplitude * 180.0 / .pi,
                    fraction: min(1.0, max(0.0, peakAmplitude / 0.18)),
                    tint: errorCoral
                )
            }

        case .shake(let progress, let peakSpan):
            VStack(alignment: .leading, spacing: 10) {
                Text("Step 3/3 · Shake Left & Right")
                    .font(.subheadline.weight(.semibold))

                Text(
                    progress >= 0.8
                        ? "Got it — centering…"
                        : (progress >= 0.4
                            ? "Great! Now swing the other way"
                            : "Shake your head left & right once naturally")
                )
                .font(.caption)
                .foregroundStyle(progress >= 0.4 ? activeEmerald : .secondary)

                ProgressView(value: min(1, max(0, progress)))
                    .tint(readyBlue)

                liveMetricBar(
                    label: "Peak swing",
                    degrees: peakSpan * 180.0 / .pi,
                    fraction: min(1.0, max(0.0, peakSpan / 0.36)),
                    tint: activeEmerald
                )
            }

        case .completed(let calibration):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(activeEmerald)

                    Text("Calibrated!")
                        .font(.title3.weight(.semibold))
                }

                Text("Saved personal thresholds for \(sourceLabel).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    thresholdBadge(
                        title: "Nod",
                        degrees: calibration.nodThreshold * 180.0 / .pi
                    )
                    thresholdBadge(
                        title: "Shake",
                        degrees: calibration.shakeThreshold * 180.0 / .pi
                    )
                }
                .padding(.top, 2)
            }
        }
    }

    private func liveMetricBar(label: String, degrees: Double, fraction: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1f°", degrees))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(degrees > 0.5 ? tint : .secondary)
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(tint.opacity(0.85))
                        .frame(width: max(4, proxy.size.width * fraction))
                        .animation(.easeOut(duration: 0.12), value: fraction)
                }
            }
            .frame(height: 6)
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func thresholdBadge(title: String, degrees: Double) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(String(format: "%.1f°", degrees))
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.05), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private func stepPillColor(for step: Int) -> Color {
        if activeStepNumber == 4 || step < activeStepNumber {
            return activeEmerald
        }
        if step == activeStepNumber {
            return readyBlue
        }
        return Color.primary.opacity(0.10)
    }
}
