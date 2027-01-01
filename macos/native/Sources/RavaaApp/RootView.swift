// Root window: Carbon sidebar, content area, sheets and overlays.
import SwiftUI
import AppKit
import RavaaKit

struct RootView: View {
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    private var _systemScheme = SwiftUI.Environment(\.colorScheme)
    private var systemScheme: ColorScheme { _systemScheme.wrappedValue }

    private var effectiveScheme: ColorScheme {
        switch app.settings.theme {
        case .light: return .light
        case .dark: return .dark
        case .system: return systemScheme
        }
    }

    var body: some View {
        let theme = Theme(scheme: effectiveScheme)
        HStack(spacing: 0) {
            if !app.sidebarCollapsed && !app.focusMode {
                SidebarView()
                    .ignoresSafeArea(.container, edges: .top)
                    .frame(width: app.sidebarWidth)
                    .background(theme.sidebar)
                    .transition(.move(edge: .leading))
                SidebarResizeHandle()
            }
            VStack(spacing: 0) {
                if app.sidebarCollapsed || app.focusMode {
                    SidebarNavigation().frame(width: 224).frame(maxWidth: .infinity, alignment: .leading)
                }
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .toolbar(.hidden, for: .windowToolbar)
        .font(app.font(13))
        .environment(\.locale, Locale(identifier: "en"))
        .background(theme.content)
        .tint(theme.accent)
        .environment(\.theme, theme)
        .environment(\.colorScheme, effectiveScheme)
        .environmentObject(app)
        .environment(\.layoutDirection, app.isRTL ? .rightToLeft : .leftToRight)
        .environment(\.carbonTheme, theme)
        .preferredColorScheme(app.settings.theme == .system ? nil : (app.settings.theme == .dark ? .dark : .light))
        .overlay(alignment: .top) {
            if let toast = app.toast {
                ToastView(message: toast.text)
                    .padding(.top, 54)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(toast.id)
                    .allowsHitTesting(false)
            }
        }
        .animation(app.reduceMotion ? nil : .easeOut(duration: 0.18), value: app.toast)
        .disabled(app.showSettings || app.showSearch)
        .overlay {
            if app.showSettings || app.showSearch {
                ZStack {
                    Color.black.opacity(0.35).contentShape(Rectangle())
                        .onTapGesture {
                            app.showSettings = false
                            app.showSearch = false
                        }
                    if app.showSettings {
                        SettingsView().frame(width: 820, height: 620)
                            .clipShape(RoundedRectangle(cornerRadius: 20))
                            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(theme.hairlineStrong))
                            .shadow(color: .black.opacity(0.22), radius: 24, y: 8)
                    } else {
                        ProjectSearch(scope: app.screen == .studio ? app.selectedProject : nil)
                            .shadow(color: .black.opacity(0.22), radius: 24, y: 8)
                    }
                }
                .environmentObject(app).environment(\.theme, theme).tint(theme.accent)
                .onExitCommand {
                    app.showSettings = false
                    app.showSearch = false
                }
            }
        }
        .sheet(isPresented: _app.projectedValue.showRecovery) {
            RecoverySheet()
                .environmentObject(app)
                .environment(\.theme, theme)
                .environment(\.layoutDirection, app.isRTL ? .rightToLeft : .leftToRight)
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: _app.projectedValue.showAbout) {
            AboutSheet().environmentObject(app).environment(\.theme, theme).environment(\.layoutDirection, app.isRTL ? .rightToLeft : .leftToRight)
        }
        .sheet(isPresented: Binding(get: { app.showLicences && !app.showSettings }, set: { app.showLicences = $0 })) {
            LicencesSheet().environmentObject(app).environment(\.theme, theme).environment(\.layoutDirection, app.isRTL ? .rightToLeft : .leftToRight)
        }
        .sheet(isPresented: _app.projectedValue.exportSheet) {
            ExportSheet().environmentObject(app).environment(\.theme, theme).environment(\.layoutDirection, app.isRTL ? .rightToLeft : .leftToRight)
        }
        .alert(app.editingGroup == nil ? "New project" : "Rename project", isPresented: _app.projectedValue.showNewGroup) {
            TextField("Project name", text: _app.projectedValue.newGroupName)
            Button("Cancel", role: .cancel) { app.newGroupName = ""; app.editingGroup = nil }
            Button(app.editingGroup == nil ? "Create" : "Save") { app.createChatGroup() }
                .disabled(app.newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert("Delete project?", isPresented: Binding(get: { app.deletingGroup != nil },
            set: { if !$0 { app.deletingGroup = nil } }), presenting: app.deletingGroup) { group in
            Button("Delete project only") { app.deleteGroup(group, includingChats: false) }
            Button("Delete project and chats", role: .destructive) { app.deleteGroup(group, includingChats: true) }
            Button("Cancel", role: .cancel) {}
        } message: { group in
            Text("Keep the chats in Chats, or permanently delete them and their unshared local media copies. Original files are kept.")
        }
        .alert(app.tOr("common.errorTitle", "Something went wrong", "مشکلی پیش آمد"), isPresented: Binding(get: { app.errorMessage != nil }, set: { if !$0 { app.errorMessage = nil } })) {
            Button(app.t("common.done")) { app.errorMessage = nil }
            if let e = app.errorMessage {
                Button(app.t("common.copy")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(e, forType: .string); app.errorMessage = nil }
            }
        } message: {
            Text(app.errorMessage ?? "")
        }
        .confirmationDialog(app.t(app.pendingTakeAction == .discard ? "live.confirmDiscard" : "live.confirmNew"),
            isPresented: Binding(get: { app.pendingTakeAction != nil }, set: { if !$0 { app.pendingTakeAction = nil } }),
            titleVisibility: .visible, presenting: app.pendingTakeAction
        ) { action in
            if action != .discard {
                Button(app.t("live.save")) { Task { await app.resolveTakeAction(action, save: true) } }
            }
            Button(app.t("live.discard"), role: .destructive) {
                Task { await app.resolveTakeAction(action, save: false) }
            }
            Button(app.t("common.cancel"), role: .cancel) {}
        } message: { action in
            Text(app.t(action == .discard ? "live.confirmDiscardBody" : "live.confirmNewBody"))
        }
        .onExitCommand {
            if app.focusMode { app.focusMode = false }
            else if app.findOpen { app.findOpen = false }
        }

    }

    @ViewBuilder private var content: some View {
        switch app.screen {
        case .live: LiveView()
        case .media: MediaView()
        case .studio: StudioView()
        case .library: LibraryView()
        case .models, .settings: SettingsView()
        }
    }
}

// Separate environment key so sheets and popovers keep the Carbon theme.
private struct CarbonThemeKey: EnvironmentKey {
    static let defaultValue = Theme(scheme: .light)
}
extension EnvironmentValues {
    var carbonTheme: Theme { get { self[CarbonThemeKey.self] } set { self[CarbonThemeKey.self] = newValue } }
}

// MARK: - Sidebar

private struct SidebarNavigation: View {
    @EnvironmentObject private var app: AppState
    var body: some View {
        HStack(spacing: 6) {
            Button(app.sidebarCollapsed || app.focusMode ? "Show Sidebar" : "Hide Sidebar", systemImage: "sidebar.left") {
                if app.focusMode {
                    app.focusMode = false
                    if !app.sidebarCollapsed { return }
                }
                app.toggleSidebar()
            }
            Spacer(minLength: 0)
            Button("Back", systemImage: "chevron.left") { app.navigate(back: true) }
                .disabled(app.backHistory.isEmpty)
            Button("Forward", systemImage: "chevron.right") { app.navigate(back: false) }
                .disabled(app.forwardHistory.isEmpty)
        }
        .labelStyle(.iconOnly).buttonStyle(CarbonIconButtonStyle(size: 26))
        .padding(.leading, 78).padding(.trailing, 10).frame(height: 44)
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct SidebarView: View {
    @State private var editingID: String?
    @State private var draft = ""
    @FocusState private var editingTitle: Bool

    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    private var _theme = SwiftUI.Environment(\.theme)
    private var theme: Theme { _theme.wrappedValue }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarNavigation()
            HStack(spacing: 12) {
                Label { Text("Ravaa").foregroundStyle(theme.text).fixedSize() } icon: { Image(systemName: "waveform").foregroundStyle(theme.accent) }
                    .labelStyle(.titleAndIcon)
                    .font(app.font(17, .bold))
                Spacer()
                Button("Unread first", systemImage: "line.3.horizontal.decrease") { app.unreadFirst.toggle() }
                    .foregroundStyle(app.unreadFirst ? theme.accentText : theme.text2)
                    .help("Unread first").accessibilityAddTraits(app.unreadFirst ? .isSelected : [])
                Button("Search", systemImage: "magnifyingglass") { app.showSearch = true }
                    .foregroundStyle(theme.text2).help("Search ⌘K")
            }.labelStyle(.iconOnly).buttonStyle(.plain).font(.system(size: 16))
                .padding(.horizontal, 14).padding(.bottom, 22)
            SidebarRow(screen: .live, collapsed: false, badge: 0)
            SidebarRow(screen: .library, collapsed: false, badge: 0)
            Hairline().padding(.vertical, 12)
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 2) {
                    ForEach(app.jobs.reversed().filter { $0.status != .done }) { job in
                        historyRow(job.customTitle ?? job.name, id: job.id.uuidString, selected: app.screen == .media && app.selectedJobID == job.id) {
                            app.showJob(job.id)
                        } indicator: {
                            if job.status.isActive || job.status == .queued {
                                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: app.reduceMotion)) { tick in
                                    Circle().trim(from: 0, to: 0.78)
                                        .stroke(theme.accent, style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                                        .rotationEffect(.degrees(tick.date.timeIntervalSinceReferenceDate * 360))
                                }.frame(width: 14, height: 14).accessibilityLabel(app.t(job.status.key))
                            } else {
                                Image(systemName: job.status == .choosing ? "waveform" : "exclamationmark.circle")
                                    .foregroundStyle(theme.text2)
                            }
                        }
                    }
                    HStack {
                        Text("Projects").font(app.font(12, .semibold)).foregroundStyle(theme.text2)
                        Spacer()
                        if app.screen != .library || app.libraryGroupID == nil {
                            Button("New project", systemImage: "plus") { app.showNewGroup = true }
                            .labelStyle(.iconOnly).buttonStyle(CarbonIconButtonStyle(size: 24)).help("New project")
                        }
                    }.padding(.horizontal, 18)
                    let chats = Dictionary(grouping: app.sidebarProjects) { app.chatMembership[$0.id] }
                    ForEach(app.chatGroups) { group in
                        let collapsed = app.collapsedGroups.contains(group.id)
                        Button {
                            if collapsed { app.collapsedGroups.remove(group.id) }
                            else { app.collapsedGroups.insert(group.id) }
                        } label: {
                            HStack {
                                Image(systemName: collapsed ? "chevron.right" : "chevron.down").font(.system(size: 10))
                                Text(group.name).font(app.font(13.5, .medium)).lineLimit(1)
                                Spacer()
                            }.padding(.horizontal, 14).frame(height: 34).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).carbonHover()
                        .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
                        .contextMenu { GroupActions(group: group) }
                        .chatDestination(group.id).padding(.horizontal, 10)
                        if !collapsed {
                            ForEach(chats[group.id] ?? []) { project in
                                chatRow(project).padding(.leading, 14)
                            }
                        }
                    }
                    if !app.chatGroups.isEmpty {
                        Text("Chats").font(app.font(12, .semibold)).foregroundStyle(theme.text2)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.top, 12)
                            .chatDestination(nil)
                    }
                    ForEach(chats[nil] ?? []) { project in
                        chatRow(project)
                    }
                }
            }
            Spacer(minLength: 0)
            footer
            SidebarRow(screen: .settings, collapsed: false, badge: 0).padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(app.reduceMotion ? nil : .easeInOut(duration: 0.18), value: app.sidebarCollapsed)
        .accessibilityElement(children: .contain)
    }

