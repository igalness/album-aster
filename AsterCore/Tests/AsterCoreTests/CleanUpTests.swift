import Foundation
import Testing
@testable import AsterCore

private func counts(_ groups: [GroupCount]) -> [String: Int] {
    Dictionary(uniqueKeysWithValues: groups.map { ($0.key, Int($0.value)) })
}

// MARK: pure rules

@Suite struct BrandCleanUpTests {
    @Test(arguments: [
        ("NIKON CORPORATION", "Nikon"),
        ("NIKON", "Nikon"),
        ("OLYMPUS CORPORATION", "Olympus"),
        ("OLYMPUS IMAGING CORP.", "Olympus"),
        ("OLYMPUS OPTICAL CO.,LTD", "Olympus"),
        ("OLYMPUS OPTICAL CO,.LTD.", "Olympus"),
        ("motorola", "Motorola"),
        ("Motorola", "Motorola"),
        ("FUJIFILM", "Fujifilm"),
        ("Apple", "Apple"),
        ("SONY", "Sony"),
        ("Sony", "Sony"),
        ("Sony Ericsson", "Sony Ericsson"),
        ("Hewlett-Packard Company", "HP"),
        ("HP", "HP"),
        ("EASTMAN KODAK COMPANY", "Kodak"),
        ("  Canon  ", "Canon"),
    ])
    func aliases(raw: String, brand: String) {
        #expect(CleanUp.brand(make: raw, model: nil) == brand)
    }

    @Test func unknownMakerKeepsItsNameWithoutCorporateSuffix() {
        #expect(CleanUp.brand(make: "ACME OPTICAL CO.,LTD", model: nil) == "Acme")
        #expect(CleanUp.brand(make: "Digital Camera", model: nil) == "Digital Camera")
    }

    @Test func emptyMakeIsUnknownUnlessTheModelNamesApple() {
        #expect(CleanUp.brand(make: nil, model: nil) == nil)
        #expect(CleanUp.brand(make: " ", model: "DC 2072S") == nil)
        #expect(CleanUp.brand(make: "", model: "iPhone 13") == "Apple")
    }
}

@Suite struct CameraCleanUpTests {
    @Test(arguments: [
        ("NIKON CORPORATION", "NIKON D610", "D610"),
        ("Canon", "Canon EOS 5D Mark III", "EOS 5D Mark III"),
        ("Hewlett-Packard Company", "hp PhotoSmart 320", "PhotoSmart 320"),
        ("FUJIFILM", "X-T5", "X-T5"),
        ("Apple", "iPhone 13", "iPhone 13"),
        ("Apple", "iPhone11,8 - 12.1.4", "iPhone XR"),
        ("Sony", "LT25i", "Xperia V"),
        ("Xiaomi", "24090RA29G", "Redmi Note 14 Pro 5G"),
        ("Xiaomi", "Redmi Note 14 Pro 5G/24090RA29G", "Redmi Note 14 Pro 5G"),
    ])
    func cleanNames(make: String, model: String, camera: String) {
        #expect(CleanUp.camera(make: make, model: model) == camera)
    }

    @Test func garbageModelsAreUnknown() {
        #expect(CleanUp.camera(make: "Motorola", model: "th\u{0}∞F\u{0}h") == nil)
        #expect(CleanUp.camera(make: "Motorola", model: "∞") == nil)
        #expect(CleanUp.camera(make: "Motorola", model: "") == nil)
        #expect(CleanUp.camera(make: "Motorola", model: nil) == nil)
    }

    @Test func cameraKeyKeepsBrandAndName() {
        #expect(CleanUp.cameraKey(make: "NIKON CORPORATION", model: "NIKON D610") == "Nikon · D610")
        #expect(CleanUp.cameraKey(make: nil, model: "DC 2072S") == "DC 2072S")
        #expect(CleanUp.cameraKey(make: "Motorola", model: nil) == nil)
        let parts = CleanUp.splitCameraKey("Nikon · D610")
        #expect(parts.brand == "Nikon" && parts.camera == "D610")
        #expect(CleanUp.splitCameraKey("DC 2072S").brand == nil)
    }
}

