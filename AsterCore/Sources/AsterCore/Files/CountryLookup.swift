import Foundation
import Synchronization

/// Offline country lookup from coordinates: point-in-polygon against the
/// bundled Natural Earth 1:50m borders. Used by every source whose items
/// have coordinates but no country (folders, Apple Photos).
public final class CountryLookup: Sendable {
    public struct Country: Sendable, Hashable {
        public let code: String
        public let name: String
    }

    /// Points this close to a border (in km) but outside every country, such
    /// as a beach the simplified coastline leaves in the sea, take the
    /// nearest country.
    static let coastToleranceKilometres = 10.0

    private struct Shape: Sendable {
        let country: Country
        let bbox: (minLon: Double, minLat: Double, maxLon: Double, maxLat: Double)
        /// Polygons, each a list of rings of interleaved lon, lat.
        let polygons: [[[Double]]]
    }

    private let shapes: [Shape]

    public static let shared = CountryLookup()

    private init() {
        guard let url = Bundle.module.url(forResource: "countries", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let countries = root["countries"] as? [[String: Any]]
        else {
            shapes = []
            return
        }
        shapes = countries.compactMap { entry in
            guard let name = entry["name"] as? String, let box = entry["bbox"] as? [Double], box.count == 4,
                  let polygons = entry["polygons"] as? [[[Double]]] else { return nil }
            return Shape(country: Country(code: entry["iso"] as? String ?? "", name: name),
                         bbox: (box[0], box[1], box[2], box[3]), polygons: polygons)
        }
    }

    /// Answers by 0.001° cell (about 100 m, the borders' own precision):
    /// photos cluster, so most lookups are repeats.
    private struct Cell: Hashable { let latitude: Int, longitude: Int }
    private let cache = Mutex<[Cell: Country?]>([:])

    /// The country at a coordinate, or `nil` at sea or for invalid input.
    public func country(latitude: Double, longitude: Double) -> Country? {
        guard latitude.isFinite, longitude.isFinite, abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
        let cell = Cell(latitude: Int((latitude * 1000).rounded()), longitude: Int((longitude * 1000).rounded()))
        if let hit = cache.withLock({ $0[cell] }) { return hit }
        let found = lookup(latitude: Double(cell.latitude) / 1000, longitude: Double(cell.longitude) / 1000)
        cache.withLock { $0[cell] = .some(found) }
        return found
    }

    private func lookup(latitude: Double, longitude: Double) -> Country? {
        for shape in shapes where Self.inBox(shape, longitude, latitude, margin: 0) {
            if shape.polygons.contains(where: { Self.contains($0, x: longitude, y: latitude) }) { return shape.country }
        }
        // Near a coast or border but outside every polygon: nearest country within tolerance.
        let margin = Self.coastToleranceKilometres / 111 / max(0.1, cos(latitude * .pi / 180))
        var best: (Country, Double)?
        for shape in shapes where Self.inBox(shape, longitude, latitude, margin: margin) {
            let distance = Self.distanceKilometres(shape, latitude: latitude, longitude: longitude)
            if distance <= Self.coastToleranceKilometres, best == nil || distance < best!.1 { best = (shape.country, distance) }
        }
        return best?.0
    }

    /// Fills `countryCode` and `countryName` from the coordinates when the
    /// item has coordinates and no country yet.
    public func fillCountry(_ item: inout MediaItem) {
        guard item.countryName == nil, item.countryCode == nil,
              let latitude = item.latitude, let longitude = item.longitude,
              let country = country(latitude: latitude, longitude: longitude) else { return }
        item.countryCode = country.code.isEmpty ? nil : country.code
        item.countryName = country.name
    }

    private static func inBox(_ shape: Shape, _ x: Double, _ y: Double, margin: Double) -> Bool {
        x >= shape.bbox.minLon - margin && x <= shape.bbox.maxLon + margin
            && y >= shape.bbox.minLat - margin && y <= shape.bbox.maxLat + margin
    }

    /// Even-odd ray casting over all rings, so holes (enclaves) are outside.
    private static func contains(_ rings: [[Double]], x: Double, y: Double) -> Bool {
        var inside = false
        for ring in rings {
            let count = ring.count / 2
            guard count >= 3 else { continue }
            var j = count - 1
            for i in 0..<count {
                let xi = ring[2 * i], yi = ring[2 * i + 1], xj = ring[2 * j], yj = ring[2 * j + 1]
                if (yi > y) != (yj > y), x < (xj - xi) * (y - yi) / (yj - yi) + xi { inside.toggle() }
                j = i
            }
        }
        return inside
    }

    /// Shortest distance from the point to the shape's edges, in km, on a
    /// local flat projection (fine at a few km).
    private static func distanceKilometres(_ shape: Shape, latitude: Double, longitude: Double) -> Double {
        let kx = 111.32 * cos(latitude * .pi / 180), ky = 110.57
        var best = Double.infinity
        for rings in shape.polygons {
            for ring in rings {
                let count = ring.count / 2
                guard count >= 2 else { continue }
                for i in 0..<count {
                    let j = (i + 1) % count
                    let ax = (ring[2 * i] - longitude) * kx, ay = (ring[2 * i + 1] - latitude) * ky
                    let bx = (ring[2 * j] - longitude) * kx, by = (ring[2 * j + 1] - latitude) * ky
                    let dx = bx - ax, dy = by - ay
                    let lengthSquared = dx * dx + dy * dy
                    let t = lengthSquared > 0 ? max(0, min(1, -(ax * dx + ay * dy) / lengthSquared)) : 0
                    let px = ax + t * dx, py = ay + t * dy
                    best = min(best, (px * px + py * py).squareRoot())
                }
            }
        }
        return best
    }
}
