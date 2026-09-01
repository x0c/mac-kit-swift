/// 形态 1（唤出工具）的点外面关判定：点落在仍应保留的矩形上则不关。
///
/// 保留矩形通常包括：面板自身、系统预览窗、本应用菜单栏图标。
public enum PanelDismissPolicy {
    public static func shouldHide(click: KitPoint, keptFrames: [KitRect]) -> Bool {
        !keptFrames.contains { $0.contains(click) }
    }
}