@Suite struct DeviceClassTests {
    @Test(arguments: [
        ("NIKON CORPORATION", "NIKON D610", DeviceClass.dslr),
        ("NIKON CORPORATION", "NIKON D500", .dslr),
        ("Canon", "Canon EOS 5D Mark III", .dslr),
        ("FUJIFILM", "X-T5", .mirrorless),
        ("FUJIFILM", "X-T30", .mirrorless),
        ("SONY", "ILCE-6500", .rangefinder),
        ("Panasonic", "DMC-FZ35", .superzoom),
        // M11-03: the RX100 line is a compact; only the RX10 line is a superzoom.
        ("SONY", "DSC-RX100M3", .compact),
        ("SONY", "DSC-RX100", .compact),
        ("SONY", "DSC-RX100M7", .compact),
        ("SONY", "DSC-RX10", .superzoom),
        ("SONY", "DSC-RX10M4", .superzoom),
        ("SONY", "DSC-HX90V", .superzoom),
        ("OLYMPUS IMAGING CORP.", "SP510UZ", .superzoom),
        ("OLYMPUS CORPORATION", "X300,D565Z,C450Z", .compact),
        ("Nokia", "N82", .phoneClassic),
        ("Apple", "iPhone SE (2nd generation)", .phoneHomeButton),
        ("Apple", "iPhone 6", .phoneHomeButton),
        ("Apple", "iPhone 13", .phoneModern),
        ("Apple", "iPhone XR", .phoneModern),
        ("Apple", "iPad", .tablet),
        ("DJI", "FC220", .drone),
        ("DJI", "OT110", .actionCamera),
        ("GoPro", "HERO11 Black", .actionCamera),
        ("Xiaomi", "MI 6", .phoneModern),
        ("motorola", "moto g32", .phoneModern),
        ("HP", "Deskjet F2100 series", .unknown),
    ])
    func classes(make: String, model: String, expected: DeviceClass) {
        #expect(CleanUp.deviceClass(make: make, model: model) == expected)
    }

    @Test func noCameraIsUnknown() {
        #expect(CleanUp.deviceClass(make: nil, model: nil) == .unknown)
    }

    @Test func phonesArePhones() {
        #expect(DeviceClass.phoneModern.isPhone && DeviceClass.phoneHomeButton.isPhone && DeviceClass.phoneClassic.isPhone)
        #expect(!DeviceClass.tablet.isPhone && !DeviceClass.dslr.isPhone)
    }
}

@Suite struct FocalLengthCleanUpTests {
    @Test func fileValueWins() {
        #expect(CleanUp.focalLength35(make: "FUJIFILM", model: "X-T5", focalLength: 23, fileValue: 35) == 35)
    }

    @Test func derivedFromCropFactorWhenTheFileLacksIt() {
        #expect(CleanUp.focalLength35(make: "FUJIFILM", model: "X-T5", focalLength: 33, fileValue: nil) == 49.5)
        #expect(CleanUp.focalLength35(make: "NIKON CORPORATION", model: "NIKON D610", focalLength: 24, fileValue: 0) == 24)
        #expect(CleanUp.focalLength35(make: "Canon", model: "Canon EOS 600D", focalLength: 50, fileValue: nil) == 80)
    }

    @Test func unknownModelOrNoFocalLengthGivesNothing() {
        #expect(CleanUp.focalLength35(make: "Digital", model: "Digital Cam", focalLength: 6.2, fileValue: nil) == nil)
        #expect(CleanUp.focalLength35(make: "FUJIFILM", model: "X-T5", focalLength: nil, fileValue: nil) == nil)
    }

    @Test(arguments: [
        (10.0, "<18"), (17.9, "<18"), (18.0, "18-23"), (23.9, "18-23"), (24.0, "24-34"),
        (34.0, "24-34"), (35.0, "35-49"), (49.5, "35-49"), (50.0, "50-69"), (70.0, "70-104"),
        (104.0, "70-104"), (105.0, "105-199"), (200.0, "200-399"), (399.0, "200-399"), (400.0, "400+"),
    ])
    func buckets(value: Double, bucket: String) {
        #expect(CleanUp.focalBucket(value) == bucket)
    }

    @Test func bucketsAreInFocalOrder() {
        #expect(CleanUp.focalBuckets == ["<18", "18-23", "24-34", "35-49", "50-69", "70-104", "105-199", "200-399", "400+"])
    }

