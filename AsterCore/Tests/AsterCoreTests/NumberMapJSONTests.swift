import Foundation
import Testing
@testable import AsterCore

struct NumberMapJSONTests {
    private func parsed(_ json: String) throws -> [String: Double] {
        try JSONDecoder().decode([String: Double].self, from: Data(json.utf8))
    }

    @Test func writesCompactSortedJSON() {
        #expect(NumberMapJSON.string([:]) == "{}")
        #expect(NumberMapJSON.string(["sky": 0.786, "beach": 87, "Zulu": -2]) == #"{"Zulu":-2,"beach":87,"sky":0.786}"#)
        #expect(NumberMapJSON.string(["a\"b/c\\d\te": 1]) == #"{"a\"b\/c\\d\te":1}"#)
    }

    @Test func parsesBackToTheSameNumbers() throws {
        let maps: [[String: Double]] = [
            ["aspect2": 0.137, "aspect10": 0.5, "Aspect1": 1, "aspect1": 0.25],
            ["sky": 0.30000000000000004, "tree/leaf": 0.01, "a\"b": 0.999, "back\\slash": 12.5, "tab\there": 3],
            ["Café": 0.2, "ünder": 0.4, "zeta": -2, "x": 1e-7, "y": 123456.789, "control\u{01}": 0.5],
        ]
        for map in maps {
            #expect(try parsed(NumberMapJSON.string(map)) == map)
        }
    }

    @Test func manyRandomMapsRoundTrip() throws {
        let words = ["sky", "Tree", "tree", "person2", "person10", "dog", "Dog", "car_1", "beach", "mountain", "snow"]
        for _ in 0..<300 {
            var map: [String: Double] = [:]
            for word in words where Bool.random() {
                map[word] = Bool.random() ? Double(Int.random(in: 0...100)) : Double.random(in: 0...1)
            }
            #expect(try parsed(NumberMapJSON.string(map)) == map)
        }
    }
}
