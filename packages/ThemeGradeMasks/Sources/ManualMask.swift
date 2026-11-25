public enum ManualMaskShape: Equatable, Sendable {
    case box(from: MaskPoint, to: MaskPoint)
    /// A circular brush with radius in fractions of the raster's shorter side.
    case brush(points: [MaskPoint], radius: Double)
    /// A closed polygon using the even-odd fill rule.
    case polygon(vertices: [MaskPoint])

    fileprivate var elementCount: Int {
        switch self {
        case .box: 1
        case let .brush(points, _): max(1, points.count)
        case let .polygon(vertices): max(1, vertices.count)
        }
    }
}

public enum ManualMaskOperation: Equatable, Sendable {
    case add
    case subtract
}

public struct ManualMaskEdit: Equatable, Sendable {
    public let operation: ManualMaskOperation
    public let shape: ManualMaskShape

    public init(operation: ManualMaskOperation, shape: ManualMaskShape) {
        self.operation = operation
        self.shape = shape
    }

    fileprivate var value: UInt16 {
        operation == .add ? .max : 0
    }
}

/// An ordered set of manual corrections for a single source presentation sample.
public struct ManualMaskAnchor: Equatable, Sendable {
    public let sampleIndex: Int
    public let edits: [ManualMaskEdit]

    public init(sampleIndex: Int, edits: [ManualMaskEdit]) throws {
        guard sampleIndex >= 0 else { throw MaskRasterError.invalidSampleIndex }
        var remainingElements = 4096
        for edit in edits {
            let count = edit.shape.elementCount
            guard count <= remainingElements else { throw MaskRasterError.resourceLimit }
            remainingElements -= count
        }
        self.sampleIndex = sampleIndex
        self.edits = edits
    }

    /// Applies the edits at mask texel centers, then feathers the completed plane once.
    public func rasterize(size: MaskRasterSize, featherRadius: Double = 0) throws -> MaskPlane {
        guard (0...32).contains(featherRadius) else { throw MaskRasterError.invalidFeatherRadius }
        var painter = MaskPainter(size: size)
        for edit in edits {
            switch edit.shape {
            case let .box(from, to):
                guard from.isOnSource, to.isOnSource, from.x != to.x, from.y != to.y else {
                    throw MaskRasterError.invalidShape
                }
                let bounds = MaskBounds(from, to)
                try painter.paint(in: bounds, value: edit.value, contains: bounds.contains)
            case let .brush(points, radius):
                guard let first = points.first, points.allSatisfy(\.isOnSource),
                      radius > 0, radius <= 1 else {
                    throw MaskRasterError.invalidShape
                }
                let radiusPixels = radius * Double(min(size.width, size.height))
                if points.count == 1 {
                    try painter.paintStroke(from: first, to: first, radiusPixels: radiusPixels, value: edit.value)
                }
                var previous = first
                for point in points.dropFirst() {
                    try painter.paintStroke(from: previous, to: point, radiusPixels: radiusPixels, value: edit.value)
                    previous = point
                }
            case let .polygon(vertices):
                guard vertices.count >= 3, vertices.allSatisfy(\.isOnSource),
                      let first = vertices.first, let second = vertices.first(where: { $0 != first }),
                      vertices.contains(where: { Self.crossProduct(from: first, to: second, point: $0) != 0 }) else {
                    throw MaskRasterError.invalidShape
                }
                try painter.paint(in: MaskBounds(vertices: vertices, first: first), value: edit.value,
                                  checksPerTexel: vertices.count + 1) { point in
                    Self.polygonContains(point, vertices: vertices)
                }
            }
        }
        let samples = MaskFeather.apply(to: painter.samples, size: size, radius: featherRadius)
        return try MaskPlane(size: size, samples: samples)
    }

    private static func crossProduct(from start: MaskPoint, to end: MaskPoint, point: MaskPoint) -> Double {
        (end.x - start.x) * (point.y - start.y) - (end.y - start.y) * (point.x - start.x)
    }

