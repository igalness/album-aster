import Testing
@testable import AsterCore

/// M32-00: the maximum aperture a lens's name gives (the spec's name rule, 1.5.0 section 3).
/// Every name here is invented or a maker's public product name; none comes from a user's library.
@Suite struct LensNameApertureTests {
    private func named(_ name: String) -> NamedAperture? { CleanUp.maximumAperture(fromLensName: name) }

    @Test func theSpecsForms() {
        #expect(named("XF23mmF1.4 R LM WR") == NamedAperture(wide: 1.4))
        #expect(named("85.0 mm f/1.8") == NamedAperture(wide: 1.8))
        #expect(named("SP 24-70mm F/2.8 Di VC USD G2 A032N") == NamedAperture(wide: 2.8))
        #expect(named("XF18-55mmF2.8-4 R LM OIS") == NamedAperture(wide: 2.8, long: 4))
        #expect(named("SUMMICRON-M 1:2/35 ASPH.") == NamedAperture(wide: 2))
        #expect(named("Some lens 1:1.8 35mm") == NamedAperture(wide: 1.8))
    }

    @Test func makersAsTheyWriteThem() {
        // Fujifilm
        #expect(named("XF35mmF2 R WR") == NamedAperture(wide: 2))
        #expect(named("XF16-80mmF4 R OIS WR") == NamedAperture(wide: 4))
        // Nikon, as Lightroom writes it
        #expect(named("24.0-70.0 mm f/2.8") == NamedAperture(wide: 2.8))
        #expect(named("18.0-55.0 mm f/3.5-5.6") == NamedAperture(wide: 3.5, long: 5.6))
        #expect(named("AF-S DX NIKKOR 35mm f/1.8G") == NamedAperture(wide: 1.8))
        // Canon
        #expect(named("EF50mm f/1.8 STM") == NamedAperture(wide: 1.8))
        #expect(named("RF24-105mm F4 L IS USM") == NamedAperture(wide: 4))
        #expect(named("EF-S18-55mm f/3.5-5.6 IS II") == NamedAperture(wide: 3.5, long: 5.6))
        // Sony
        #expect(named("FE 24-70mm F2.8 GM II") == NamedAperture(wide: 2.8))
        #expect(named("E 18-135mm F3.5-5.6 OSS") == NamedAperture(wide: 3.5, long: 5.6))
        // Sigma: "| A 012" is the line and year, not an aperture
        #expect(named("35mm F1.4 DG HSM | Art 012") == NamedAperture(wide: 1.4))
        #expect(named("17-50mm F2.8 EX DC OS HSM") == NamedAperture(wide: 2.8))
        // Tamron, with its model code: F012N is not an aperture
        #expect(named("SP 35mm F/1.8 Di VC USD F012N") == NamedAperture(wide: 1.8))
        #expect(named("TAMRON F012N") == nil)
        #expect(named("18-400mm F/3.5-6.3 Di II VC HLD B028") == NamedAperture(wide: 3.5, long: 6.3))
        // Panasonic
        #expect(named("LUMIX G VARIO 12-32/F3.5-5.6") == NamedAperture(wide: 3.5, long: 5.6))
        #expect(named("LEICA DG SUMMILUX 25/F1.4 II") == NamedAperture(wide: 1.4))
        // Olympus, Pentax
        #expect(named("OLYMPUS M.12-40mm F2.8") == NamedAperture(wide: 2.8))
        #expect(named("smc PENTAX-DA 18-55mm F3.5-5.6 AL WR") == NamedAperture(wide: 3.5, long: 5.6))
        // Wider than f/1
        #expect(named("35mm F0.95") == NamedAperture(wide: 0.95))
        // A variable zoom with an en dash
        #expect(named("Zoom 70–300mm f/4.5–5.6") == NamedAperture(wide: 4.5, long: 5.6))
    }

    @Test func aTeleconverterOrExtenderIsNotUsed() {
        #expect(named("EF100-400mm f/4.5-5.6L IS II USM + Extender EF1.4x III") == nil)
        #expect(named("FE 70-200mm F2.8 GM OSS II + 2X Teleconverter") == nil)
        #expect(named("XF100-400mmF4.5-5.6 R LM OIS WR + 1.4x") == nil)
        #expect(named("AF-S 300mm f/4 with TC-14E converter") == nil)
    }

    /// M33-00e: a focal length, a slash and an f-number with no "F", as adapted lenses are often
    /// named. Read only where the first number is a plausible focal length and the second a
    /// maximum aperture lenses are made with.
    @Test func aFocalLengthSlashAnFNumber() {
        #expect(named("AF 75/1.2 XF") == NamedAperture(wide: 1.2))
        #expect(named("Helios 58/2") == NamedAperture(wide: 2))
        #expect(named("Planar 50/1.4 ZM") == NamedAperture(wide: 1.4))
        #expect(named("Nokton 35/1.2 III") == NamedAperture(wide: 1.2))
        #expect(named("Summilux 50/0.95") == NamedAperture(wide: 0.95))
        #expect(named("Takumar 135/3.5") == NamedAperture(wide: 3.5))
        // An "F" form earlier in the name still wins.
        #expect(named("LEICA DG SUMMILUX 25/F1.4 II") == NamedAperture(wide: 1.4))
        // Not a focal length and an aperture.
        #expect(named("Firmware 24/7") == nil)          // 7 is no lens's widest
        #expect(named("Adapter 1/2 inch") == nil)        // 1 mm is no focal length
        #expect(named("Lens 3/4 view") == nil)
        #expect(named("Kit 2024/25") == nil)             // a year, and 25 is no aperture
        #expect(named("Zoom 70/300") == nil)
        #expect(named("Lens 50/1.4.2") == nil)           // a version number
        #expect(named("Model 12/1") == nil)              // f/1 written so: too doubtful
    }

    @Test func noApertureInTheName() {
        #expect(named("AF 75 XF") == nil)
        #expect(named("Unknown lens") == nil)
        #expect(named("FE 24-70mm GM") == nil)
        #expect(named("") == nil)
        // Not a lens's aperture: too narrow to be anyone's widest.
        #expect(named("Pinhole F/150") == nil)
    }
}
