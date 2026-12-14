import Testing
import NookCore

struct QuickAnswerTests {
    @Test func arithmetic() {
        #expect(QuickAnswer.result(" (18 + 7) × 4 - 10 ÷ 2 ") == "95")
        #expect(QuickAnswer.result("120 * 15%") == "18")
        #expect(QuickAnswer.result("20/2/5") == "2")
        #expect(QuickAnswer.result("−.5 * -(2+4)") == "3")
        #expect(QuickAnswer.result("0.1+0.2") == "0.3")
    }

    @Test func conversions() {
        #expect(QuickAnswer.result("68 F to C") == "20 °C")
        #expect(QuickAnswer.result("-40c to f") == "-40 °F")
        #expect(QuickAnswer.result("2.5h to min") == "150 min")
        #expect(QuickAnswer.result("1 mi to km") == "1.609344 km")
        #expect(QuickAnswer.result("1kg to g") == "1000 g")
        #expect(QuickAnswer.result("1l to ml") == "1000 ml")
    }

    @Test func incompleteOrUnrelatedInput() {
        for query in ["", "1", "book", "x", "1/0", "5 +", "5 6+1", "2..1+2", "(1+2", "1+2)", "3kg to m",
                      "nan m to km", "1+2foo", String(repeating: "(", count: 5000)] {
            #expect(QuickAnswer.result(query) == nil)
        }
    }
}
