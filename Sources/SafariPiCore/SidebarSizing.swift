import Foundation

public enum SidebarSizing {
    public static func recommendedWidth(screenWidth: CGFloat) -> CGFloat {
        guard screenWidth.isFinite, screenWidth > 0 else { return 420 }
        return min(820, max(420, (screenWidth * 0.185).rounded()))
    }
}
