// Hoverable, native menus. Per-import choices are captured at enqueue time.
import SwiftUI
import RavaaKit

struct InputMenu<Items: View>: View {
    let icon: String
    let label: String
    let value: String
    var limit: CGFloat = 152
    var iconOnly = false
    @ViewBuilder var items: () -> Items
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    private var _theme = SwiftUI.Environment(\.theme)
    private var theme: Theme { _theme.wrappedValue }

    var body: some View {
        // macOS may reduce custom Menu labels to their raw text and icon.
        // Keep the frame outside the menu so the hit target stays visible.
        Menu { items() } label: {
            Label(value, systemImage: icon)
                .labelStyle(CompactMenuLabel(iconOnly: iconOnly))
                .font(app.font(13, .medium)).lineLimit(1).truncationMode(.middle)
        }
        .menuStyle(.borderlessButton)
        .tint(theme.text)
        .menuIndicator(.visible)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: limit + 45)
        .padding(.horizontal, 10).frame(height: 32)
        .background(theme.raised, in: RoundedRectangle(cornerRadius: iconOnly ? 16 : 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: iconOnly ? 16 : 8, style: .continuous).strokeBorder(theme.hairlineStrong, lineWidth: 0.8))
        .fixedSize()
        .help(label + " · " + value)
        .accessibilityLabel(label).accessibilityValue(value)
    }
}

private struct CompactMenuLabel: LabelStyle {
    let iconOnly: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.icon
            if !iconOnly { configuration.title }
        }
    }
}

struct SpeechControls: View {
    var live = false
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }

    private var language: Binding<String> {
        Binding(get: { live ? app.liveLanguageOption : app.mediaLanguage },
                set: { app.liveLanguageOption = $0; app.mediaLanguageOverride = $0 })
    }

    private var quality: Binding<QualityMode> {
        Binding(get: { live ? app.liveQuality : app.mediaQuality },
                set: { app.liveQuality = $0; app.mediaQualityOverride = $0 })
    }

    private var speakerOptions: [(Int, String)] {
        var items = [(0, "Auto")]
        for n in 1...10 { items.append((n, n == 2 ? "2 (1:1)" : String(n))) }
        return items
    }

    var body: some View {
        let options = app.languageChoices()
        HStack(spacing: 8) {
            if live {
                CapturePicker(icon: "mic", title: app.t("settings.inputDevice"),
                    selection: Binding(get: { app.selectedInputUID ?? "" }, set: app.selectInputDevice),
                    options: [("", app.t("live.inputDefault"))] + app.inputDevices.map { ($0.uid, $0.name) }, defaultValue: "")
                CapturePicker(icon: "globe", title: app.t("settings.spokenLanguage"), selection: language,
                              options: options.map { ($0.id, $0.label) }, defaultValue: "auto")
                CapturePicker(icon: "slider.horizontal.3", title: app.t("live.quality"), selection: quality,
                              options: QualityMode.allCases.map { ($0, app.qualityName($0)) }, defaultValue: .accurate)
                CapturePicker<Int>(icon: "person.2", title: "Speaker count", selection: Binding<Int>(
                    get: { app.speakerCount }, set: { app.speakerCount = $0 }),
                    options: speakerOptions, defaultValue: 0)
                    .disabled(app.settings.separateSpeakers == false)
            } else {
                InputMenu(icon: "globe", label: app.t("settings.spokenLanguage"),
                          value: options.first { $0.id == language.wrappedValue }?.label ?? language.wrappedValue) {
                    Picker(app.t("settings.spokenLanguage"), selection: language) {
                        ForEach(options, id: \.id) { Text($0.label).tag($0.id) }
                    }.pickerStyle(.inline)
                }
                InputMenu(icon: "slider.horizontal.3", label: app.t("live.quality"), value: app.qualityName(quality.wrappedValue)) {
                    Picker(app.t("live.quality"), selection: quality) {
                        ForEach(QualityMode.allCases, id: \.self) { Text(app.qualityName($0)).tag($0) }
                    }.pickerStyle(.inline)
                }
                if app.settings.separateSpeakers != false {
                    SpeakerCountPicker(count: Binding(get: { app.speakerCount }, set: { app.speakerCount = $0 }))
                }
            }
        }.disabled(app.modelsInTransition)
    }
}

private struct CapturePicker<Value: Hashable>: View {
    let icon: String
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    let defaultValue: Value
    @Environment(\.theme) private var theme
    @State private var expanded = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button { expanded.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 17))
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
            }.frame(width: 68, height: 44).foregroundStyle(theme.text)
                .background(theme.raised, in: shape)
                .overlay(shape.strokeBorder(expanded ? theme.accent : theme.hairlineStrong))
                .overlay(alignment: .topTrailing) {
                    if selection != defaultValue {
                        Circle().fill(theme.accent).frame(width: 6, height: 6).padding(6)
                    }
                }
                .contentShape(shape)
        }.buttonStyle(.plain).carbonHover(radius: 12)
            .help(title + " · " + (options.first { $0.0 == selection }?.1 ?? ""))
            .accessibilityLabel(title).accessibilityValue(options.first { $0.0 == selection }?.1 ?? "")
            .popover(isPresented: $expanded, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(AppFont.font(for: .en, size: 13, weight: .semibold)).foregroundStyle(theme.text2).padding(.leading, 32)
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(options, id: \.0) { option in
                                Button {
                                    selection = option.0
                                    expanded = false
                                } label: {
                                    HStack {
                                        Image(systemName: "checkmark").opacity(selection == option.0 ? 1 : 0)
                                        Text(option.1).lineLimit(2)
                                        Spacer()
                                    }.padding(9).contentShape(Rectangle())
                                }.buttonStyle(.plain).carbonHover().accessibilityAddTraits(selection == option.0 ? .isSelected : [])
                            }
                        }
                    }.frame(height: min(320, CGFloat(options.count) * 38))
                }.padding(12).frame(width: 320).foregroundStyle(theme.text).background(theme.panel)
            }
    }
}

struct MicrophoneChooser: View {
    var iconOnly = false
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }

    var body: some View {
        InputMenu(icon: "mic", label: app.t("settings.inputDevice"), value: app.inputDeviceLabel, limit: 176, iconOnly: iconOnly) {
            Picker(app.t("settings.inputDevice"), selection: Binding(
                get: { app.selectedInputUID ?? "" },
                set: { app.selectInputDevice($0) }
            )) {
                Text(app.t("live.inputDefault")).tag("")
                ForEach(app.inputDevices) { d in Text(d.name).tag(d.uid) }
            }
            .pickerStyle(.inline)
        }
        .disabled(app.inputDevices.isEmpty)
    }
}

struct SpeakerCountPicker: View {
    @Binding var count: Int
    var body: some View {
        Picker("Speaker count", selection: $count) {
            Text("Auto").tag(0)
            ForEach(1...10, id: \.self) { value in
                Text(value == 2 ? "2 (1:1)" : String(value)).tag(value)
            }
        }.help("Automatic or fixed speaker count")
    }
}