    private func chatRow(_ project: Project) -> some View {
        historyRow(project.name, id: project.id, selected: app.screen == .studio && app.selectedProjectID == project.id) {
            app.openProject(project.id)
        } indicator: {
            if app.unreadProjects.contains(project.id) {
                Circle().fill(theme.accent).frame(width: 10, height: 10).accessibilityLabel("Unread")
            }
        }
        .draggable(project.id)
    }

    private func historyRow<Indicator: View>(_ name: String, id: String, selected: Bool, action: @escaping () -> Void,
                                            @ViewBuilder indicator: () -> Indicator) -> some View {
        let rename = {
            draft = name
            editingID = id
        }
        return HStack {
            if editingID == id {
                TextField("Name", text: $draft)
                    .textFieldStyle(.plain)
                    .focused($editingTitle)
                    .onAppear { editingTitle = true }
                    .onSubmit { finishRename() }
                    .onExitCommand { editingID = nil }
                    .onChange(of: editingTitle) { _, focused in
                        if !focused && editingID == id { finishRename() }
                    }
                    .padding(.horizontal, 6).frame(height: 26)
                    .background(theme.content, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(theme.accent))
            } else {
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 6)
            }
            indicator()
        }
        .font(app.font(13.5, .medium))
        .padding(.horizontal, 14).frame(height: 34)
        .foregroundStyle(selected && editingID != id ? theme.accentText : theme.text)
        .background(selected ? theme.accentSoft : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if editingID != id { rename() } }
        .onTapGesture {
            if editingID != id { action() }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
        .accessibilityAction(named: Text("Rename"), rename)
        .contextMenu {
            if editingID != id { Button("Rename", action: rename) }
            if app.projects.contains(where: { $0.id == id }) { MoveChatMenu(id: id) }
        }
        .carbonHover().padding(.horizontal, 10).help(name)
    }

