import Testing
@testable import CountdownCore

@Suite struct LabelLayoutTests {
    @Test func ratioZeroKeepsTheUsualLabel() {
        #expect(LabelLayout.labelHeight(available: 200, ratio: 0, minimum: 16, timeMinimum: 24) == 16)
        #expect(LabelLayout.fontSize(baseSize: 11, height: 16, minimum: 16) == 11)
    }

    @Test func labelTakesItsShareAndGrowsItsFont() {
        #expect(LabelLayout.labelHeight(available: 200, ratio: 0.3, minimum: 16, timeMinimum: 24) == 60)
        #expect(LabelLayout.fontSize(baseSize: 11, height: 32, minimum: 16) == 22)
    }

    @Test func smallWindowsKeepTheMinimumLabelAndLeaveRoomForTheTime() {
        // 30% of 40 is below the usual label: the label stays at its usual size.
        #expect(LabelLayout.labelHeight(available: 40, ratio: 0.3, minimum: 16, timeMinimum: 24) == 16)
        // The time always keeps its minimum, unless even the usual label does not fit.
        #expect(LabelLayout.labelHeight(available: 100, ratio: 0.9, minimum: 16, timeMinimum: 24) == 76)
        #expect(LabelLayout.labelHeight(available: 30, ratio: 0.6, minimum: 16, timeMinimum: 24) == 16)
    }

    @Test func shrinkFitsTheWidthDownToTheSmallestSize() {
        #expect(LabelLayout.fittingFontSize(size: 20, textWidth: 100, available: 200, smallest: 7) == 20)
        #expect(LabelLayout.fittingFontSize(size: 20, textWidth: 400, available: 200, smallest: 7) == 10)
        #expect(LabelLayout.fittingFontSize(size: 20, textWidth: 4000, available: 200, smallest: 7) == 7)
    }
}
