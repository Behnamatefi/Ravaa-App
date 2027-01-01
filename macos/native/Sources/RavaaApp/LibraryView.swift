// Searchable project grid with a shared filter and sort menu.
import SwiftUI
import AppKit
import RavaaKit

struct LibraryView: View {
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    private var _theme = SwiftUI.Environment(\.theme)
    private var theme: Theme { _theme.wrappedValue }

    private var list: [Project] {
        let chats = app.filteredProjects
        if app.libraryGroupID == nil && !app.libraryQuery.isEmpty { return chats }
        return chats.filter { app.chatMembership[$0.id] == app.libraryGroupID }
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                        if app.libraryGroupID != nil {
                            Button("Library", systemImage: "chevron.backward") { app.libraryGroupID = nil }
                                .labelStyle(.iconOnly).buttonStyle(CarbonIconButtonStyle())
                        }
                        topTitle
                        Spacer(minLength: 8)
                        if let group = app.chatGroups.first(where: { $0.id == app.libraryGroupID }) {
                            Menu { GroupActions(group: group) } label: { Image(systemName: "ellipsis") }
                                .menuStyle(.borderlessButton).fixedSize()
                        } else {
                            Button("New project") { app.showNewGroup = true }
                                .buttonStyle(CarbonButtonStyle(variant: .secondary, compact: true))
                        }
                        CarbonSearchField(placeholder: app.t("common.search"), text: _app.projectedValue.libraryQuery, width: min(240, width * 0.3))
                        sortMenu
                }
                .padding(.horizontal, 20).frame(height: 52)
                Hairline()
                Group {
                    if app.projects.isEmpty && app.chatGroups.isEmpty {
                        emptyLibrary
                    } else if app.libraryGroupID == nil && !app.chatGroups.isEmpty && app.libraryQuery.isEmpty {
                        gridView
                    } else if let id = app.libraryGroupID, !app.projects.contains(where: { app.chatMembership[$0.id] == id }) {
                        EmptyWorkspace(title: "No chats yet", detail: "Drag a chat here or use Move to project.") {
                            Button("Back to Library") { app.libraryGroupID = nil }
                                .buttonStyle(CarbonButtonStyle(variant: .secondary))
                        }.chatDestination(id)
                    } else if list.isEmpty && !app.chatGroups.contains(where: {
                        app.libraryGroupID == nil && $0.name.localizedCaseInsensitiveContains(app.libraryQuery)
                    }) {
                        EmptyWorkspace(title: app.t(app.libraryQuery.isEmpty ? "library.noFiltered" : "library.noResults", ["q": app.libraryQuery]),
                                       detail: app.t("library.noResultsBody")) {
                            Button(app.t("library.clearFilters")) { app.libraryQuery = ""; app.libraryKinds = Set(ProjectKind.allCases) }
                                .buttonStyle(CarbonButtonStyle(variant: .secondary))
                        }
                    } else {
                        gridView
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .background(theme.content)
        .alert(
            app.t("library.deleteTitle", ["name": app.projects.first(where: { $0.id == app.libraryDeleteTarget })?.name ?? ""]),
            isPresented: Binding(get: { app.libraryDeleteTarget != nil }, set: { if !$0 { app.libraryDeleteTarget = nil } })
        ) {
            Button(app.t("common.cancel"), role: .cancel) { app.libraryDeleteTarget = nil }
            Button(app.t("common.delete"), role: .destructive) {
                if let id = app.libraryDeleteTarget { app.deleteProject(id) }
                app.libraryDeleteTarget = nil
            }
        } message: {
            Text(app.t("library.deleteBody"))
        }
    }

    // MARK: Top bar

    private var topTitle: some View {
        Text(app.chatGroups.first { $0.id == app.libraryGroupID }?.name ?? app.t("library.title"))
            .font(app.font(16, .semibold))
            .foregroundStyle(theme.text)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private var emptyLibrary: some View {
        EmptyWorkspace(title: app.t("library.empty"), detail: app.t("library.emptyBody")) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) { emptyActions }
                VStack(spacing: 9) { emptyActions }
            }
        }
    }

    @ViewBuilder private var emptyActions: some View {
        Button { app.go(.live) } label: { HStack(spacing: 6) { CarbonIcon(name: "mic", size: 12); Text(app.t("library.newRecording")) } }.buttonStyle(CarbonButtonStyle(variant: .primary))
        Button { app.newEmptyTranscript() } label: { HStack(spacing: 6) { CarbonIcon(name: "plus", size: 12); Text(app.t("studio.new")) } }.buttonStyle(CarbonButtonStyle(variant: .secondary))
    }

    private var gridView: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 360), spacing: 12, alignment: .top)], spacing: 12) {
                if app.libraryGroupID == nil {
                    ForEach(app.chatGroups.filter { app.libraryQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(app.libraryQuery) }) { group in
                        Button { app.libraryGroupID = group.id; app.libraryQuery = "" } label: {
                            Text(group.name).font(app.font(15, .semibold)).lineLimit(2)
                                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                                .padding(.horizontal, 16).foregroundStyle(theme.text)
                                .background(theme.panel, in: RoundedRectangle(cornerRadius: 11))
                                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(theme.hairlineStrong))
                        }
                        .buttonStyle(.plain).carbonHover(radius: 11).chatDestination(group.id)
                        .contextMenu { GroupActions(group: group) }
                    }
                }
                ForEach(list) { p in ProjectGridCell(project: p) }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var sortMenu: some View {
        let all = Set(ProjectKind.allCases)
        let filtered = app.libraryKinds != all
        return InputMenu(icon: filtered ? "line.3.horizontal.decrease.circle.fill" : "arrow.up.arrow.down",
                         label: app.t("library.filter") + " · " + app.t("library.sortBy"),
                         value: sortTitle(app.librarySort), limit: 150) {
            Toggle(app.t("common.all"), isOn: Binding(
                get: { app.libraryKinds == all },
                set: { app.libraryKinds = $0 ? all : [] }
            ))
            ForEach(ProjectKind.allCases, id: \.self) { kind in
                Toggle(app.t("common.\(kind.rawValue)"), isOn: Binding(
                    get: { app.libraryKinds.contains(kind) },
                    set: { enabled in
                        if enabled { app.libraryKinds.insert(kind) }
                        else { app.libraryKinds.remove(kind) }
                    }
                ))
            }
            Divider()
            Text(app.t("library.sortBy"))
            ForEach(LibrarySort.allCases, id: \.self) { sort in
                Button { app.librarySort = sort } label: {
                    Text(sortTitle(sort) + (app.librarySort == sort ? " ✓" : ""))
                }
            }
        }
    }

    private func sortTitle(_ s: LibrarySort) -> String {
        switch s {
        case .recent: return app.t("library.recentlyModified")
        case .oldest: return app.t("library.oldest")
        case .name: return app.t("library.nameAZ")
        case .longest: return app.t("library.longest")
        }
    }
}

