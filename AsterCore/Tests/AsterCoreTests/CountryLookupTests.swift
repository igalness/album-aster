import Foundation
import Testing
@testable import AsterCore

@Suite struct CountryLookupTests {
    @Test(arguments: [
        (41.8383, 23.4885, "BG", "Bulgaria"),      // Bansko
        (32.0853, 34.7818, "IL", "Israel"),        // Tel Aviv
        (34.9167, 33.6333, "CY", "Cyprus"),        // Larnaca
        (48.8566, 2.3522, "FR", "France"),         // Paris
        (35.6762, 139.6503, "JP", "Japan"),        // Tokyo
        (40.7128, -74.0060, "US", "United States"), // New York
        (41.0082, 28.9784, "TR", "Türkiye"),       // Istanbul
        (-33.8688, 151.2093, "AU", "Australia"),   // Sydney
        (42.7087, 23.3240, "BG", "Bulgaria"),      // Sofia
    ])
    func knownPlaces(latitude: Double, longitude: Double, code: String, name: String) {
        let country = CountryLookup.shared.country(latitude: latitude, longitude: longitude)
        #expect(country?.code == code)
        #expect(country?.name == name)
    }

    @Test func aBeachJustOffTheSimplifiedCoastIsStillOnLand() {
        // Tel Aviv shoreline, a few hundred metres into the sea on the 1:50m coast.
        #expect(CountryLookup.shared.country(latitude: 32.0800, longitude: 34.7600)?.code == "IL")
    }

    @Test func openSeaIsNowhere() {
        #expect(CountryLookup.shared.country(latitude: 0, longitude: 0) == nil)
        #expect(CountryLookup.shared.country(latitude: 35.0, longitude: 18.0) == nil) // Ionian Sea
    }

    @Test func invalidCoordinatesAreNowhere() {
        #expect(CountryLookup.shared.country(latitude: 91, longitude: 0) == nil)
        #expect(CountryLookup.shared.country(latitude: .nan, longitude: 0) == nil)
    }

    @Test func fillsMissingCountriesOnItems() {
        var item = MediaItem(sourceItemId: "x", kind: .photo)
        item.latitude = 41.8383
        item.longitude = 23.4885
        CountryLookup.shared.fillCountry(&item)
        #expect(item.countryCode == "BG" && item.countryName == "Bulgaria")

        var kept = item
        kept.countryName = "Somewhere"
        CountryLookup.shared.fillCountry(&kept)
        #expect(kept.countryName == "Somewhere")
    }
}