    @Test(arguments: [(24.0, "24"), (70.4, "70"), (5.1, "5.1"), (1.54, "1.5"), (200.0, "200")])
    func focalLengthKeys(value: Double, key: String) {
        #expect(CleanUp.focalLengthKey(value) == key)
    }
}

@Suite struct PhoneCameraTests {
    private func classify(_ model: String, _ lens: String?, _ focal: Double? = nil) -> PhoneCamera? {
        CleanUp.phoneCamera(make: "Apple", model: model, lens: lens, focalLength: focal)
    }

    @Test func frontCamerasAreFront() {
        #expect(classify("iPhone 13", "iPhone 13 front camera 2.71mm f/2.2") == .front)
        #expect(classify("iPhone 16", "iPhone 16 front TrueDepth camera 2.69mm f/1.9") == .front)
    }

    @Test func backCamerasSplitByLens() {
        #expect(classify("iPhone 13", "iPhone 13 back dual wide camera 1.54mm f/2.4") == .backUltraWide)
        #expect(classify("iPhone 16", "iPhone 16 back camera 2.22mm f/2.2") == .backUltraWide)
        #expect(classify("iPhone 13", "iPhone 13 back dual wide camera 5.1mm f/1.6") == .backMain)
        #expect(classify("iPhone XR", "iPhone XR back camera 4.25mm f/1.8") == .backMain)
        #expect(classify("iPhone 15 Pro", "iPhone 15 Pro back triple camera 6.765mm f/1.78") == .backMain)
        #expect(classify("iPhone 15 Pro", "iPhone 15 Pro back triple camera 9mm f/2.8") == .backTelephoto)
        #expect(classify("iPhone 12 Pro", "iPhone 12 Pro back triple camera 6mm f/2") == .backTelephoto)
        #expect(classify("iPhone 7 Plus", "iPhone 7 Plus back dual camera 6.6mm f/2.8") == .backTelephoto)
    }

    @Test func digitalZoomStaysOnTheLensThatTookIt() {
        // A 5.1 mm main-camera photo zoomed to 131 mm equivalent is still the main camera.
        #expect(classify("iPhone 13", "iPhone 13 back dual wide camera 5.1mm f/1.6", 5.1) == .backMain)
    }

    @Test func phonesWithoutALensNameAreUnknown() {
        #expect(classify("iPhone 4", nil, 3.85) == nil)
        #expect(CleanUp.phoneCamera(make: "Xiaomi", model: "MI 6", lens: nil, focalLength: 3.82) == nil)
    }
}

// MARK: dimensions on the fixture

@Suite struct CleanDimensionTests {
    let store: MediaStore

    init() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        store = try MediaStore.inMemory()
        try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url))
    }

    private func groups(_ dimension: AsterCore.Dimension, _ filters: FilterSet = FilterSet()) throws -> [GroupCount] {
        try Statistics(store: store).groupedCounts(dimension, filters: filters)
    }

    @Test func brandsEqualExpected() throws {
        let expected = (Fixture.expected["byCleanBrand"] as! [String: Int])
        var actual = counts(try groups(.brand))
        actual["Unknown"] = actual.removeValue(forKey: AsterCore.Dimension.brand.unknownKey)
        #expect(actual == expected)
    }

    @Test func camerasStripTheBrand() throws {
        let cameras = counts(try groups(.camera))
        #expect(cameras["Nikon · D610"] == 3)
        #expect(cameras["Nikon · D500"] == 1)
        #expect(cameras["Fujifilm · X-T5"] == 2)
        #expect(cameras["Apple · iPhone 13"] == 2)
        #expect(cameras[""] == 1)
    }

    @Test func phoneCamerasCountPhonesOnly() throws {
        let phone = try groups(.phoneCamera)
        #expect(counts(phone) == [PhoneCamera.front.rawValue: 1, PhoneCamera.backMain.rawValue: 1])
        let expected = Fixture.expected["phoneCameras"] as! [String: Int]
        #expect(phone.filter { $0.key.hasPrefix("back") }.map(\.value).reduce(0, +) == Double(expected["back"]!))
        #expect(phone.filter { $0.key == "front" }.map(\.value).reduce(0, +) == Double(expected["front"]!))
    }

    @Test func focalRangesUseFileValuesThenCropFactors() throws {
        let ranges = try groups(.focalRange)
        // a01 50, a02 24, a03 70, a04 35, a05 49.5 derived, a06 26, a07 30,
        // a08 38 derived, a09 38, a13 127; a10 has nothing.
        #expect(counts(ranges) == ["24-34": 3, "35-49": 4, "50-69": 1, "70-104": 1, "105-199": 1, "unknown": 1])
        #expect(ranges.map(\.key) == ["24-34", "35-49", "50-69", "70-104", "105-199", "unknown"])
    }

    @Test func focalRangesFromFileValuesOnly() throws {
        let ranges = counts(try groups(.focalRangeFileOnly))
        #expect(ranges == ["24-34": 3, "35-49": 2, "50-69": 1, "70-104": 1, "105-199": 1, "unknown": 3])
    }

    @Test func focalLengthsAreInFocalOrder() throws {
        let lengths = try groups(.focalLength)
        #expect(lengths.map(\.key) == ["2.7", "5.1", "5.8", "6.3", "23", "24", "33", "50", "70", "85", "unknown"])
    }

    @Test func lensFilterLimitsToOneLens() throws {
        let tamron = FilterSet(lens: "TAMRON SP 24-70mm F/2.8 Di VC USD G2 A032N")
        #expect(counts(try groups(.focalLength, tamron)) == ["24": 1, "70": 1])
        #expect(counts(try groups(.lens, tamron)) == ["TAMRON SP 24-70mm F/2.8 Di VC USD G2 A032N": 2])
    }

    @Test func cleanDimensionsAreRegistered() {
        for id in ["brand", "camera", "phoneCamera", "focalRange", "focalLength"] {
            #expect(DimensionRegistry.standard.dimension(id) != nil, "\(id)")
        }
    }
}

