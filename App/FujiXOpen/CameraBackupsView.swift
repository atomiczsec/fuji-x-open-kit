import SwiftUI
import FujiKit

struct CameraBackupsView: View {
    @Bindable var model: CameraModel
    @Bindable var settings: CameraSettingsStore
    @State private var showCreateAlert = false
    @State private var backupName = ""
    @State private var selectedBackup: CameraBackup?

    var body: some View {
        let canCaptureBackup = !model.isGalleryOnlyMode && !settings.descriptions.isEmpty
        CenteredCameraLayout {
            VStack(spacing: 16) {
                if !canCaptureBackup && !settings.loading {
                    galleryModeBanner
                }
                if let status = settings.statusMessage {
                    Label(status, systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                }
                if let error = settings.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }
                CameraPrimaryButton {
                    backupName = defaultBackupName()
                    showCreateAlert = true
                } label: {
                    Label(
                        canCaptureBackup ? "Back Up Camera Settings" : "Back Up (Remote Mode Only)",
                        systemImage: canCaptureBackup ? "arrow.down.doc.fill" : "lock.fill"
                    )
                }
                .disabled(!canCaptureBackup || settings.loading || settings.applying)

                if settings.backups.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "externaldrive.badge.timemachine")
                            .font(.largeTitle)
                            .foregroundStyle(.teal)
                        Text("No camera backups yet")
                            .font(.headline)
                        Text("Save multiple camera configurations to inspect differences and restore settings anytime.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .cameraCard()
                } else {
                    ForEach(settings.backups) { backup in
                        backupRow(backup)
                    }
                }
            }
        }
        .navigationTitle("Backups")
        .navigationBarTitleDisplayMode(.inline)
        .alert("New Camera Backup", isPresented: $showCreateAlert) {
            TextField("Backup name", text: $backupName)
            Button("Save Backup") {
                Task { await settings.createSnapshotBackup(name: backupName, from: model) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Captures all readable camera properties and Auto ISO banks from \(model.device?.model ?? "this camera").")
        }
        .sheet(item: $selectedBackup) { backup in
            NavigationStack {
                CameraBackupDetailView(model: model, settings: settings, backup: backup)
            }
            .tint(.teal)
        }
        .task {
            await settings.loadSettings(from: model)
        }
    }

    private var galleryModeBanner: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Connected in Gallery Mode")
                        .font(.subheadline.weight(.semibold))
                    Text("Inspect, rename, and export saved backups here. Switch to Remote Shooting mode to capture or restore settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            Button {
                Task { await settings.switchToRemoteMode(on: model) }
            } label: {
                Label("Switch to Remote Shooting", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(model.busy || settings.loading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cameraCard()
    }

    private func defaultBackupName() -> String {
        let modelName = model.device?.model ?? "Fujifilm"
        return "\(modelName) · \(Date.now.formatted(date: .abbreviated, time: .shortened))"
    }

    private func backupRow(_ backup: CameraBackup) -> some View {
        Button {
            selectedBackup = backup
        } label: {
            HStack(spacing: 12) {
                Image(systemName: backup.metadata.kind == .nativeBLE ? "antenna.radiowaves.left.and.right" : "doc.text.fill")
                    .font(.title3)
                    .foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 4) {
                    Text(backup.metadata.name)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("\(backup.metadata.cameraModel) · \(backup.metadata.kind.displayName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(backup.properties.count) settings · \(backup.metadata.createdAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cameraCard()
    }
}

struct CameraBackupDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: CameraModel
    @Bindable var settings: CameraSettingsStore
    let backup: CameraBackup
    @State private var showRestoreConfirm = false
    @State private var showRenameAlert = false
    @State private var renameText = ""

    var body: some View {
        let diffItems = backup.diff(against: settings.descriptions, capability: settings.capability)
        let changedCount = diffItems.filter(\.isChanged).count
        let modelMatches = backup.isModelCompatible(with: model.device?.model ?? "")

        List {
            Section("Backup Info") {
                LabeledContent("Name", value: backup.metadata.name)
                LabeledContent("Camera", value: backup.metadata.cameraModel)
                if !backup.metadata.firmwareVersion.isEmpty {
                    LabeledContent("Firmware", value: backup.metadata.firmwareVersion)
                }
                LabeledContent("Type", value: backup.metadata.kind.displayName)
                LabeledContent("Created", value: backup.metadata.createdAt.formatted(date: .abbreviated, time: .shortened))
            }

            if !modelMatches {
                Section {
                    Label(
                        "This backup was created on \(backup.metadata.cameraModel), while you are connected to \(model.device?.model ?? "another camera"). Only compatible settings will be restored.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(.orange)
                }
            }

            Section("Changes vs. Current Camera (\(changedCount))") {
                ForEach(diffItems) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(item.name)
                                .font(.subheadline.weight(item.isChanged ? .semibold : .regular))
                            Spacer()
                            if item.isChanged {
                                Text(ExposureValueFormatter.format(code: item.code, value: item.backupValue))
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.teal)
                            } else {
                                Text("Unchanged")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if item.isChanged, let current = item.currentValue {
                            Text("Current: \(ExposureValueFormatter.format(code: item.code, value: current))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if let reason = item.skipReason {
                            Text(reason)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }

            Section {
                let canRestore = !model.isGalleryOnlyMode && !settings.descriptions.isEmpty && !backup.properties.isEmpty
                Button {
                    showRestoreConfirm = true
                } label: {
                    Label(
                        canRestore ? "Restore to Camera" : "Restore (Remote Mode Only)",
                        systemImage: canRestore ? "arrow.up.doc.fill" : "lock.fill"
                    )
                }
                .disabled(!canRestore || settings.applying)

                if let json = settings.exportBackupJSON(backup) {
                    ShareLink(item: json, subject: Text(backup.metadata.name)) {
                        Label("Export Backup JSON", systemImage: "square.and.arrow.up")
                    }
                }

                Button("Rename Backup") {
                    renameText = backup.metadata.name
                    showRenameAlert = true
                }

                Button("Delete Backup", role: .destructive) {
                    settings.deleteBackup(id: backup.id)
                    dismiss()
                }
            }
        }
        .navigationTitle("Backup Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
        }
        .confirmationDialog("Restore Backup?", isPresented: $showRestoreConfirm, titleVisibility: .visible) {
            Button("Restore \(changedCount) Changed Settings") {
                Task {
                    await settings.restoreBackup(backup, on: model)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only writable settings that differ from the current camera state will be updated.")
        }
        .alert("Rename Backup", isPresented: $showRenameAlert) {
            TextField("Backup name", text: $renameText)
            Button("Save") {
                settings.renameBackup(id: backup.id, name: renameText)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}
