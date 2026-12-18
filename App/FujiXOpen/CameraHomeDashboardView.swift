import SwiftUI
import FujiKit

struct CameraHomeDashboardView: View {
    @Bindable var model: CameraModel
    @Bindable var statsStore: CameraStatsStore
    let onPrimaryConnect: () -> Void
    let onManualWiFi: () -> Void

    var body: some View {
        let savedCamera = model.pairing.savedCamera
        let stats = statsStore.stats
        let hasKnownCamera = savedCamera != nil || stats != nil

        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 22) {
                    heroHeader(compact: hasKnownCamera)
                    if hasKnownCamera {
                        cameraDashboardCard(
                            cameraName: stats?.cameraModel ?? savedCamera?.name ?? "Fujifilm Camera",
                            stats: stats
                        )
                    } else {
                        featureHighlights
                    }
                    Spacer(minLength: 8)
                    connectDock(savedCamera: savedCamera)
                }
                .frame(maxWidth: cameraColumnWidth)
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }

    private func heroHeader(compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : 14) {
            Image("FujiStamp")
                .resizable()
                .scaledToFit()
                .frame(width: compact ? 88 : 148, height: compact ? 88 : 148)
                .accessibilityHidden(true)
            Text("Fuji Kit")
                .font(compact ? .title2.bold() : .largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            if !compact {
                Text("For Fujifilm cameras that use the XApp connection workflow.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var featureHighlights: some View {
        HStack(spacing: 8) {
            highlightPill(icon: "photo.on.rectangle", title: "Photos")
            highlightPill(icon: "slider.horizontal.3", title: "Settings")
            highlightPill(icon: "sparkles", title: "Presets")
            highlightPill(icon: "externaldrive.badge.timemachine", title: "Backups")
        }
    }

    private func highlightPill(icon: String, title: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(.teal)
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
    }

    private func cameraDashboardCard(cameraName: String, stats: CameraStatistics?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(cameraName)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    if let subtitle = cameraSubtitle(stats: stats) {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Text(lastSeenLabel(stats?.lastConnectedAt))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.teal.opacity(0.14), in: Capsule())
                    .foregroundStyle(.teal)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                metricTile(
                    icon: "camera.shutter.button",
                    title: "Shutter Count",
                    value: stats?.shutterCount.map { $0.formatted() } ?? "—",
                    detail: stats?.shutterCount != nil ? "From EXIF" : "Reads on import"
                )
                metricTile(
                    icon: "square.and.arrow.down",
                    title: "Imported",
                    value: "\(stats?.totalPhotosImported ?? 0)",
                    detail: (stats?.totalBytesImported ?? 0) > 0
                        ? ByteCountFormatter.string(fromByteCount: Int64(clamping: stats?.totalBytesImported ?? 0), countStyle: .file)
                        : "Photos saved"
                )
                metricTile(
                    icon: "photo.on.rectangle.angled",
                    title: "Last Card",
                    value: stats != nil && stats!.lastCardPhotoCount > 0 ? "\(stats!.lastCardPhotoCount)" : "—",
                    detail: cardSplitLabel(stats: stats)
                )
                metricTile(
                    icon: batterySymbol(for: stats?.lastBatteryLevel),
                    title: "Last Battery",
                    value: stats?.lastBatteryLevel.map { "\($0)%" } ?? "—",
                    detail: stats.map { "\($0.sessionCount) \($0.sessionCount == 1 ? "session" : "sessions")" } ?? "Saved body"
                )
            }

            if let used = stats?.storageUsedFraction,
               let free = stats?.lastStorageFreeBytes,
               let capacity = stats?.lastStorageCapacityBytes {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("Last SD Card", systemImage: "sdcard")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(formatBytes(free)) free of \(formatBytes(capacity))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: used)
                        .tint(.teal)
                }
                .padding(.top, 2)
            }

            if let topSim = stats?.topFilmSimulation {
                HStack(spacing: 6) {
                    Image(systemName: "film")
                        .font(.caption2)
                        .foregroundStyle(.teal)
                    Text("Favorite Film Sim: \(topSim)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: .black.opacity(0.06), radius: 12, x: 0, y: 4)
    }

    private func metricTile(icon: String, title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(.teal)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(detail)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func connectDock(savedCamera: PairedCamera?) -> some View {
        VStack(spacing: 12) {
            CameraPrimaryButton(action: onPrimaryConnect) {
                Label(
                    savedCamera.map { "Connect to \($0.name ?? "camera")" } ?? "Pair a camera",
                    systemImage: savedCamera == nil ? "plus" : "camera.fill"
                )
            }
            .buttonStyle(TactileScaleButtonStyle())
            .disabled(model.busy)

            HStack(spacing: 10) {
                Button {
                    Task { await model.openGalleryOnExistingWiFi() }
                } label: {
                    Label("Gallery Wi-Fi", systemImage: "wifi")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .disabled(model.busy)

                Button(action: onManualWiFi) {
                    Label("Manual Wi-Fi", systemImage: "network")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .disabled(model.busy)
            }

            if savedCamera != nil {
                Button {
                    Task { await model.returnCameraToShooting() }
                } label: {
                    Label("Return Camera to Shooting", systemImage: "camera.viewfinder")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .tint(.orange)
                .disabled(model.busy || model.pairing.isWorking)
            }

            if model.busy {
                ProgressView("Connecting…")
                    .padding(.top, 4)
            }
            if let notice = model.disconnectNotice {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.teal)
                    .multilineTextAlignment(.center)
            }
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: .black.opacity(0.05), radius: 10, x: 0, y: 3)
    }

    private func cameraSubtitle(stats: CameraStatistics?) -> String? {
        var parts: [String] = []
        if let lens = stats?.lensName, !lens.isEmpty { parts.append(lens) }
        if let fw = stats?.firmwareVersion, !fw.isEmpty { parts.append("FW \(fw)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func lastSeenLabel(_ date: Date?) -> String {
        guard let date else { return "Saved" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private func cardSplitLabel(stats: CameraStatistics?) -> String {
        guard let stats, stats.lastCardPhotoCount > 0 else { return "Connect to scan" }
        return "\(stats.lastCardJPEGCount) JPG · \(stats.lastCardRAWCount) RAW"
    }

    private func batterySymbol(for level: UInt8?) -> String {
        guard let level else { return "battery.50percent" }
        switch level {
        case 85...: return "battery.100percent"
        case 60..<85: return "battery.75percent"
        case 35..<60: return "battery.50percent"
        case 15..<35: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    private func formatBytes(_ count: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: count), countStyle: .file)
    }
}

private struct TactileScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}
