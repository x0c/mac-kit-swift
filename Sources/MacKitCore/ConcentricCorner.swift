/// 嵌套圆角的同心公式：内圆角 = 外圆角 − 间距。数值由调用方注入，本单元不带默认视觉 token。
public enum ConcentricCorner {
    public static func innerRadius(outer: Double, inset: Double) -> Double {
        max(0, outer - inset)
    }

    public static func outerRadius(inner: Double, inset: Double) -> Double {
        inner + inset
    }

    /// 圆角实体命中：尖角在弧外，与系统窗口一致。`cornerTipsAreClickable` 为 false。
    public static func isInsideRoundedSolid(
        _ point: KitPoint,
        in bounds: KitRect,
        radius: Double
    ) -> Bool {
        guard bounds.insetBy(dx: -1, dy: -1).contains(point) else { return false }
        let west = point.x < bounds.minX + radius
        let east = point.x > bounds.maxX - radius
        let south = point.y < bounds.minY + radius
        let north = point.y > bounds.maxY - radius
        let center: KitPoint
        if west, south {
            center = KitPoint(x: bounds.minX + radius, y: bounds.minY + radius)
        } else if east, south {
            center = KitPoint(x: bounds.maxX - radius, y: bounds.minY + radius)
        } else if west, north {
            center = KitPoint(x: bounds.minX + radius, y: bounds.maxY - radius)
        } else if east, north {
            center = KitPoint(x: bounds.maxX - radius, y: bounds.maxY - radius)
        } else {
            return true
        }
        let dx = point.x - center.x
        let dy = point.y - center.y
        let insetRadius = max(0, radius - 1)
        return dx * dx + dy * dy <= insetRadius * insetRadius
    }
}
