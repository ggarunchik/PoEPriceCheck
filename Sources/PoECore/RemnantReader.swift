import CoreGraphics
import Foundation

/// One reward of a Verisium Remnant's "Runeshape Combinations" list.
public struct RemnantReward: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case item       // "3x Exalted Orb"
        case gem        // "Skill Level 20: Skyfall", "Support: Healing Runes": priced on the trade site
        case random     // "Unique Belt", "Rare Unique Item": no single price
    }
    /// Position in the list, top to bottom.
    public let id: Int
    public let count: Int
    public let name: String
    public let kind: Kind
    /// Level a gem reward names, if it does.
    public var gemLevel: Int? = nil
    /// Pixel rect of the text in the capture.
    public let rect: CGRect
}

public struct RemnantList: Sendable, Equatable {
    public let rewards: [RemnantReward]
    /// Union of the reward texts, in capture pixels.
    public let rect: CGRect
    /// The "Runeshape Combinations" title was read too. Without it the rows could belong to another window
    /// (trade listings also say "2x Exalted Orb"), so a readable item tooltip should win.
    public let hasTitle: Bool
}

/// Finds the reward list in the OCR lines of a whole capture. Rewards are right-aligned, one per row, with the
/// runes as icons on the left (which OCR reads as noise or not at all).
public enum RemnantReader {
    // OCR reads the "1" of "1x" as I, l or |, and 0 as O. Noise from the rune icons may come before the count.
    private static let counted = try! NSRegularExpression(pattern: #"(?:^|\s)([0-9OoIl|]{1,3})\s?[xX×]\s+(\S.{2,})$"#)

    public static func read(_ lines: [OCRLine]) -> RemnantList? {
        struct Row { let line: OCRLine; let count: Int; let name: String; let kind: RemnantReward.Kind; var level: Int? = nil }

        let counts = lines.compactMap { l -> Row? in
            guard let (n, name) = countedReward(l.text) else { return nil }
            return Row(line: l, count: n, name: name, kind: TextUtil.normalize(name).hasPrefix("random ") ? .random : .item)
        }
        let hasTitle = lines.contains { isTitle($0.text) }
        let others = lines.compactMap { l -> Row? in
            if let (name, level) = gemReward(l.text) { return Row(line: l, count: 1, name: name, kind: .gem, level: level) }
            guard let (name, kind) = uncountedReward(l.text) else { return nil }
            return Row(line: l, count: 1, name: name, kind: kind)
        }

        // The list's right edge is the one most counted rows share. Without the title at least two rows are
        // needed, so a stray "2x ..." elsewhere on screen isn't taken for a reward list.
        let anchors = counts.isEmpty && hasTitle ? others : counts
        var best: [Row] = []
        for a in anchors {
            let same = anchors.filter { aligned($0.line.rect, a.line.rect) }
            if same.count > best.count { best = same }
        }
        guard let anchor = best.first, best.count >= (hasTitle ? 1 : 2) else { return nil }
        let candidates = counts.isEmpty ? others : counts + others
        let rows = candidates.filter { aligned($0.line.rect, anchor.line.rect) }.sorted { $0.line.rect.midY < $1.line.rect.midY }

        let rewards = rows.enumerated().map { i, r in
            RemnantReward(id: i, count: r.count, name: r.name, kind: r.kind, gemLevel: r.level, rect: r.line.rect)
        }
        return RemnantList(rewards: rewards, rect: rewards.reduce(CGRect.null) { $0.union($1.rect) }, hasTitle: hasTitle)
    }

    static func isTitle(_ s: String) -> Bool {
        TextUtil.similarity(TextUtil.normalize(s), "runeshape combinations") >= 0.8
    }

    private static func aligned(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.maxX - b.maxX) <= max(12, 1.2 * max(a.height, b.height))
    }

    static func countedReward(_ s: String) -> (Int, String)? {
        let t = TextUtil.clean(s)
        let ns = t as NSString
        guard let m = counted.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let name = ns.substring(with: m.range(at: 2))
        guard let n = number(ns.substring(with: m.range(at: 1))), n > 0, name.filter(\.isLetter).count >= 3 else { return nil }
        return (n, name)
    }