    private func finishRename() {
        guard let id = editingID else { return }
        editingID = nil
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { app.renameHistoryItem(id, title: title) }
    }

    private var footer: some View {
        let collapsed = app.sidebarCollapsed
        return VStack(spacing: 8) {
            if app.screen != .live && (app.liveStatus == .listening || app.liveStatus == .paused) {
                Button { app.go(.live) } label: {
                    HStack(spacing: 8) {
                        CarbonIcon(name: app.liveStatus == .paused ? "pause.fill" : "record.circle", size: 14)
                            .foregroundStyle(app.liveStatus == .paused ? theme.amber : theme.record)
                        if !collapsed {
                            Text(app.t(app.liveStatus.key)).font(app.font(12, .medium)).lineLimit(1)
                            Spacer(minLength: 2)
                            RecordingTime(app.liveClock).font(app.font(12)).monospacedDigit()
                        }
                    }
                    .foregroundStyle(theme.text)
                    .padding(9).background(theme.raised, in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(app.t(app.liveStatus.key))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 10)
    }
}

/// 6 pt draggable divider between the sidebar and the content. Double-click restores the default width;
/// width is persisted in the UI state so it survives relaunch. Keyboard users adjust it via VoiceOver
/// (accessibility increment/decrement).
struct SidebarResizeHandle: View {
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    private var _theme = SwiftUI.Environment(\.theme)
    private var theme: Theme { _theme.wrappedValue }
    private var _dragStart = SwiftUI.State<CGFloat?>(initialValue: nil)
    private var _hover = SwiftUI.State<Bool>(initialValue: false)
    private var hover: Bool {
        get { _hover.wrappedValue }
        nonmutating set { _hover.wrappedValue = newValue }
    }

    var body: some View {
        ZStack {
            theme.sidebar
            Rectangle().fill(theme.hairline).frame(width: 1).frame(maxWidth: .infinity, alignment: .trailing)
            Rectangle().fill(theme.accent.opacity(hover ? 0.55 : 0)).frame(width: 2)
        }
        .frame(width: 6)
        .ignoresSafeArea(edges: .top)
        .contentShape(Rectangle())
        .onHover { inside in
            hover = inside
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if _dragStart.wrappedValue == nil { _dragStart.wrappedValue = app.sidebarWidth }
                    let dx = app.isRTL ? -value.translation.width : value.translation.width
                    app.setSidebarWidth((_dragStart.wrappedValue ?? app.sidebarWidth) + dx)
                }
                .onEnded { _ in
                    _dragStart.wrappedValue = nil
                    app.setSidebarWidth(app.sidebarWidth, persist: true)
                }
        )
        .onTapGesture(count: 2) { app.setSidebarWidth(260, persist: true) }
        .accessibilityElement()
        .accessibilityLabel(app.tOr("nav.resize", "Resize sidebar", "تغییر اندازهٔ نوار کناری"))
        .accessibilityValue(app.num(Int(app.sidebarWidth)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: app.setSidebarWidth(app.sidebarWidth + 12, persist: true)
            case .decrement: app.setSidebarWidth(app.sidebarWidth - 12, persist: true)
            @unknown default: break
            }
        }
        .onDisappear { if hover { NSCursor.pop() } }
    }
}

struct SidebarRow: View {
    let screen: Screen
    let collapsed: Bool
    let badge: Int
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    private var _theme = SwiftUI.Environment(\.theme)
    private var theme: Theme { _theme.wrappedValue }
    private var _hovering = SwiftUI.State<Bool>(initialValue: false)
    private var hovering: Bool {
        get { _hovering.wrappedValue }
        nonmutating set { _hovering.wrappedValue = newValue }
    }

    var body: some View {
        let selected = screen == .settings ? app.showSettings : app.screen == screen && !app.showSettings
        Button { app.go(screen) } label: {
            HStack(spacing: collapsed ? 0 : 9) {
                if collapsed {
                    Spacer(minLength: 0)
                    CarbonIcon(name: screen.icon, size: 15, weight: selected ? .semibold : .regular)
                        .foregroundStyle(selected ? theme.accentText : theme.text2)
                    Spacer(minLength: 0)
                } else {
                    CarbonIcon(name: screen.icon, size: 14.5, weight: selected ? .semibold : .regular)
                        .foregroundStyle(selected ? theme.accentText : theme.text2)
                    Text(screen == .live ? "Transcribe" : app.t(screen.navKey))
                        .font(app.font(13.5, selected ? .semibold : .regular))
                        .foregroundStyle(selected ? theme.accentText : theme.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if badge > 0 {
                        Text(app.num(badge))
                            .font(app.font(11.5, selected ? .semibold : .regular))
                            .foregroundStyle(selected ? theme.accentText : theme.text2)
                            .monospacedDigit()
                    }
                }
            }
            .padding(.horizontal, collapsed ? 8 : 11)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? theme.accentSoft : (hovering ? theme.hover : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .padding(.horizontal, 9)
        .padding(.vertical, 1)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(collapsed ? app.t(screen.navKey) : "")
        .accessibilityLabel(screen == .live ? "Transcribe" : app.t(screen.navKey))
        .onHover { hovering = $0 }
    }
}

// MARK: - Screen top bar

struct ScreenTopBar<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var badge: String? = nil
    @ViewBuilder var trailing: () -> Trailing
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    private var _theme = SwiftUI.Environment(\.theme)
    private var theme: Theme { _theme.wrappedValue }

    var body: some View {
        HStack(spacing: 10) {
            if app.focusMode {
                Button { app.focusMode = false } label: { CarbonIcon(name: "chevron.backward", size: 13) }
                    .buttonStyle(CarbonIconButtonStyle())
                    .help(app.t("studio.exitFocus"))
            }
            Text(title)
                .font(app.font(16, .semibold))
                .foregroundStyle(theme.text)
                .lineLimit(1)
            if let b = badge {
                Pill(text: b, tint: theme.green)
            }
            if let s = subtitle {
                Text(s).font(app.font(12)).foregroundStyle(theme.text3).lineLimit(1)
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 20)
        .frame(height: 52)
        .background(theme.content)
        .overlay(alignment: .bottom) { Hairline() }
    }
}

// MARK: - Branding

enum BrandImage {
    static func appIcon(dark: Bool) -> NSImage? {
        let name = dark ? "Ravaa-Dark" : "Ravaa-Light"
        guard let url = Bundle.main.url(forResource: name, withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }
}

struct AppLogo: View {
    var size: CGFloat = 28
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if let img = BrandImage.appIcon(dark: scheme == .dark) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityLabel("Ravaa")
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: "5B90F5"), Color(hex: "2657C8")], startPoint: .top, endPoint: .bottom))
                Image(systemName: "waveform").font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: size, height: size)
        }
    }
}

