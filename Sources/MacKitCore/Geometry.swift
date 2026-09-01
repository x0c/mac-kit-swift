/// 与平台矩形无关的二维点，方便在无 AppKit 的环境里测判定逻辑。
public struct KitPoint: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// 与平台矩形无关的轴对齐矩形。原点与轴方向由调用方约定（AppKit 为左下）。
public struct KitRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    public func contains(_ point: KitPoint) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }

    public func insetBy(dx: Double, dy: Double) -> KitRect {
        KitRect(
            x: x + dx,
            y: y + dy,
            width: width - dx * 2,
            height: height - dy * 2
        )
    }
}
