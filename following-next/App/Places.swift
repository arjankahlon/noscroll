import Foundation

/// Where the app keeps its files.
enum Places {
    static let base: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Following", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static func file(_ n: String) -> URL { base.appendingPathComponent(n) }
}
