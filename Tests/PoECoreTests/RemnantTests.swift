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
        XCTAssertEqual(list.rewards.map(\.name), ["Swift Alloy", "Chaos Orb", "Unique Belt", "Rain of Blades", "Exalted Orb"])
        XCTAssertEqual(list.rewards.map(\.count), [1, 2, 1, 1, 3])
        XCTAssertEqual(list.rewards.map(\.kind), [.item, .item, .random, .gem, .item])
    }

    func testGemRewards() {
        func check(_ s: String, _ name: String, _ level: Int?, line: UInt = #line) {
            let r = RemnantReader.gemReward(s)
            XCTAssertEqual(r?.0, name, line: line)
            XCTAssertEqual(r?.1, level, line: line)
        }
        check("Skill Level 20: Triskelion Cascade", "Triskelion Cascade", 20)
        check("Skill Level 2O: Skyfall", "Skyfall", 20)
        check("Skill: Rain of Blades", "Rain of Blades", nil)
        check("Support: Healing Runes", "Healing Runes", nil)
        XCTAssertNil(RemnantReader.gemReward("1x Uncut Skill Gem (Level 19)"))
        for g in ["Skyfall", "Triskelion Cascade", "Rain of Blades", "Healing Runes"] {
            XCTAssertTrue(TestData.gameData.gemNames.contains(g), g)
        }
    }

    func testTradePriceIsMedianPerSeller() throws {
        func listing(_ i: Int, _ seller: String, _ d: Double?) -> TradeListing {
            TradeListing(id: "\(i)", amount: 1, currency: "x", indexed: nil, itemLevel: nil, seller: seller, divine: d)
        }
        func result(_ l: [TradeListing]) -> TradeResult { TradeResult(queryId: "q", total: 42, listings: l, search: nil, league: "Standard") }
        let p = try XCTUnwrap(RewardPrice(result([listing(0, "a", 0.1), listing(1, "a", 0.1), listing(2, "a", 0.1),
                                                  listing(3, "b", 1), listing(4, "c", 2), listing(5, "d", 3), listing(6, "e", 4)])))
        XCTAssertEqual(p.divine, 2)
        XCTAssertFalse(p.isThin)
        XCTAssertNil(RewardPrice(result([listing(0, "a", nil)])))
    }

    func testRandomUniqueEstimate() throws {
        let base = try XCTUnwrap(TestData.gameData.baseCategories.first { $0.value == "accessory.belt" }).key
        let ring = try XCTUnwrap(TestData.gameData.baseCategories.first { $0.value == "accessory.ring" }).key
        func unique(_ n: String, _ b: String, _ d: Double, _ v: Double) -> NinjaPrice {
            NinjaPrice(name: n, baseType: b, divine: d, volume: v, category: "UniqueAccessories", corrupted: false)
        }
        let prices = [unique("a", base, 0.01, 900), unique("b", base, 0.1, 80), unique("c", base, 50, 5), unique("d", ring, 300, 900)]
        let e = try XCTUnwrap(RandomUnique.estimate(name: "Unique Belt", prices: prices, data: TestData.gameData))
        XCTAssertEqual(e.divine, 0.01)
        XCTAssertEqual(e.source, .estimate(upTo: 50))
        XCTAssertNil(RandomUnique.estimate(name: "Rare Unique Item", prices: prices, data: TestData.gameData))
        let reward = RemnantReward(id: 0, count: 1, name: "Unique Belt", kind: .random, rect: .zero)
        XCTAssertNil(PricedReward.best(in: [PricedReward(reward: reward, price: e)]), "a random unique is never the pick")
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
                         price: divine.map { RewardPrice(NinjaPrice(name: "r\(id)", baseType: nil, divine: $0, volume: volume, category: "Currency", corrupted: false)) })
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
