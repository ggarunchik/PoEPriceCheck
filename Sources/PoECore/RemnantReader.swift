import CoreGraphics
import Foundation

/// One reward of a Verisium Remnant's "Runeshape Combinations" list.
public struct RemnantReward: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case item       // "3x Exalted Orb"
        case skill      // "Skill: Rain of Blades": can't be traded
        case random     // "Unique Belt", "Rare Unique Item": no single price
    }
    /// Position in the list, top to bottom.
    public let id: Int
    public let count: Int
    public let name: String
    public let kind: Kind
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
        struct Row { let line: OCRLine; let count: Int; let name: String; let kind: RemnantReward.Kind }

        let counts = lines.compactMap { l -> Row? in
            guard let (n, name) = countedReward(l.text) else { return nil }
            return Row(line: l, count: n, name: name, kind: TextUtil.normalize(name).hasPrefix("random ") ? .random : .item)
        }
        let hasTitle = lines.contains { isTitle($0.text) }
        let others = lines.compactMap { l -> Row? in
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
            RemnantReward(id: i, count: r.count, name: r.name, kind: r.kind, rect: r.line.rect)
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
        let digits = String(ns.substring(with: m.range(at: 1)).map { c -> Character in
            switch c {
            case "O", "o": return "0"
            case "I", "l", "|": return "1"
            default: return c
            }
        })
        let name = ns.substring(with: m.range(at: 2))
        guard let n = Int(digits), n > 0, name.filter(\.isLetter).count >= 3 else { return nil }
        return (n, name)
    }

    /// Item classes a random unique reward can name ("Unique Two Hand Mace").
    private static let uniqueClasses: Set<String> = ItemParser.poe2ItemClasses.union(["item", "armour", "weapon", "flask", "jewellery"])

    static func uncountedReward(_ s: String) -> (String, RemnantReward.Kind)? {
        let t = TextUtil.clean(s)
        let n = TextUtil.normalize(t)
        // "Skill: Rain of Blades", "Skill Level 20: ...", "Support: Healing Runes"
        if t.contains(":"), n.hasPrefix("skill ") || n.hasPrefix("support ") { return (t, .skill) }
        for prefix in ["rare unique ", "unique "] where n.hasPrefix(prefix) {
            if uniqueClasses.contains(String(n.dropFirst(prefix.count))) { return (t, .random) }
        }
        return nil
    }
}

/// A reward with its market price.
public struct PricedReward: Sendable, Equatable, Identifiable {
    public let reward: RemnantReward
    public let price: NinjaPrice?
    public var id: Int { reward.id }
    /// Value of the whole stack in Divine Orbs.
    public var total: Double? { price.map { $0.divine * Double(reward.count) } }

    public init(reward: RemnantReward, price: NinjaPrice?) {
        self.reward = reward
        self.price = price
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

    /// The reward to point at: the most valuable one whose price rests on real trading, if there is one.
    public static func best(in ranked: [PricedReward]) -> PricedReward? {
        ranked.first { $0.price.map { !$0.isThin } ?? false } ?? ranked.first { $0.price != nil }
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

    static func closest(_ n: String, in names: [String]) -> String? {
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
