import SwiftUI
import FujiKit

struct ExposurePresetsView: View {
    @Bindable var model: CameraModel
    @Bindable var settings: CameraSettingsStore
    @State private var editingPreset: ExposurePreset?
    @State private var showNewPreset = false
    @State private var showCaptureAlert = false
    @State private var captureName = ""

    var body: some View {
        let canApplyToCamera = !model.isGalleryOnlyMode && !settings.descriptions.isEmpty
        CenteredCameraLayout {
            VStack(spacing: 16) {
                if !canApplyToCamera && !settings.loading {
                    galleryModeBanner
                }
                if let status = settings.statusMessage {
                    VStack(spacing: 10) {
                        Label(status, systemImage: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.green)
                        if model.xAppRemoteModeActive {
                            Button {
                                Task { await model.disconnect() }
                            } label: {
                                Label("Return to Camera Shooting", systemImage: "camera.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.busy || settings.applying)
                        }
                    }
                    .cameraCard()
                }
                if let result = settings.lastResult, !result.skipped.isEmpty || !result.failed.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Skipped Settings")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                        ForEach(result.skipped + result.failed, id: \.code) { item in
                            Text("\(item.name): \(item.reason)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cameraCard()
                }
                CameraPrimaryButton {
                    captureName = ""
                    showCaptureAlert = true
                } label: {
                    Label("Save Current Camera Settings", systemImage: "plus.circle.fill")
                }
                .disabled(!canApplyToCamera || settings.applying)

                ForEach(settings.presets) { preset in
                    presetCard(preset, canApply: canApplyToCamera)
                }
            }
        }
        .navigationTitle("Presets")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if model.xAppRemoteModeActive {
                    Button("Shoot", systemImage: "camera.fill") {
                        Task { await model.disconnect() }
                    }
                    .disabled(model.busy || settings.applying)
                }
                Button("New Preset", systemImage: "plus") {
                    showNewPreset = true
                }
                Menu {
                    Button("Restore Default Presets", systemImage: "arrow.counterclockwise") {
                        settings.resetDefaultPresets()
                    }
                } label: {
                    Label("Preset options", systemImage: "ellipsis")
                }
            }
        }
        .alert("Save Current Settings", isPresented: $showCaptureAlert) {
            TextField("Preset name", text: $captureName)
            Button("Save") {
                settings.saveCurrentAsPreset(name: captureName, environment: .custom)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Creates an editable preset from your camera’s current exposure and color settings.")
        }
        .sheet(isPresented: $showNewPreset) {
            NavigationStack {
                ExposurePresetEditorView(
                    preset: ExposurePreset(name: "", environment: .custom)
                ) { saved in
                    settings.upsertPreset(saved)
                }
            }
            .tint(.teal)
        }
        .sheet(item: $editingPreset) { preset in
            NavigationStack {
                ExposurePresetEditorView(preset: preset) { saved in
                    settings.upsertPreset(saved)
                } onDelete: {
                    settings.deletePreset(id: preset.id)
                }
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
                    Text("Create, edit, and organize presets here. Switch to Remote Shooting mode to apply them to your camera.")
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

    private func presetCard(_ preset: ExposurePreset, canApply: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: preset.environment.symbolName)
                    .font(.title3)
                    .foregroundStyle(.teal)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 4) {
                    Text(preset.name)
                        .font(.headline)
                    if !preset.notes.isEmpty {
                        Text(preset.notes)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer()
                Button {
                    editingPreset = preset
                } label: {
                    Image(systemName: "pencil")
                        .font(.subheadline)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            if !preset.summaryTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(preset.summaryTags, id: \.self) { tag in
                            Text(tag)
                                .font(.caption.monospacedDigit())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: Capsule())
                        }
                    }
                }
            }
            Button {
                Task { await settings.applyPreset(preset, on: model) }
            } label: {
                Label(
                    canApply ? "Apply to Camera" : "Apply (Remote Mode Only)",
                    systemImage: canApply ? "bolt.fill" : "lock.fill"
                )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(!canApply || settings.applying || settings.loading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cameraCard()
    }
}

struct ExposurePresetEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var environment: ExposureEnvironment
    @State private var notes: String
    @State private var iso: UInt16
    @State private var includeISO: Bool
    @State private var autoISOSlot: AutoISOSlot
    @State private var includeAutoISO: Bool
    @State private var shutterSpeed: UInt32
    @State private var includeShutter: Bool
    @State private var aperture: UInt16
    @State private var includeAperture: Bool
    @State private var exposureBias: Int16
    @State private var includeBias: Bool
    @State private var whiteBalance: WhiteBalancePreset
    @State private var includeWB: Bool
    @State private var filmSimulation: FilmSimulationPreset
    @State private var includeFilm: Bool

    private let original: ExposurePreset
    private let onSave: (ExposurePreset) -> Void
    private let onDelete: (() -> Void)?

    private let isoChoices: [UInt16] = [125, 200, 400, 800, 1600, 3200, 6400]
    private let shutterChoices: [UInt32] = [10000, 2500, 667, 333, 167, 80, 40, 20, 10, 5]
    private let apertureChoices: [UInt16] = [140, 200, 280, 400, 560, 800, 1100, 1600]
    private let biasChoices: [Int16] = [-2000, -1333, -1000, -666, -333, 0, 333, 666, 1000, 1333, 2000]

    init(
        preset: ExposurePreset,
        onSave: @escaping (ExposurePreset) -> Void,
        onDelete: (() -> Void)? = nil
    ) {
        original = preset
        self.onSave = onSave
        self.onDelete = onDelete
        _name = State(initialValue: preset.name)
        _environment = State(initialValue: preset.environment)
        _notes = State(initialValue: preset.notes)
        _iso = State(initialValue: preset.iso ?? 400)
        _includeISO = State(initialValue: preset.iso != nil)
        _autoISOSlot = State(initialValue: preset.autoISOSlot ?? .auto1)
        _includeAutoISO = State(initialValue: preset.autoISOSlot != nil)
        _shutterSpeed = State(initialValue: preset.shutterSpeed ?? 80)
        _includeShutter = State(initialValue: preset.shutterSpeed != nil)
        _aperture = State(initialValue: preset.aperture ?? 280)
        _includeAperture = State(initialValue: preset.aperture != nil)
        _exposureBias = State(initialValue: preset.exposureBias ?? 0)
        _includeBias = State(initialValue: preset.exposureBias != nil)
        _whiteBalance = State(initialValue: preset.whiteBalance ?? .auto)
        _includeWB = State(initialValue: preset.whiteBalance != nil)
        _filmSimulation = State(initialValue: preset.filmSimulation ?? .provia)
        _includeFilm = State(initialValue: preset.filmSimulation != nil)
    }

    var body: some View {
        Form {
            Section("Details") {
                TextField("Preset Name", text: $name)
                Picker("Environment", selection: $environment) {
                    ForEach(ExposureEnvironment.allCases) { env in
                        Label(env.displayName, systemImage: env.symbolName).tag(env)
                    }
                }
                TextField("Notes (optional)", text: $notes)
            }
            Section("Exposure") {
                Toggle("Auto ISO Bank", isOn: $includeAutoISO)
                if includeAutoISO {
                    Picker("Bank", selection: $autoISOSlot) {
                        ForEach(AutoISOSlot.allCases) { slot in
                            Text(slot.displayName).tag(slot)
                        }
                    }
                }
                Toggle("ISO", isOn: $includeISO)
                if includeISO {
                    Picker("ISO Value", selection: $iso) {
                        ForEach(isoChoices, id: \.self) { value in
                            Text("ISO \(value)").tag(value)
                        }
                    }
                }
                Toggle("Shutter Speed", isOn: $includeShutter)
                if includeShutter {
                    Picker("Shutter", selection: $shutterSpeed) {
                        ForEach(shutterChoices, id: \.self) { value in
                            Text(ExposureValueFormatter.formatShutterSpeed(.uint32(value))).tag(value)
                        }
                    }
                }
                Toggle("Aperture", isOn: $includeAperture)
                if includeAperture {
                    Picker("Aperture", selection: $aperture) {
                        ForEach(apertureChoices, id: \.self) { value in
                            Text(ExposureValueFormatter.formatAperture(.uint16(value))).tag(value)
                        }
                    }
                }
                Toggle("Exposure Compensation", isOn: $includeBias)
                if includeBias {
                    Picker("EV Bias", selection: $exposureBias) {
                        ForEach(biasChoices, id: \.self) { value in
                            Text(ExposureValueFormatter.formatExposureBias(.int16(value))).tag(value)
                        }
                    }
                }
            }
            Section("Color") {
                Toggle("White Balance", isOn: $includeWB)
                if includeWB {
                    Picker("White Balance", selection: $whiteBalance) {
                        ForEach(WhiteBalancePreset.allCases, id: \.self) { value in
                            Text(value.displayName).tag(value)
                        }
                    }
                }
                Toggle("Film Simulation", isOn: $includeFilm)
                if includeFilm {
                    Picker("Film Simulation", selection: $filmSimulation) {
                        ForEach(FilmSimulationPreset.allCases, id: \.self) { value in
                            Text(value.displayName).tag(value)
                        }
                    }
                }
            }
            if let onDelete {
                Section {
                    Button("Delete Preset", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(original.name.isEmpty ? "New Preset" : "Edit Preset")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let updated = ExposurePreset(
                        id: original.id,
                        name: trimmed.isEmpty ? environment.displayName : trimmed,
                        environment: environment,
                        notes: notes,
                        iso: includeISO ? iso : nil,
                        autoISOSlot: includeAutoISO ? autoISOSlot : nil,
                        shutterSpeed: includeShutter ? shutterSpeed : nil,
                        aperture: includeAperture ? aperture : nil,
                        exposureBias: includeBias ? exposureBias : nil,
                        whiteBalance: includeWB ? whiteBalance : nil,
                        filmSimulation: includeFilm ? filmSimulation : nil,
                        isBuiltIn: original.isBuiltIn
                    )
                    onSave(updated)
                    dismiss()
                }
            }
        }
    }
}
