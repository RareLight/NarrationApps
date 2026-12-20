import Foundation
import Synchronization

/// Private extraction evidence, not an estimate of audio duration or model quality.
public struct ArticleDuplicateEvidence: Codable, Sendable, Equatable {
    public let title: String
    public let readableCharacters: Int
    public let readable: Bool

    init(entry: ReadingListEntry, review: ReviewedSource?) {
        title = review?.document?.article.title ?? entry.title
        readable = review?.issue == nil && review?.narration?.chunks.isEmpty == false
        readableCharacters = review?.document?.article.blocks.filter {
            [.paragraph, .listItem, .quote].contains($0.kind) && $0.imageURL == nil
        }.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).joined(separator: " ").count } ?? 0
    }
}

/// Match exact normalized titles within the original website, or the same source URL.
/// Save/publication dates rank comparable copies; they never form part of a match.
enum ArticleDuplicates {
    static func title(_ text: String) -> String? {
        let value = text.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !value.isEmpty, !["untitled", "untitled article", "saved fixture"].contains(value) else { return nil }
        return value
    }
    static func host(_ host: String?) -> String? {
        guard var value = host?.lowercased(), !value.isEmpty else { return nil }
        while value.hasSuffix(".") { value.removeLast() }
        if value.hasPrefix("www.") { value.removeFirst(4) }
        return value
    }
    static func source(_ url: URL) -> String {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.fragment = nil
        return parts?.url?.absoluteString ?? url.absoluteString
    }
    struct SiteTitle: Hashable {
        let host: String
        let title: String
        init?(_ text: String, host: String?) {
            guard let site = ArticleDuplicates.host(host), let headline = ArticleDuplicates.title(text) else { return nil }
            self.host = site
            self.title = headline
        }
    }
    static func matches(title a: String, host ah: String?, title b: String, host bh: String?) -> Bool {
        guard let key = SiteTitle(a, host: ah) else { return false }
        return key == SiteTitle(b, host: bh)
    }
    static func keys(_ entry: ReadingListEntry, evidence: ArticleDuplicateEvidence?) -> Set<String> {
        var keys: Set<String> = ["url:" + source(entry.url)]
        for text in [entry.title, evidence?.title].compactMap({ $0 }) {
            if let key = SiteTitle(text, host: entry.url.host) { keys.insert("title:" + key.host + "\n" + key.title) }
        }
        return keys
    }
    static func groups(_ entries: [ReadingListEntry], evidence: [String: ArticleDuplicateEvidence]) -> [[ReadingListEntry]] {
        // Union by either key; an extracted headline can bridge different Reading List titles.
        var parent = Array(entries.indices), owners: [String: Int] = [:]
        func root(_ i: Int) -> Int { var i = i; while parent[i] != i { i = parent[i] }; return i }
        for (i, entry) in entries.enumerated() {
            for key in keys(entry, evidence: evidence[entry.id]) {
                if let owner = owners[key] { parent[root(i)] = root(owner) }
                else { owners[key] = i }
            }
        }
        var groups: [[ReadingListEntry]] = [], indexes: [Int: Int] = [:]
        for (i, entry) in entries.enumerated() {
            let key = root(i)
            if let index = indexes[key] { groups[index].append(entry) }
            else { indexes[key] = groups.count; groups.append([entry]) }
        }
        return groups
    }
    static func winner(_ entries: [ReadingListEntry], evidence: [String: ArticleDuplicateEvidence]) -> ReadingListEntry? {
        guard entries.allSatisfy({ evidence[$0.id] != nil }) else { return nil }
        let readable = entries.filter { evidence[$0.id]?.readable == true }
        let longest = readable.map { evidence[$0.id]!.readableCharacters }.max() ?? 0
        // Within 5% of the fullest text, recency wins. Tiny extraction differences
        // should not outweigh a newer save of substantially identical prose.
        return readable.filter { Double(evidence[$0.id]!.readableCharacters) >= Double(longest) * 0.95 }
            .sorted {
                if $0.addedAt != $1.addedAt { return ($0.addedAt ?? .distantPast) > ($1.addedAt ?? .distantPast) }
                return $0.id < $1.id
            }.first
    }
}

/// One index per admission run or presentation model. Only identity, title
/// and ranking metadata survive between calls. A changed headline can split
/// an old component as well as connecting a new one.
public final class ReadingListDuplicateIndex: Sendable {
    private let state = Mutex(State())
    public init() {}

    public func statuses(for catalog: ReadingListCatalog) -> (groups: [String: String], inactive: Set<String>) {
        state.withLock {
            $0.update(catalog.entries, catalog.duplicateEvidence ?? [:], onIndex: {})
            return ($0.groups, $0.inactive)
        }
    }

    func group(for entry: ReadingListEntry, entries: [ReadingListEntry], evidence: [String: ArticleDuplicateEvidence],
               onIndex: () -> Void = {}) -> [ReadingListEntry] {
        state.withLock {
            $0.update(entries, evidence, onIndex: onIndex)
            guard let offsets = $0.members[entry.id] else { return [entry] }
            return offsets.map { entries[$0] }
        }
    }

    private struct State {
        var entries: [ReadingListEntry] = []
        var evidence: [String: ArticleDuplicateEvidence] = [:]
        var keys: [Int: Set<String>] = [:]
        var owners: [String: Set<Int>] = [:]
        var members: [String: [Int]] = [:]
        var groups: [String: String] = [:]
        var inactive = Set<String>()

        mutating func update(_ rows: [ReadingListEntry], _ next: [String: ArticleDuplicateEvidence], onIndex: () -> Void) {
            let rebuild = entries != rows
            if rebuild { self = State(); entries = rows }
            var pending = Set<Int>()
            for (i, row) in rows.enumerated() where rebuild || evidence[row.id] != next[row.id] {
                onIndex()
                pending.insert(i)
                if let previous = members[row.id] { pending.formUnion(previous) }
                let replacement = ArticleDuplicates.keys(row, evidence: next[row.id])
                for key in keys[i] ?? [] {
                    owners[key]?.remove(i)
                    if owners[key]?.isEmpty == true { owners[key] = nil }
                }
                keys[i] = replacement
                for key in replacement { owners[key, default: []].insert(i) }
            }
            evidence = next
            while let start = pending.first {
                var indices = [start], visited: Set<Int> = [start], scanned = Set<String>()
                var cursor = 0
                while cursor < indices.count {
                    let index = indices[cursor]
                    cursor += 1
                    for key in keys[index] ?? [] where scanned.insert(key).inserted {
                        for neighbor in owners[key] ?? [] where visited.insert(neighbor).inserted {
                            indices.append(neighbor)
                        }
                    }
                }
                pending.subtract(visited)
                indices.sort()
                let entries = indices.map { rows[$0] }
                let grouped = indices.count > 1
                let winner = grouped ? ArticleDuplicates.winner(entries, evidence: next) : nil
                for row in entries {
                    members[row.id] = grouped ? indices : nil
                    groups[row.id] = grouped ? entries[0].id : nil
                    if let winner, winner.id != row.id { inactive.insert(row.id) }
                    else { inactive.remove(row.id) }
                }
            }
        }
    }
}
