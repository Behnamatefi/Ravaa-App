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

    var body: some View {
        let options = app.languageChoices()
        let current = options.first { $0.id == language.wrappedValue }?.label ?? language.wrappedValue.uppercased()
        HStack(spacing: 8) {
            if live {
                MicrophoneChooser(iconOnly: true)
            }
            InputMenu(icon: "globe", label: app.t("settings.spokenLanguage"), value: current, limit: 127, iconOnly: live) {
                Picker(app.t("settings.spokenLanguage"), selection: language) {
                    ForEach(options, id: \.id) { l in Text(l.label).tag(l.id) }
                }
                .pickerStyle(.inline)
            }
            InputMenu(icon: "slider.horizontal.3", label: app.t("live.quality"), value: app.qualityName(quality.wrappedValue), limit: 110, iconOnly: live) {
                Picker(app.t("live.quality"), selection: quality) {
                    ForEach(QualityMode.allCases, id: \.self) { q in Text(app.qualityName(q)).tag(q) }
                }
                .pickerStyle(.inline)
            }
            if live || app.settings.separateSpeakers != false {
                InputMenu(icon: "person.2", label: "Speaker count", value: app.speakerCount == 0 ? "Auto" : String(app.speakerCount), iconOnly: live) {
                    SpeakerCountPicker(count: Binding(get: { app.speakerCount }, set: { app.speakerCount = $0 }))
                        .pickerStyle(.inline)
                }.disabled(app.settings.separateSpeakers == false)
            }
        }
        .disabled(app.modelsInTransition)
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
