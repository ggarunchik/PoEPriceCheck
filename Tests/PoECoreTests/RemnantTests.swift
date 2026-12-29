import CoreGraphics
import XCTest
@testable import PoECore

final class RemnantTests: XCTestCase {
    /// Right-aligned rows like the game's list, 63 px apart.
    func rows(_ texts: [String], right: CGFloat = 645, top: CGFloat = 100) -> [OCRLine] {
        texts.enumerated().map { i, t in
            let w = CGFloat(t.count) * 11
            return OCRLine(text: t, rect: CGRect(x: right - w, y: top + CGFloat(i) * 63, width: w, height: 22))
        }
    }

    func testCountsAsOCRReadsThem() throws {
        func check(_ s: String, _ n: Int, _ name: String, line: UInt = #line) {
            let r = RemnantReader.countedReward(s)
            XCTAssertEqual(r?.0, n, line: line)
            XCTAssertEqual(r?.1, name, line: line)
        }
        check("3x Exalted Orb", 3, "Exalted Orb")
        check("IX Swift Alloy", 1, "Swift Alloy")
        check("lx Uncut Spirit Gem (Level 19)", 1, "Uncut Spirit Gem (Level 19)")
        check("1Ox Chaos Orb", 10, "Chaos Orb")
        check("ez 2x Chaos Orb", 2, "Chaos Orb")
        XCTAssertNil(RemnantReader.countedReward("Exalted Orb"))
        XCTAssertNil(RemnantReader.countedReward("0x Exalted Orb"))
    }

    func testList() throws {
        var lines = rows(["1x Swift Alloy", "2x Chaos Orb", "Unique Belt", "Skill: Rain of Blades", "3x Exalted Orb", "Undiscovered"])
        lines.append(OCRLine(text: "Runeshape Combinations", rect: CGRect(x: 200, y: 20, width: 260, height: 30)))
        // Same shape, but not in the list's column.
        lines.append(OCRLine(text: "5x Mirror of Kalandra", rect: CGRect(x: 1500, y: 300, width: 200, height: 22)))
        let list = try XCTUnwrap(RemnantReader.read(lines))
        XCTAssertTrue(list.hasTitle)
        XCTAssertEqual(list.rewards.map(\.name), ["Swift Alloy", "Chaos Orb", "Unique Belt", "Skill: Rain of Blades", "Exalted Orb"])
        XCTAssertEqual(list.rewards.map(\.count), [1, 2, 1, 1, 3])
        XCTAssertEqual(list.rewards.map(\.kind), [.item, .item, .random, .skill, .item])
    }

    func testOrdinaryScreensAreNotRemnants() {
        XCTAssertNil(RemnantReader.read(rows(["Exalted Orb", "Stack Size: 7 / 20", "Item Level: 79"])))
        XCTAssertNil(RemnantReader.read(rows(["2x Chaos Orb"])), "one row without the title isn't enough")
        XCTAssertNil(RemnantReader.read([]))
    }

    func testClosestName() {
        let names = ["greater regal orb", "perfect regal orb", "regal orb", "uncut spirit gem level 18", "uncut spirit gem level 19"]
        XCTAssertEqual(NinjaClient.closest("greater regai orb", in: names), "greater regal orb")
        XCTAssertEqual(NinjaClient.closest("uncut splrit gem level 19", in: names), "uncut spirit gem level 19")
        XCTAssertNil(NinjaClient.closest("uncut spirit gem level 17", in: names))
        XCTAssertNil(NinjaClient.closest("lesser regal orb", in: names))
    }

    func testRanking() {
        func row(_ id: Int, _ n: Int, _ divine: Double?, volume: Double = 1000) -> PricedReward {
            PricedReward(reward: RemnantReward(id: id, count: n, name: "r\(id)", kind: .item, rect: .zero),
                         price: divine.map { NinjaPrice(name: "r\(id)", baseType: nil, divine: $0, volume: volume, category: "Currency", corrupted: false) })
        }
        let ranked = PricedReward.ranked([row(0, 1, 0.5), row(1, 1, nil), row(2, 3, 0.3), row(3, 1, 5, volume: 1)])
        XCTAssertEqual(ranked.map(\.id), [3, 2, 0, 1])
        XCTAssertEqual(PricedReward.best(in: ranked)?.id, 2, "a price resting on one trade isn't recommended")
    }
}

final class UniqueSearchTests: XCTestCase {
    func item() throws -> ParsedItem {
        var item = ParsedItem()
        let (name, bases) = try XCTUnwrap(TestData.gameData.uniqueBases.first { $0.key == "Temporalis" })
        item.rarity = .unique
        item.name = name
        item.baseType = bases[0]
        item.category = "armour.chest"
        item.mods = [ModLine(text: "+15% to Fire Resistance", kind: .explicit, values: [15]),
                     ModLine(text: "+97 to maximum Life", kind: .explicit, values: [97])]
        return item
    }

    func testStatsAreListedAndOff() throws {
        let s = try XCTUnwrap(RareQueryBuilder(data: TestData.gameData).buildUnique(item()))
        XCTAssertEqual(s.filters.map(\.rolled), [15, 97])
        XCTAssertTrue(s.filters.allSatisfy { !$0.enabled })
        let query = try XCTUnwrap(s.queryJSON()["query"] as? [String: Any])
        XCTAssertEqual(query["name"] as? String, "Temporalis")
        XCTAssertNotNil(query["type"])
        let json = String(data: try JSONSerialization.data(withJSONObject: s.queryJSON()), encoding: .utf8)!
        XCTAssertFalse(json.contains("nonunique"))
        XCTAssertNil(s.relaxed())
    }

    func testUnknownUniqueHasNoStatSearch() throws {
        var i = try item()
        i.name = "Not A Real Unique"
        XCTAssertNil(RareQueryBuilder(data: TestData.gameData).buildUnique(i))
    }

    func testNudge() throws {
        var s = try XCTUnwrap(RareQueryBuilder(data: TestData.gameData).buildUnique(item()))
        XCTAssertEqual(s.filters[1].minValue(margin: 0.1), 87)
        s.filters[1].nudge(up: true, margin: 0.1)
        XCTAssertTrue(s.filters[1].enabled)
        XCTAssertEqual(s.filters[1].minValue(margin: 0.1), 92)
        s.margin = 0.5
        XCTAssertEqual(s.filters[1].minValue(margin: s.margin), 92, "a hand-set minimum ignores the margin")
        s.filters[1].minOverride = nil
        XCTAssertEqual(s.filters[1].minValue(margin: 0.1), 87)
    }

    func testNewUniquesAreKnown() {
        for n in ["Riptide", "Abyssus", "Fidelio"] { XCTAssertNotNil(TestData.gameData.uniqueBases[n], n) }
    }
}
