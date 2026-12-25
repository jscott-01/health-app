import XCTest
@testable import HealthApp

/// Scaling ingredient amounts, which recipes write in many ways.
final class QuantityMathTests: XCTestCase {
    private func assertScaled(
        _ cases: [(String, String)], by factor: Double,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for (text, expected) in cases {
            XCTAssertEqual(QuantityMath.scale(text, by: factor), expected, "from \(text)", file: file, line: line)
        }
    }

    func testNumbersFractionsAndMixedNumbers() {
        assertScaled([
            ("2 cups", "4 cups"), ("2.5 cups", "5 cups"), (".5 cup", "1 cup"), ("3", "6"),
            ("1/3 cup", "2/3 cup"), ("1 1/2 cups", "3 cups"), ("1  1/2 cups", "3 cups"),
            ("1 and 1/2 cups", "3 cups"), ("1 & 1/2 cups", "3 cups"), ("1-1/2 cups", "3 cups"),
            ("½ cup", "1 cup"), ("1½ cups", "3 cups"), ("1 ½ cups", "3 cups"),
            ("1,500 g", "3000 g"),
        ], by: 2)
        assertScaled([("1 cup", "1/2 cup"), ("3 tbsp", "1 1/2 tbsp"), ("300g", "150g")], by: 0.5)
    }

    func testAUnitMayTouchTheNumber() {
        assertScaled([("200g", "400g"), ("1/2cup", "1cup"), ("½tsp", "1tsp")], by: 2)
    }

    func testBothEndsOfARangeAreScaled() {
        assertScaled([
            ("2 to 3 cups", "4 to 6 cups"), ("1 or 2 cloves", "2 or 4 cloves"),
            ("1-2 tbsp", "2-4 tbsp"), ("1 - 2 tbsp", "2 - 4 tbsp"), ("1–2 tbsp", "2–4 tbsp"),
            ("½ to 1 cup", "1 to 2 cup"), ("1 to 1 1/2 cups", "2 to 3 cups"),
        ], by: 2)
    }

    func testPackageAndPieceSizesAreNotScaled() {
        assertScaled([
            ("2 (14 oz) cans", "4 (14 oz) cans"), ("2 - 14 oz cans", "4 - 14 oz cans"),
            ("1 2-inch piece", "2 2-inch piece"), ("2-inch piece", "2-inch piece"),
        ], by: 2)
    }

    func testTextWithoutAnAmountItUnderstandsIsLeftAlone() {
        let texts = ["", "a pinch", "to taste", "about 2 cups", "1,5 dl", "1/0 cup", "99999999999999999999 g"]
        assertScaled(texts.map { ($0, $0) }, by: 2)
    }

    func testOneServingShowsTheOriginalText() {
        assertScaled([("0.3 cup", "0.3 cup"), ("1½ cups", "1½ cups")], by: 1)
    }

    // MARK: - Limits

    /// Formatting converts to Int, which crashes on numbers this large.
    func testTypedNumbersAreLimited() {
        let huge = String(repeating: "9", count: 25)
        XCTAssertEqual(QuantityMath.parse(huge), QuantityMath.maxQuantity)
        XCTAssertEqual(QuantityMath.parse("1/0.00000000000000000000001"), QuantityMath.maxQuantity)
        XCTAssertEqual(QuantityMath.parse("nan"), 1)
        XCTAssertEqual(QuantityMath.parse("1/2"), 0.5)
        XCTAssertEqual(Nutrition.fieldValue(huge), Nutrition.maxValue)
        XCTAssertEqual(Nutrition.fieldValue("inf"), Nutrition.maxValue)
        XCTAssertNil(Nutrition.fieldValue("nan"))
        XCTAssertNil(Nutrition.fieldValue(""))
        XCTAssertEqual(Nutrition.fieldValue("0.4"), 0.4)
    }

    /// Values already stored, or added outside the app, are limited too.
    func testLoadedNumbersAreLimited() throws {
        let item = try JSONDecoder().decode(ComboItem.self, from: Data(#"{"name": "x", "calories": 1e25, "fat": 2.5, "carbs": null}"#.utf8))
        XCTAssertEqual(item.calories, Nutrition.maxValue)
        XCTAssertEqual(item.fat, 2.5)
        XCTAssertNil(item.carbs)
        XCTAssertNil(item.sugar)

        let slot = try JSONDecoder().decode(CalendarSlotDTO.self, from: Data(#"""
        {"date": "2026-06-01", "slot_index": 0, "foods": {"1": 1e25, "2": 0.5},
         "entries": [{"id": "a", "name": "Pizza", "calories": 1e25, "sugar": 3}]}
        """#.utf8))
        XCTAssertEqual(slot.foods, [1: QuantityMath.maxQuantity, 2: 0.5])
        XCTAssertEqual(slot.entries, [MealEntry(id: "a", name: "Pizza", calories: Nutrition.maxValue, sugar: 3)])
    }
}