    private static func polygonContains(_ point: MaskPoint, vertices: [MaskPoint]) -> Bool {
        var inside = false
        var start = vertices[vertices.count - 1]
        for end in vertices {
            let cross = crossProduct(from: start, to: end, point: point)
            if cross == 0, MaskBounds(start, end).contains(point) { return true }
            if (start.y > point.y) != (end.y > point.y) {
                let crossesToTheRight = end.y > start.y ? cross > 0 : cross < 0
                if crossesToTheRight { inside.toggle() }
            }
            start = end
        }
        return inside
    }
}

private struct MaskBounds {
    let minX: Double
    let minY: Double
    let maxX: Double
    let maxY: Double

    init(_ first: MaskPoint, _ second: MaskPoint) {
        minX = min(first.x, second.x)
        minY = min(first.y, second.y)
        maxX = max(first.x, second.x)
        maxY = max(first.y, second.y)
    }

    init(vertices: [MaskPoint], first: MaskPoint) {
        var left = first.x
        var top = first.y
        var right = first.x
        var bottom = first.y
        for vertex in vertices.dropFirst() {
            left = min(left, vertex.x)
            top = min(top, vertex.y)
            right = max(right, vertex.x)
            bottom = max(bottom, vertex.y)
        }
        self.init(MaskPoint(x: left, y: top), MaskPoint(x: right, y: bottom))
    }

    func contains(_ point: MaskPoint) -> Bool {
        (minX...maxX).contains(point.x) && (minY...maxY).contains(point.y)
    }
}

private struct MaskPainter {
    let size: MaskRasterSize
    var samples: [UInt16]
    // Charge each candidate texel and edge/segment check. The raster size
    // bounds allocation independently from how much geometry the user draws.
    private var remainingChecks = 64 * 1024 * 1024

    init(size: MaskRasterSize) {
        self.size = size
        samples = Array(repeating: 0, count: size.count)
    }

    mutating func paintStroke(from start: MaskPoint, to end: MaskPoint, radiusPixels: Double,
                              value: UInt16) throws {
        let width = Double(size.width)
        let height = Double(size.height)
        let radiusX = radiusPixels / width
        let radiusY = radiusPixels / height
        let lower = MaskPoint(x: min(start.x, end.x) - radiusX, y: min(start.y, end.y) - radiusY)
        let upper = MaskPoint(x: max(start.x, end.x) + radiusX, y: max(start.y, end.y) + radiusY)
        let dx = (end.x - start.x) * width
        let dy = (end.y - start.y) * height
        let lengthSquared = dx * dx + dy * dy
        let radiusSquared = radiusPixels * radiusPixels

        try paint(in: MaskBounds(lower, upper), value: value) { point in
            let px = (point.x - start.x) * width
            let py = (point.y - start.y) * height
            let fraction = lengthSquared == 0 ? 0 : min(max((px * dx + py * dy) / lengthSquared, 0), 1)
            let x = px - fraction * dx
            let y = py - fraction * dy
            return x * x + y * y <= radiusSquared
        }
    }

    mutating func paint(in bounds: MaskBounds, value: UInt16, checksPerTexel: Int = 1,
                        contains: (MaskPoint) -> Bool) throws {
        let width = Double(size.width)
        let height = Double(size.height)
        // Visit a conservative range before exact geometry membership at texel centers.
        let firstX = Int(max(0, bounds.minX * width).rounded(.down))
        let lastX = Int(min(width - 1, bounds.maxX * width).rounded(.up))
        let firstY = Int(max(0, bounds.minY * height).rounded(.down))
        let lastY = Int(min(height - 1, bounds.maxY * height).rounded(.up))
        guard firstX <= lastX, firstY <= lastY else { return }

        let candidateCount = (lastX - firstX + 1) * (lastY - firstY + 1)
        guard checksPerTexel <= remainingChecks / candidateCount else { throw MaskRasterError.resourceLimit }
        remainingChecks -= checksPerTexel * candidateCount

        for y in firstY...lastY {
            let normalizedY = (Double(y) + 0.5) / height
            for x in firstX...lastX {
                let point = MaskPoint(x: (Double(x) + 0.5) / width, y: normalizedY)
                if contains(point) {
                    samples[y * size.width + x] = value
                }
            }
        }
    }
}
