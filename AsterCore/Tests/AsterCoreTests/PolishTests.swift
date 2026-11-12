import Foundation
import Testing
@testable import AsterCore

@Suite struct PhoneLensLabelTests {
    @Test(arguments: [
        ("iPhone 13 back dual wide camera 1.54mm f/2.4", "iPhone 13 · ultra wide"),
        ("iPhone 13 back dual wide camera 5.1mm f/1.6", "iPhone 13 · main"),
        ("iPhone 13 front camera 2.71mm f/2.2", "iPhone 13 · front"),
        ("iPhone XR back camera 4.25mm f/1.8", "iPhone XR · main"),
        ("iPhone 16 front TrueDepth camera 2.69mm f/1.9", "iPhone 16 · front"),
        ("iPhone 15 Pro back triple camera 9mm f/2.8", "iPhone 15 Pro · telephoto"),
        ("iPhone 12 Pro back triple camera 6mm f/2", "iPhone 12 Pro · telephoto"),
        ("iPad back camera 4.28mm f/2.4", "iPad · main"),
        ("iPhone SE (2nd generation) front camera 2.87mm f/2.2", "iPhone SE (2nd generation) · front"),
    ])
    func phoneLenses(lens: String, label: String) {
        #expect(CleanUp.phoneLensLabel(lens) == label)
    }

    @Test func otherLensesHaveNoPhoneLabel() {
        #expect(CleanUp.phoneLensLabel("TAMRON SP 24-70mm F/2.8 Di VC USD G2 A032N") == nil)
        #expect(CleanUp.phoneLensLabel("85.0 mm f/1.8") == nil)
    }

    @Test func lensesStatisticUsesThePhoneLabel() {
        let lenses = Statistic.standard.first { $0.id == "lenses" }!
        #expect(lenses.label(for: "iPhone 13 back dual wide camera 1.54mm f/2.4") == "iPhone 13 · ultra wide")
        #expect(lenses.label(for: "XF23mmF1.4 R LM WR") == "XF23mmF1.4 R LM WR")
    }
}

@Suite struct ValueAxisTests {
    @Test(arguments: [
        (654, 750, 250), (10_172, 12_500, 2_500), (13_627, 15_000, 5_000), (4_356, 5_000, 1_000),
        (5, 5, 1), (1, 1, 1), (0, 1, 1), (1_000, 1_000, 250), (7_176, 7_500, 2_500),
    ])
    func niceUpperBound(maximum: Int, upper: Int, step: Int) {
        let axis = ValueAxis(maximum: maximum)
        #expect(axis.upper == upper)
        #expect(axis.step == step)
    }

    @Test func ticksRunFromZeroToTheUpperBound() {
        #expect(ValueAxis(maximum: 654).ticks == [0, 250, 500, 750])
    }
}
