// Shared layout breakpoints for the SwiftUI views and CLI self-tests.
import Foundation
import CoreGraphics

public enum StudioLayout {
    public static let studioInspectorMinWidth: CGFloat = 900
    public static let modelsInspectorMinWidth: CGFloat = 680
    public static let sidebarMinWidth: CGFloat = 180
    public static let sidebarMaxWidth: CGFloat = 320
    public static let sidebarDefaultWidth: CGFloat = 212
    public static let sidebarCollapsedWidth: CGFloat = 60

    public static func clampedSidebarWidth(_ width: CGFloat) -> CGFloat {
        guard width.isFinite else { return sidebarDefaultWidth }
        return min(sidebarMaxWidth, max(sidebarMinWidth, width.rounded()))
    }

    /// Content width available to a screen for a given window width and sidebar state.
    public static func contentWidth(windowWidth: CGFloat, sidebarWidth: CGFloat, collapsed: Bool) -> CGFloat {
        let sidebar = collapsed ? sidebarCollapsedWidth : clampedSidebarWidth(sidebarWidth)
        return max(0, windowWidth - sidebar - (collapsed ? 0 : 6))
    }
}
