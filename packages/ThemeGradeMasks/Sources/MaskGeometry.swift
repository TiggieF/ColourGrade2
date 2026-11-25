public enum MaskGeometryError: Error, Equatable, Sendable {
    case invalidDisplayBounds
    case invalidSourceDimensions
    case unknownTransform
    case invalidTransform
}

public struct MaskPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    var isOnSource: Bool {
        (0...1).contains(x) && (0...1).contains(y)
    }
}

public struct MaskViewRect: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    var right: Double { x + width }
    var bottom: Double { y + height }

    var isValid: Bool {
        x.isFinite && y.isFinite && right.isFinite && bottom.isFinite
            && right > x && bottom > y
    }

    func contains(_ point: MaskPoint) -> Bool {
        (x...right).contains(point.x) && (y...bottom).contains(point.y)
    }
}

public struct MaskAffineTransform: Equatable, Sendable {
    public let xx: Double
    public let xy: Double
    public let yx: Double
    public let yy: Double
    public let tx: Double
    public let ty: Double

    public init(xx: Double, xy: Double, yx: Double, yy: Double, tx: Double, ty: Double) {
        self.xx = xx
        self.xy = xy
        self.yx = yx
        self.yy = yy
        self.tx = tx
        self.ty = ty
    }

    fileprivate var isValid: Bool {
        guard [xx, xy, yx, yy, tx, ty].allSatisfy(\.isFinite) else { return false }
        let determinant = xx * yy - xy * yx
        return determinant.isFinite && determinant != 0
    }

    fileprivate func apply(x: Double, y: Double) -> MaskPoint {
        MaskPoint(x: xx * x + xy * y + tx, y: yx * x + yy * y + ty)
    }
}

public struct MaskPreviewMapping: Equatable, Sendable {
    public let displayBounds: MaskViewRect
    /// Maps coordinates relative to the top-left of displayBounds into the oriented source.
    public let viewToSource: MaskAffineTransform
    private let isAspectFit: Bool

    /// The source dimensions already include rotation and mirroring metadata.
    public init(aspectFitIn viewport: MaskViewRect, orientedSourceWidth: Int, orientedSourceHeight: Int) throws {
        guard viewport.isValid else { throw MaskGeometryError.invalidDisplayBounds }
        guard orientedSourceWidth > 0, orientedSourceHeight > 0 else {
            throw MaskGeometryError.invalidSourceDimensions
        }

        let aspect = Double(orientedSourceWidth) / Double(orientedSourceHeight)
        let width = min(viewport.width, viewport.height * aspect)
        let height = min(viewport.height, viewport.width / aspect)
        let bounds = MaskViewRect(x: viewport.x + (viewport.width - width) / 2,
                                  y: viewport.y + (viewport.height - height) / 2,
                                  width: width, height: height)
        guard bounds.isValid else { throw MaskGeometryError.invalidDisplayBounds }

        let transform = MaskAffineTransform(xx: 1 / width, xy: 0, yx: 0, yy: 1 / height, tx: 0, ty: 0)
        guard transform.isValid else { throw MaskGeometryError.invalidTransform }
        displayBounds = bounds
        viewToSource = transform
        isAspectFit = true
    }

    /// The host must declare how its displayed content maps to the oriented source.
    public init(hostBounds: MaskViewRect, declaredViewToSource: MaskAffineTransform?) throws {
        guard let transform = declaredViewToSource else { throw MaskGeometryError.unknownTransform }
        guard hostBounds.isValid else { throw MaskGeometryError.invalidDisplayBounds }
        guard transform.isValid else { throw MaskGeometryError.invalidTransform }
        displayBounds = hostBounds
        viewToSource = transform
        isAspectFit = false
    }

    public func sourcePoint(at viewPoint: MaskPoint) -> MaskPoint? {
        guard displayBounds.contains(viewPoint) else { return nil }
        let source = viewToSource.apply(x: viewPoint.x - displayBounds.x, y: viewPoint.y - displayBounds.y)
        if isAspectFit {
            // The fitted rectangle already rejects letterboxing. Honor its closed edges
            // even when division and floating-point rectangle offsets round differently.
            let x = viewPoint.x == displayBounds.right ? 1 : min(source.x, 1)
            let y = viewPoint.y == displayBounds.bottom ? 1 : min(source.y, 1)
            return MaskPoint(x: x, y: y)
        }
        return source.isOnSource ? source : nil
    }
}
