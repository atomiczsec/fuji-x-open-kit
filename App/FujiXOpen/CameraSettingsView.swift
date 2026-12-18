import SwiftUI
import FujiKit

struct CameraSettingsView: View {
    @Bindable var model: CameraModel
    @Bindable var settings: CameraSettingsStore
    @State private var activePickerCode: UInt16?
    @State private var showAutoISO = false
    @State private var showCompatibility = false

    private static let exposureCodes: [UInt16] = [
        PTPPropertyCode.exposureTime.rawValue,
        PTPPropertyCode.fNumber.rawValue,
        PTPPropertyCode.exposureIndex.rawValue,
        PTPPropertyCode.exposureBiasCompensation.rawValue
    ]

    private static let colorAndShootingCodes: [UInt16] = [
        PTPPropertyCode.whiteBalance.rawValue,
        FujiPropertyCode.filmSimulation.rawValue,
        PTPPropertyCode.exposureMeteringMode.rawValue,
        PTPPropertyCode.focusMode.rawValue,
        PTPPropertyCode.exposureProgramMode.rawValue
    ]

    var body: some View {
        CenteredCameraLayout {
            VStack(spacing: 18) {
                if settings.loading && settings.descriptions.isEmpty {
                    ProgressView("Loading camera settings…")
                        .padding(.vertical, 32)
                } else if settings.descriptions.isEmpty {
                    emptyState
                } else {
                    exposureStrip
                    autoISOCard
                    colorAndShootingCard
                    compatibilitySummaryCard
                    if model.xAppRemoteModeActive {
                        returnToShootingCard
                    }
                }
                if let status = settings.statusMessage {
                    Label(status, systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                        .multilineTextAlignment(.center)
                }
                if let error = settings.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Compatibility", systemImage: "cpu") {
                    showCompatibility = true
                }
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await settings.loadSettings(from: model, force: true) }
                }
                .disabled(settings.loading || settings.applying)
            }
        }
        .sheet(isPresented: $showAutoISO) {
            NavigationStack {
                AutoISOManagementView(model: model, settings: settings)
            }
            .tint(.teal)
        }
        .sheet(isPresented: $showCompatibility) {
            NavigationStack {
                ModelCompatibilityView(capability: settings.capability)
            }
            .tint(.teal)
        }
        .sheet(item: Binding(
            get: { activePickerCode.map(IdentifiableCode.init) },
            set: { activePickerCode = $0?.code }
        )) { item in
            if let desc = settings.descriptions[item.code] {
                NavigationStack {
                    PropertyOptionPickerView(
                        description: desc,
                        dialGuidance: settings.capability?.dialGuidance(for: item.code)
                    ) { selected in
                        settings.setProperty(item.code, value: selected, on: model)
                    }
                }
                .tint(.teal)
            }
        }
        .task {
            await settings.loadSettings(from: model)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.largeTitle)
                .foregroundStyle(.teal)
            Text("Connected in Gallery Mode")
                .font(.headline)
            Text("Your camera’s Wi-Fi is currently in XApp Gallery mode for fast photo browsing and import. Switch to Remote Shooting mode to adjust live exposure settings.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            CameraPrimaryButton {
                Task { await settings.switchToRemoteMode(on: model) }
            } label: {
                Label("Switch to Remote Shooting", systemImage: "slider.horizontal.3")
            }
            .disabled(model.busy || settings.loading)
            HStack(spacing: 10) {
                Button {
                    showCompatibility = true
                } label: {
                    Label("Compatibility", systemImage: "cpu")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    Task { await settings.loadSettings(from: model, force: true) }
                } label: {
                    Label("Check Again", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(model.busy || settings.loading)
            }
        }
        .cameraCard()
    }

    private var exposureStrip: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Exposure")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(Self.exposureCodes, id: \.self) { code in
                    if let desc = settings.descriptions[code] {
                        exposureTile(desc)
                    }
                }
            }
        }
        .cameraCard()
    }

    private func exposureTile(_ desc: DevicePropertyDescription) -> some View {
        Button {
            activePickerCode = desc.code
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(ExposureValueFormatter.propertyName(for: desc.code))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !desc.isWritable {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                Text(ExposureValueFormatter.format(code: desc.code, value: desc.currentValue))
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private var autoISOCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Auto ISO", systemImage: "a.circle.fill")
                    .font(.headline)
                Spacer()
                Text(settings.autoISO.activeSlot.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.teal)
            }
            if settings.capability?.supportsAutoISOSelection == true {
                Picker("Auto ISO Slot", selection: Binding(
                    get: { settings.autoISO.activeSlot },
                    set: { slot in
                        Task { await settings.selectAutoISOSlot(slot, on: model) }
                    }
                )) {
                    ForEach(AutoISOSlot.allCases) { slot in
                        Text(slot.displayName).tag(slot)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!settings.autoISO.isSlotWritable)
            }
            if let activeProfile = settings.autoISO.profile(for: settings.autoISO.activeSlot) {
                Text(activeProfile.summary)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button {
                showAutoISO = true
            } label: {
                HStack {
                    Text("Configure AUTO1 / AUTO2 / AUTO3")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
        }
        .cameraCard()
    }

    private var colorAndShootingCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(Self.colorAndShootingCodes.enumerated()), id: \.element) { index, code in
                if let desc = settings.descriptions[code] {
                    if index > 0 { Divider() }
                    Button {
                        activePickerCode = code
                    } label: {
                        HStack {
                            Text(ExposureValueFormatter.propertyName(for: code))
                                .foregroundStyle(.primary)
                            Spacer()
                            if !desc.isWritable {
                                Image(systemName: "lock.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                            Text(ExposureValueFormatter.format(code: code, value: desc.currentValue))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .cameraCard()
    }

    private var returnToShootingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Ready to Shoot?", systemImage: "camera.viewfinder")
                .font(.subheadline.weight(.semibold))
            Text("Unlocks the camera screen and returns control to the camera body with your new settings active.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
            CameraPrimaryButton {
                Task { await model.disconnect() }
            } label: {
                Label("Return to Camera Shooting", systemImage: "camera.fill")
            }
            .disabled(model.busy || settings.applying)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cameraCard()
    }

    @ViewBuilder
    private var compatibilitySummaryCard: some View {
        if let capability = settings.capability, !capability.readOnlyRestrictions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("Physical Dial Locks Detected", systemImage: "dial.medium.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                ForEach(capability.readOnlyRestrictions.prefix(2), id: \.propertyCode) { item in
                    Text(item.guidance)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cameraCard()
        }
    }
}

private struct IdentifiableCode: Identifiable {
    let code: UInt16
    var id: UInt16 { code }
}

private struct PropertyOptionPickerView: View {
    @Environment(\.dismiss) private var dismiss
    let description: DevicePropertyDescription
    let dialGuidance: String?
    let onSelect: (PTPPropertyValue) -> Void

    var body: some View {
        List {
            if !description.isWritable {
                Section {
                    Label(
                        dialGuidance ?? "This setting is currently read-only on the camera.",
                        systemImage: "lock.fill"
                    )
                    .foregroundStyle(.orange)
                }
            }
            Section("Available Values") {
                ForEach(description.allowedValues, id: \.self) { value in
                    Button {
                        guard description.isWritable else { return }
                        onSelect(value)
                        dismiss()
                    } label: {
                        HStack {
                            Text(ExposureValueFormatter.format(code: description.code, value: value))
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                            Spacer()
                            if value == description.currentValue {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.teal)
                            }
                        }
                    }
                    .disabled(!description.isWritable)
                }
            }
        }
        .navigationTitle(ExposureValueFormatter.propertyName(for: description.code))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
        }
    }
}

struct AutoISOManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: CameraModel
    @Bindable var settings: CameraSettingsStore
    @State private var selectedBank: AutoISOSlot = .auto1
    @State private var draftBaseISO: UInt16 = 125
    @State private var draftMaxISO: UInt16 = 3200
    @State private var draftMinShutter: UInt32 = 80

    private let baseOptions: [UInt16] = [125, 160, 200, 400, 800]
    private let maxOptions: [UInt16] = [400, 800, 1600, 3200, 6400, 12800]
    private let minShutterOptions: [UInt32] = [0, 2500, 1250, 667, 333, 167, 80, 40, 20, 10]

    var body: some View {
        Form {
            Section("Active Bank") {
                Picker("Active Auto ISO", selection: Binding(
                    get: { settings.autoISO.activeSlot },
                    set: { slot in
                        Task { await settings.selectAutoISOSlot(slot, on: model) }
                    }
                )) {
                    ForEach(AutoISOSlot.allCases) { slot in
                        Text(slot.displayName).tag(slot)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!settings.autoISO.isSlotWritable)
            }

            Section("Edit Profile") {
                Picker("Profile Bank", selection: $selectedBank) {
                    ForEach(AutoISOSlot.autoBanks) { slot in
                        Text(slot.displayName).tag(slot)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: selectedBank) { _, _ in
                    loadDraft()
                }

                Picker("Default Sensitivity", selection: $draftBaseISO) {
                    ForEach(baseOptions, id: \.self) { iso in
                        Text("ISO \(iso)").tag(iso)
                    }
                }
                .disabled(!settings.autoISO.areProfilesWritable)

                Picker("Max. Sensitivity", selection: $draftMaxISO) {
                    ForEach(maxOptions, id: \.self) { iso in
                        Text("ISO \(iso)").tag(iso)
                    }
                }
                .disabled(!settings.autoISO.areProfilesWritable)

                Picker("Min. Shutter Speed", selection: $draftMinShutter) {
                    ForEach(minShutterOptions, id: \.self) { speed in
                        Text(ExposureValueFormatter.formatMinShutterSpeed(.uint32(speed))).tag(speed)
                    }
                }
                .disabled(!settings.autoISO.areProfilesWritable)

                Button {
                    let profile = AutoISOProfile(
                        slot: selectedBank,
                        defaultSensitivity: min(draftBaseISO, draftMaxISO),
                        maxSensitivity: max(draftBaseISO, draftMaxISO),
                        minShutterSpeed: draftMinShutter
                    )
                    Task { await settings.saveAutoISOProfile(profile, on: model) }
                } label: {
                    Label("Save \(selectedBank.displayName) to Camera", systemImage: "checkmark.circle.fill")
                }
                .disabled(!settings.autoISO.areProfilesWritable || settings.applying)
            }

            if !settings.autoISO.profiles.isEmpty {
                Section("Camera Banks") {
                    ForEach(settings.autoISO.profiles) { profile in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(profile.slot.displayName)
                                    .font(.headline)
                                if profile.slot == settings.autoISO.activeSlot {
                                    Text("Active")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2)
                                        .background(.teal.opacity(0.15), in: Capsule())
                                        .foregroundStyle(.teal)
                                }
                            }
                            Text(profile.summary)
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                Section {
                    Text("This camera firmware does not expose AUTO1–AUTO3 bank parameters over PTP.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Auto ISO Management")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
        }
        .onAppear {
            if settings.autoISO.activeSlot != .manual {
                selectedBank = settings.autoISO.activeSlot
            }
            loadDraft()
        }
    }

    private func loadDraft() {
        if let profile = settings.autoISO.profile(for: selectedBank) {
            draftBaseISO = profile.defaultSensitivity
            draftMaxISO = profile.maxSensitivity
            draftMinShutter = profile.minShutterSpeed
        }
    }
}

struct ModelCompatibilityView: View {
    @Environment(\.dismiss) private var dismiss
    let capability: CameraCapabilityProfile?

    var body: some View {
        List {
            if let capability {
                Section("Detected Camera") {
                    LabeledContent("Model", value: capability.device.model.isEmpty ? "Unknown" : capability.device.model)
                    LabeledContent("Profile", value: capability.modelSpec.modelFamily)
                    if !capability.device.version.isEmpty {
                        LabeledContent("Firmware", value: capability.device.version)
                    }
                    if let minFW = capability.modelSpec.minimumXAppFirmware {
                        LabeledContent("Recommended XApp FW", value: "\(minFW)+")
                    }
                    LabeledContent(
                        "Native BLE Backup",
                        value: capability.supportsNativeBLEBackup ? "Supported" : "Snapshot Fallback"
                    )
                }
                if !capability.modelSpec.notes.isEmpty {
                    Section("Model Notes") {
                        ForEach(capability.modelSpec.notes, id: \.self) { note in
                            Text(note).font(.footnote)
                        }
                    }
                }
                Section("Property Capabilities") {
                    ForEach(
                        capability.properties.values.sorted { $0.code < $1.code },
                        id: \.code
                    ) { prop in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(prop.name)
                                Spacer()
                                statusBadge(prop)
                            }
                            if let restriction = prop.dialRestriction {
                                Text(restriction.guidance)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }
            } else {
                Text("Connect to a camera and load settings to inspect compatibility.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Model Compatibility")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
        }
    }

    private func statusBadge(_ prop: PropertyCapability) -> some View {
        let label: String
        let color: Color
        if !prop.isSupported {
            label = "Unsupported"
            color = .secondary
        } else if prop.isWritable {
            label = "Read / Write"
            color = .green
        } else {
            label = "Read Only"
            color = .orange
        }
        return Text(label)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
    }
}