// MARK: speed (M19-01)

/// Phone cameras re-counted in about 116 ms on a phone-heavy range, against 15
/// to 30 ms for the other statistics (M14): the phone rule ran in full on every
/// phone photo. Its inputs repeat heavily, so it is worked out once per input.
@Suite struct PhoneCameraSpeedTests {
    @Test func phoneCameraIsWorkedOutOncePerDistinctInput() throws {
        // A model no other test uses, so the count is this test's alone.
        let model = "iPhone 13 Speedtest"
        let lenses: [(String, Double)] = [
            ("\(model) back dual wide camera 5.1mm f/1.6", 5.1),
            ("\(model) back dual wide camera 1.54mm f/2.4", 1.54),
            ("\(model) front camera 2.71mm f/2.2", 2.71),
        ]
        let items = (0..<600).map { index -> MediaItem in
            var item = MediaItem(sourceItemId: "p\(index)", kind: .photo)
            item.makeRaw = "Apple"
            item.modelRaw = model
            (item.lens, item.focalLength) = lenses[index % lenses.count]
            return item
        }
        let store = try MediaStore.inMemory()
        try store.importSource(ListSource(location: "speed", items: items))
        let statistics = Statistics(store: store)
        let first = try statistics.groupedCounts(.phoneCamera)
        let again = try statistics.groupedCounts(.phoneCamera)
        #expect(first == again)
        #expect(Dictionary(uniqueKeysWithValues: first.map { ($0.key, Int($0.value)) })
            == ["backMain": 200, "backUltraWide": 200, "front": 200])
        // 1,200 rows counted, three distinct inputs: the rule ran three times.
        #expect(CleanUpFunctions.phoneCameraWorkedOut(model: model) == 3)
    }

    @Test func rememberedAnswerIsTheRulesAnswer() {
        let cases: [(String?, String?, String?, Double?)] = [
            ("Apple", "iPhone 12 Pro", "iPhone 12 Pro back triple camera 6mm f/2", 6),
            ("Apple", "iPhone 15 Pro", "iPhone 15 Pro back triple camera 6.86mm f/1.78", 6.86),
            ("Apple", "iPhone 15 Pro", nil, 6.86),
            ("Canon", "Canon EOS R6", "RF24-105mm F4 L IS USM", 50),
            (nil, nil, nil, nil),
        ]
        for (make, model, lens, focal) in cases {
            for _ in 0..<2 {
                #expect(CleanUpFunctions.phoneCamera(make: make, model: model, lens: lens, focalLength: focal)
                    == CleanUp.phoneCamera(make: make, model: model, lens: lens, focalLength: focal))
            }
        }
    }
}