struct StudioSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) var opaque
    @Environment(\.colorSchemeContrast) var contrast
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        if opaque || contrast == .increased {
            content.background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay(shape.stroke(Color.primary))
        } else if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}

private struct ProjectSearch: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.theme) private var theme
    @State var scope: Project?
    @State private var query = ""
    @FocusState private var focused: Bool

    private var results: [(project: Project, match: Segment?, resultID: String)] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scope {
            guard !term.isEmpty else { return [] }
            return scope.segments.compactMap { row in
                guard row.text.localizedCaseInsensitiveContains(term) || row.originalText.localizedCaseInsensitiveContains(term) ||
                    row.speaker?.localizedCaseInsensitiveContains(term) == true else { return nil }
                return (scope, row, row.id)
            }
        }
        return app.projects.compactMap { project in
            if term.isEmpty || project.name.localizedCaseInsensitiveContains(term) ||
                project.sourceName.localizedCaseInsensitiveContains(term) ||
                (project.mediaPath as NSString?)?.lastPathComponent.localizedCaseInsensitiveContains(term) == true {
                return (project, nil, project.id)
            }
            guard let match = project.segments.first(where: {
                $0.text.localizedCaseInsensitiveContains(term) || $0.originalText.localizedCaseInsensitiveContains(term) ||
                $0.speaker?.localizedCaseInsensitiveContains(term) == true
            }) else { return nil }
            return (project, match, project.id)
        }
    }

    var body: some View {
        let matches = results
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass")
                if let scope {
                    Button {
                        self.scope = nil
                        focused = true
                    } label: {
                        HStack(spacing: 5) {
                            Text("Search in " + scope.name).lineLimit(1).truncationMode(.middle)
                            Image(systemName: "xmark").font(.caption)
                        }
                        .font(app.font(13, .medium)).foregroundStyle(theme.accentText)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain).frame(maxWidth: 240)
                    .help("Search all projects").accessibilityLabel("Remove file filter")
                }
                TextField(scope == nil ? "Search transcripts, speakers, projects and files" : "Search text or speakers", text: $query)
                    .textFieldStyle(.plain).focused($focused)
                    .onSubmit { if let first = matches.first { open(first) } }
                Button("Close", systemImage: "xmark") { app.showSearch = false }
                    .labelStyle(.iconOnly).buttonStyle(.plain).keyboardShortcut(.cancelAction)
            }.padding(20).font(app.font(16))
            Hairline()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if matches.isEmpty && !query.isEmpty { Text("No results").foregroundStyle(theme.text2).padding() }
                    ForEach(matches, id: \.resultID) { item in
                        Button { open(item) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.project.name).font(app.font(14, .medium))
                                Text(item.match.map { [$0.speaker, $0.text].compactMap { $0 }.joined(separator: " · ") } ?? item.project.sourceName)
                                    .lineLimit(2).foregroundStyle(theme.text2).font(app.font(12))
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(10).contentShape(Rectangle())
                        }.buttonStyle(.plain).carbonHover()
                    }
                }.padding(10)
            }
        }.frame(width: 620, height: 440).foregroundStyle(theme.text)
            .background(theme.panel.opacity(0.82), in: RoundedRectangle(cornerRadius: 22))
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(theme.hairlineStrong))
            .onAppear { focused = true }
    }

    private func open(_ item: (project: Project, match: Segment?, resultID: String)) {
        app.showSearch = false
        if app.screen != .studio || app.selectedProjectID != item.project.id { app.openProject(item.project.id) }
        if let match = item.match {
            app.studioTab = .transcript
            app.selectSegment(match.id, toggle: false)
        }
    }
}
