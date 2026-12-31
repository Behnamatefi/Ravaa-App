import SwiftUI

struct EmptyWorkspace<Actions: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var actions: () -> Actions
    private var _theme = SwiftUI.Environment(\.theme)
    private var theme: Theme { _theme.wrappedValue }
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                Text(title)
                    .font(app.font(20, .semibold)).foregroundStyle(theme.text)
                    .lineLimit(2).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                if !detail.isEmpty {
                    Text(detail).font(app.font(14)).foregroundStyle(theme.text2)
                        .lineSpacing(3).frame(maxWidth: 400).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                }
                actions().padding(.top, 20)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.bottom, min(42, geo.size.height * 0.05))
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}