    private static let gem = try! NSRegularExpression(pattern: #"(?:^|\s)(?:skill|support)(?:\s+level\s+([0-9OoIl|]{1,2}))?\s*[:;.]\s*(\S.{2,})$"#,
                                                      options: .caseInsensitive)

    /// "Skill Level 20: Skyfall" -> ("Skyfall", 20); "Support: Healing Runes" -> ("Healing Runes", nil).
    static func gemReward(_ s: String) -> (String, Int?)? {
        let t = TextUtil.clean(s)
        let ns = t as NSString
        guard let m = gem.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let level = m.range(at: 1).location == NSNotFound ? nil : number(ns.substring(with: m.range(at: 1)))
        return (ns.substring(with: m.range(at: 2)), level)
    }

    /// Digits with the letters OCR takes them for.
    private static func number(_ s: String) -> Int? {
        Int(String(s.map { c -> Character in
            switch c {
            case "O", "o": return "0"
            case "I", "l", "|": return "1"
            default: return c
            }
        }))
    }

    /// Item classes a random unique reward can name ("Unique Two Hand Mace").
    private static let uniqueClasses: Set<String> = ItemParser.poe2ItemClasses.union(["item", "armour", "weapon", "flask", "jewellery"])

    static func uncountedReward(_ s: String) -> (String, RemnantReward.Kind)? {
        let t = TextUtil.clean(s)
        let n = TextUtil.normalize(t)
        for prefix in ["rare unique ", "unique "] where n.hasPrefix(prefix) {
            if uniqueClasses.contains(String(n.dropFirst(prefix.count))) { return (t, .random) }
        }
        return nil
    }
}

/// Price of one unit of a reward.
public struct RewardPrice: Sendable, Equatable {
    public enum Source: Sendable, Equatable {
        case ninja
        /// Median of the cheapest listings on the trade site.
        case trade(listed: Int, url: URL)
        /// A random unique of a type: `divine` is a typical one, `upTo` the most expensive that could drop.
        case estimate(upTo: Double)
    }
    public let divine: Double
    public let source: Source
    /// Rests on few trades or listings.
    public let isThin: Bool

    public init(divine: Double, source: Source, isThin: Bool) {
        self.divine = divine
        self.source = source
        self.isThin = isThin
    }

    public init(_ p: NinjaPrice) { self.init(divine: p.divine, source: .ninja, isThin: p.isThin) }

    /// nil when nothing listed has a price that converts to Divine Orbs. One listing per seller, so somebody
    /// listing ten of them doesn't set the price alone.
    public init?(_ r: TradeResult) {
        var sellers = Set<String>()
        let prices = r.listings.filter { l in l.seller.map { sellers.insert($0).inserted } ?? true }.compactMap(\.divine).sorted()
        guard !prices.isEmpty else { return nil }
        self.init(divine: prices[(prices.count - 1) / 2], source: .trade(listed: r.total, url: r.webURL), isThin: prices.count < 4)
    }

    public var isEstimate: Bool { if case .estimate = source { return true }; return false }
}

/// A reward with its market price.
public struct PricedReward: Sendable, Equatable, Identifiable {
    public let reward: RemnantReward
    public var price: RewardPrice?
    /// Still being looked up on the trade site.
    public var pending = false
    public var id: Int { reward.id }
    /// Value of the whole stack in Divine Orbs.
    public var total: Double? { price.map { $0.divine * Double(reward.count) } }

    public init(reward: RemnantReward, price: RewardPrice?, pending: Bool = false) {
        self.reward = reward
        self.price = price
        self.pending = pending
    }

    /// Most valuable stack first; rewards without a price last, in list order.
    public static func ranked(_ rows: [PricedReward]) -> [PricedReward] {
        rows.sorted { a, b in
            switch (a.total, b.total) {
            case let (x?, y?): return x != y ? x > y : a.id < b.id
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.id < b.id
            }
        }
    }

    /// The reward to point at: the most valuable one with a well-founded price, else any known item's price.
    /// Never a random unique.
    public static func best(in ranked: [PricedReward]) -> PricedReward? {
        let known = ranked.filter { $0.price.map { !$0.isEstimate } ?? false }
        return known.first { $0.price?.isThin == false } ?? known.first
    }
}