func relativeDate(_ d: Date, _ lang: UILanguage) -> String {
    let cal = Calendar.current
    let tf = DateFormatter()
    tf.locale = Locale(identifier: lang.localeIdentifier)
    tf.dateFormat = "HH:mm"
    let time = tf.string(from: d)
    if cal.isDateInToday(d) { return "\(lang == .fa ? "امروز" : "Today") · \(time)" }
    if cal.isDateInYesterday(d) { return "\(lang == .fa ? "دیروز" : "Yesterday") · \(time)" }
    let df = DateFormatter()
    df.locale = Locale(identifier: lang.localeIdentifier)
    df.dateFormat = lang == .fa ? "d MMM" : "MMM d"
    return "\(df.string(from: d)) · \(time)"
}

private struct ProjectActions: View {
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    let project: Project

    var body: some View {
        Button(app.t("library.openEditor")) { app.openProject(project.id) }
        Button(app.t("common.duplicate")) { app.duplicateProject(project.id) }
        MoveChatMenu(id: project.id)
        LibraryCopyMenu(project: project)
        Divider()
        Button(app.t("library.exportProject") + "…") { app.selectedProjectID = project.id; app.exportSheet = true }
        Button(app.tOr("library.backupExport", "Export backup…", "خروجی پشتیبان…")) { app.selectedProjectID = project.id; app.exportBackupPanel() }
        Button(app.t("library.reveal")) { app.selectedProjectID = project.id; app.revealSelectedProject() }
        Divider()
        Button(app.t("library.deleteShort"), role: .destructive) { app.libraryDeleteTarget = project.id }
    }
}

/// The nine copy profiles in grid cards, sharing the export serializers.
private struct LibraryCopyMenu: View {
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    let project: Project

