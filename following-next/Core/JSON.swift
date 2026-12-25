import Foundation

typealias Obj = [String: Any]

/// Forgiving reads of Instagram's JSON: a missing or odd field is nil, never a crash.
extension Dictionary where Key == String, Value == Any {
    func obj(_ k: String) -> Obj? { self[k] as? Obj }
    func arr(_ k: String) -> [Obj] { (self[k] as? [Any])?.compactMap { $0 as? Obj } ?? [] }
    func str(_ k: String) -> String? {
        if let s = self[k] as? String { return s }
        if let n = self[k] as? NSNumber { return n.stringValue }
        return nil
    }
    func int(_ k: String) -> Int? {
        if let n = self[k] as? NSNumber { return n.intValue }
        if let s = self[k] as? String { return Int(s) }
        return nil
    }
    func double(_ k: String) -> Double? { (self[k] as? NSNumber)?.doubleValue }
    func bool(_ k: String) -> Bool? { (self[k] as? NSNumber)?.boolValue }
}

enum JSONText {
    /// Instagram's answers can start with "for (;;);" and can hold several documents, one per line.
    static func first(_ text: String) -> Obj? {
        var t = Substring(text)
        if t.hasPrefix("for (;;);") { t = t.dropFirst(9) }
        if let whole = parse(t) { return whole }
        guard let line = t.split(separator: "\n", maxSplits: 1).first else { return nil }
        return parse(line)
    }
    private static func parse(_ s: Substring) -> Obj? {
        (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? Obj
    }
    static func string(_ o: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}

/// A Codable value kept in one file, written whole each time (never half a file).
final class JSONFile<T: Codable> {
    let url: URL
    private let queue: DispatchQueue
    init(_ url: URL) { self.url = url; queue = DispatchQueue(label: "following.file." + url.lastPathComponent) }
    func read() -> T? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    /// Encoded and written off the main thread, in order.
    func write(_ value: T) { queue.async { [url] in Self.save(value, url) } }
    func writeNow(_ value: T) { queue.sync { Self.save(value, url) } }
    func flush() { queue.sync {} }
    private static func save(_ value: T, _ url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(value) { try? d.write(to: url, options: .atomic) }
    }
}