/// Which uniques "Unique Belt" and the like can turn into.
public enum RandomUnique {
    private static let categories: [String: [String]] = [
        "belt": ["accessory.belt"], "ring": ["accessory.ring"], "amulet": ["accessory.amulet"],
        "jewellery": ["accessory.belt", "accessory.ring", "accessory.amulet"],
        "body armour": ["armour.chest"], "helmet": ["armour.helmet"], "gloves": ["armour.gloves"], "boots": ["armour.boots"],
        "shield": ["armour.shield"], "buckler": ["armour.buckler"], "focus": ["armour.focus"], "quiver": ["armour.quiver"],
        "one hand mace": ["weapon.onemace"], "two hand mace": ["weapon.twomace"], "one hand sword": ["weapon.onesword"],
        "two hand sword": ["weapon.twosword"], "sword": ["weapon.onesword", "weapon.twosword"], "dagger": ["weapon.dagger"],
        "spear": ["weapon.spear"], "bow": ["weapon.bow"], "crossbow": ["weapon.crossbow"], "quarterstaff": ["weapon.warstaff"],
        "staff": ["weapon.staff"], "wand": ["weapon.wand"], "sceptre": ["weapon.sceptre"], "talisman": ["weapon.talisman"],
        "flail": ["weapon.flail"], "jewel": ["jewel"],
    ]

    /// The typical price is the median weighted by listings: common uniques are listed most, so that is roughly
    /// what a random one is worth. The true drop odds aren't known.
    public static func estimate(name: String, prices: [NinjaPrice], data: GameData) -> RewardPrice? {
        let type = TextUtil.normalize(name).replacingOccurrences(of: "rare unique ", with: "").replacingOccurrences(of: "unique ", with: "")
        guard let cats = categories[type] ?? closest(type) else { return nil }
        let pool = prices.filter { p in
            p.category.hasPrefix("Unique") && !p.corrupted && (p.volume ?? 0) >= 1
                && p.baseType.flatMap { data.category(forBase: $0) }.map(cats.contains) == true
        }.sorted { $0.divine < $1.divine }
        guard let top = pool.last, pool.count >= 2 else { return nil }
        let half = pool.reduce(0) { $0 + ($1.volume ?? 0) } / 2
        var seen = 0.0
        for p in pool {
            seen += p.volume ?? 0
            if seen >= half { return RewardPrice(divine: p.divine, source: .estimate(upTo: top.divine), isThin: true) }
        }
        return nil
    }

    private static func closest(_ type: String) -> [String]? {
        NinjaClient.closest(type, in: Array(categories.keys)).flatMap { categories[$0] }
    }
}

extension NinjaClient {
    /// Price for a name read from the screen, forgiving OCR typos. Numbers must match exactly
    /// ("Uncut Spirit Gem (Level 19)" isn't level 18), and a near tie between two items gives no price.
    public func lookupFuzzy(name: String) -> NinjaPrice? {
        if let p = lookup(name: name, baseType: nil, corrupted: false) { return p }
        guard let snap = snapshot else { return nil }
        let n = TextUtil.normalize(name)
        // The currency prices are quoted in may be missing from its own list.
        let known: [String: Double] = ["divine orb": 1, "exalted orb": snap.exaltedPerDivine > 0 ? 1 / snap.exaltedPerDivine : 0]
        if let d = known[n], d > 0 {
            return NinjaPrice(name: name, baseType: nil, divine: d, volume: 1_000_000, category: "Currency", corrupted: false)
        }
        guard let hit = Self.closest(n, in: snap.prices.map { TextUtil.normalize($0.name) }) else { return nil }
        return lookup(name: hit, baseType: nil, corrupted: false)
    }

    public static func closest(_ n: String, in names: [String]) -> String? {
        let digits = n.filter(\.isNumber)
        var best: (name: String, score: Double)?
        var second = 0.0
        for k in Set(names) where abs(k.count - n.count) <= 3 && k.filter(\.isNumber) == digits {
            let s = TextUtil.similarity(n, k)
            if s > (best?.score ?? 0) {
                second = best?.score ?? 0
                best = (k, s)
            } else {
                second = max(second, s)
            }
        }
        guard let best, best.score >= 0.88, best.score - second >= 0.03 else { return nil }
        return best.name
    }
}
