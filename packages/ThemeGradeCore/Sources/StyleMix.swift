import Foundation

/// New looks from two to four saved styles, without sliders (N27).
///
/// The styles sit at the corners of a square and a dot between them sets their weights. The mix is the weighted average
/// of their colour tables, point by point, so it changes smoothly as the dot moves. An empty corner counts as no change.
public enum StyleMix {
    /// Weights for a dot at (x, y) in the unit square, for the corners top-left, top-right, bottom-left and bottom-right.
    public static func weights(x: Double, y: Double) -> [Double] {
        let x = min(1, max(0, x)), y = min(1, max(0, y))
        return [(1 - x) * (1 - y), x * (1 - y), (1 - x) * y, x * y]
    }

    /// The weighted average of the tables; nil is the table that changes nothing. A table whose weight is all of it is
    /// returned exactly.
    public static func mix(_ tables: [CubeLUT?], weights: [Double]) throws -> CubeLUT {
        precondition(tables.count == weights.count)
        let total = weights.reduce(0, +)
        guard total > 0 else { return try identity(size: 33) }
        let shares = weights.map { $0 / total }
        if let whole = shares.firstIndex(where: { abs($0 - 1) < 1e-12 }) {
            return try tables[whole].map { try CubeLUT.make(CubeTable(size: $0.size, vertices: $0.vertices)) } ?? identity(size: 33)
        }
        let size = tables.compactMap { $0?.size }.max() ?? 33
        var out = [Float](repeating: 0, count: size * size * size * 3)
        let last = Float(size - 1)
        for (table, share) in zip(tables, shares) where share > 0 {
            if let table, table.size == size {
                for i in out.indices { out[i] += Float(share) * table.vertices[i] }
                continue
            }
            for b in 0..<size {
                for g in 0..<size {
                    for r in 0..<size {
                        let i = 3 * ((b * size + g) * size + r)
                        let colour: (Double, Double, Double)
                        if let table {
                            colour = table.vertices.withUnsafeBufferPointer {
                                CubeTable.trilinear($0, size: table.size, Float(r) / last, Float(g) / last, Float(b) / last)
                            }
                        } else {
                            colour = (Double(r) / Double(last), Double(g) / Double(last), Double(b) / Double(last))
                        }
                        out[i] += Float(share * colour.0)
                        out[i + 1] += Float(share * colour.1)
                        out[i + 2] += Float(share * colour.2)
                    }
                }
            }
        }
        return try CubeLUT.make(CubeTable(size: size, vertices: out))
    }

    public static func identity(size: Int) throws -> CubeLUT {
        let last = Float(size - 1)
        var vertices: [Float] = []
        vertices.reserveCapacity(size * size * size * 3)
        for b in 0..<size { for g in 0..<size { for r in 0..<size { vertices += [Float(r) / last, Float(g) / last, Float(b) / last] } } }
        return try CubeLUT.make(CubeTable(size: size, vertices: vertices))
    }

    /// The table's points, red fastest, three values each, for checking a mix.
    public static func points(_ table: CubeLUT) -> [Float] { table.vertices }
}