    var body: some View {
        Menu(app.tOr("copy.menu", "Copy", "رونوشت")) {
            ForEach([TranscriptCopyKind.cleanText, .paragraphs, .continuous], id: \.rawValue) { k in
                Button(app.t(k.titleKey)) { _ = app.copyProjectTranscript(id: project.id, kind: k) }
            }
            Divider()
            Button(app.t(TranscriptCopyKind.timestamps.titleKey)) { _ = app.copyProjectTranscript(id: project.id, kind: .timestamps) }
            Button(app.t(TranscriptCopyKind.speakers.titleKey)) { _ = app.copyProjectTranscript(id: project.id, kind: .speakers) }
                .disabled(!TranscriptClipboard.hasSpeakers(project))
            Divider()
            Button(app.t(TranscriptCopyKind.markdown.titleKey)) { _ = app.copyProjectTranscript(id: project.id, kind: .markdown) }
            Divider()
            ForEach([TranscriptCopyKind.srt, .vtt, .sbv], id: \.rawValue) { k in
                Button(app.t(k.titleKey)) { _ = app.copyProjectTranscript(id: project.id, kind: k) }
            }
        }
    }
}

private struct ProjectGridCell: View {
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    private var _theme = SwiftUI.Environment(\.theme)
    private var theme: Theme { _theme.wrappedValue }
    let project: Project
    private var _hover = SwiftUI.State<Bool>(initialValue: false)
    private var hover: Bool {
        get { _hover.wrappedValue }
        nonmutating set { _hover.wrappedValue = newValue }
    }

    var body: some View {
        let isSel = app.selectedProjectID == project.id
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.control).frame(width: 28, height: 28)
                    CarbonIcon(name: project.kind == .video ? "film" : (project.kind == .recording ? "mic" : "waveform"), size: 12).foregroundStyle(theme.text2)
                }
                Text(app.t("common.\(project.kind.rawValue)")).font(app.font(11.5, .medium)).foregroundStyle(theme.text3)
                Spacer()
                Text(app.num(relativeDate(project.updatedAt, app.settings.uiLanguage))).font(app.font(11)).foregroundStyle(theme.text3).lineLimit(1)
                Menu { ProjectActions(project: project) } label: {
                    CarbonIcon(name: "ellipsis", size: 12).foregroundStyle(theme.text2).frame(width: 20, height: 24)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(app.t("library.rowMenu"))
            }
            Text(project.name).font(app.font(14, .semibold)).foregroundStyle(isSel ? theme.accentText : theme.text).lineLimit(1)
            Text(project.snippet.isEmpty ? app.t("library.noText") : project.snippet)
                .font(app.font(12.5)).foregroundStyle(theme.text2).lineLimit(3).frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
            HStack(spacing: 6) {
                Text(app.num(formatClock(project.duration, hours: project.duration >= 3600))).monospacedDigit()
                Text("·")
                Text("\(app.num(project.wordCount)) \(app.t("common.words"))")
                Spacer(minLength: 4)
                Text(app.languageLabel(project.language, modelId: project.modelId)).lineLimit(1)
            }
            .font(app.font(11.5)).foregroundStyle(theme.text3)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(isSel ? theme.accentSoft : (hover ? theme.panel : theme.raised)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(isSel ? theme.accent.opacity(0.35) : (hover ? theme.hairlineStrong : theme.hairline), lineWidth: 1))
        .onHover { hover = $0 }
        .onTapGesture { app.openProject(project.id) }
        .accessibilityAddTraits(isSel ? .isSelected : [])
        .accessibilityAction { app.openProject(project.id) }
        .contextMenu { ProjectActions(project: project) }
        .draggable(project.id)
    }
}

struct GroupActions: View {
    @EnvironmentObject private var app: AppState
    let group: ChatGroup

    var body: some View {
        Button("Rename project") { app.editGroup(group) }
        Button("Delete project…", role: .destructive) { app.deletingGroup = group }
    }
}

struct MoveChatMenu: View {
    @EnvironmentObject private var app: AppState
    let id: String

    var body: some View {
        if !app.chatGroups.isEmpty {
            Menu("Move to project") {
                ForEach(app.chatGroups) { group in
                    Button(group.name) { app.moveChat(id, to: group.id) }
                        .disabled(app.chatMembership[id] == group.id)
                }
                if app.chatMembership[id] != nil {
                    Divider()
                    Button("Remove from project") { app.moveChat(id, to: nil) }
                }
            }
        }
    }
}

private struct ChatDestination: ViewModifier {
    @EnvironmentObject private var app: AppState
    @State private var targeted = false
    @Environment(\.theme) private var appTheme
    let groupID: String?

    func body(content: Content) -> some View {
        content
            .background(targeted ? appTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(targeted ? appTheme.accent : .clear))
            .dropDestination(for: String.self) { ids, _ in
                guard let id = ids.first else { return false }
                return app.moveChat(id, to: groupID)
            } isTargeted: { targeted = $0 }
    }
}

extension View {
    func chatDestination(_ groupID: String?) -> some View {
        modifier(ChatDestination(groupID: groupID))
    }
}
