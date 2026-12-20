/// A small least-recently-used cache of translations.
///
/// While someone types, the same prefixes come back constantly (typing, then
/// deleting a word, then retyping it), so caching saves most provider calls.
public actor TranslationCache {
    private struct Key: Hashable {
        let text: String
        let pair: LanguagePair
    }

    private let capacity: Int
    private var storage: [Key: String] = [:]
    private var order: [Key] = []

    public init(capacity: Int = 256) {
        precondition(capacity > 0, "capacity must be positive")
        self.capacity = capacity
    }

    public func value(for text: String, pair: LanguagePair) -> String? {
        let key = Key(text: text, pair: pair)
        guard let value = storage[key] else { return nil }
        touch(key)
        return value
    }

    public func insert(_ translation: String, for text: String, pair: LanguagePair) {
        let key = Key(text: text, pair: pair)
        storage[key] = translation
        touch(key)
        while order.count > capacity {
            storage.removeValue(forKey: order.removeFirst())
        }
    }

    public func removeAll() {
        storage.removeAll()
        order.removeAll()
    }

    public var count: Int { storage.count }

    private func touch(_ key: Key) {
        if let index = order.firstIndex(of: key) {
            order.remove(at: index)
        }
        order.append(key)
    }
}
