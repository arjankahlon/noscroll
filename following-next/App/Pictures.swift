import ImageIO
import SwiftUI
import UIKit

/// Pictures from Instagram or saved files: decoded off the main thread at the size they're shown,
/// kept in memory and on disk, and tried again when the signal is back.
@MainActor
final class Pictures {
    static let shared = Pictures()
    private let memory = NSCache<NSString, UIImage>()
    private var running: [String: Task<UIImage?, Never>] = [:]
    let net: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 300 << 20)
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.timeoutIntervalForRequest = 25
        c.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: c)
    }()
    /// Pictures that have to be there with no signal: the story row's. iOS never clears these.
    nonisolated private static let kept: URL = {
        let u = Places.file("row-pictures")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    /// By the picture's own name: the rest of its address changes each time Instagram sends it.
    nonisolated private static func place(_ u: URL) -> URL { kept.appendingPathComponent(u.lastPathComponent) }
    private var keeping = false

    /// Saves the ones not saved yet and deletes the ones no longer wanted. Stops when the signal goes;
    /// the next call carries on.
    func keep(_ urls: [URL]) async {
        guard !keeping, !urls.isEmpty else { return }
        keeping = true
        defer { keeping = false }
        let names = Set(urls.map(\.lastPathComponent)), net = net
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            let have = Set((try? fm.contentsOfDirectory(atPath: Pictures.kept.path)) ?? [])
            for n in have.subtracting(names) { try? fm.removeItem(at: Pictures.kept.appendingPathComponent(n)) }
            var missing = Dictionary(urls.map { ($0.lastPathComponent, $0) }, uniquingKeysWith: { a, _ in a }).values.filter { !have.contains($0.lastPathComponent) }
            while !missing.isEmpty {
                let few = missing.suffix(6)
                missing.removeLast(few.count)
                let got = await withTaskGroup(of: Bool.self) { g in
                    for u in few { g.addTask {
                        guard let (d, r) = try? await net.data(from: u) else { return false }
                        if (r as? HTTPURLResponse)?.statusCode == 200, !d.isEmpty { try? d.write(to: Pictures.place(u), options: .atomic) }
                        return true
                    } }
                    return await g.reduce(false) { $0 || $1 }
                }
                if !got { return }
            }
        }.value
    }
    private init() { memory.totalCostLimit = 180 << 20 }

    private static func key(_ url: URL, _ size: CGFloat) -> String { url.path + "|\(Int(size))" }
    func cached(_ url: URL, _ size: CGFloat) -> UIImage? { memory.object(forKey: Self.key(url, size) as NSString) }

    /// size: the longest side it's shown at, in points.
    func load(_ url: URL, _ size: CGFloat) async -> UIImage? {
        let k = Self.key(url, size)
        if let i = memory.object(forKey: k as NSString) { return i }
        if let t = running[k] { return await t.value }
        let px = size * UIScreen.main.scale, net = net
        let t = Task.detached(priority: .userInitiated) { () -> UIImage? in
            var data: Data?
            if url.isFileURL { data = try? Data(contentsOf: url) }
            else if let d = try? Data(contentsOf: Pictures.place(url)) { data = d }
            else if let (d, r) = try? await net.data(from: url), (r as? HTTPURLResponse)?.statusCode == 200 { data = d }
            guard let data else { return nil }
            return Pictures.decode(data, px)
        }
        running[k] = t
        let img = await t.value
        running[k] = nil
        if let img { memory.setObject(img, forKey: k as NSString, cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4)) }
        return img
    }
    func prefetch(_ urls: [URL], _ size: CGFloat) { for u in urls { Task { _ = await load(u, size) } } }

    nonisolated static func decode(_ d: Data, _ px: CGFloat) -> UIImage? {
        guard let s = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let c = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: px] as CFDictionary) else { return nil }
        return UIImage(cgImage: c)
    }
}

/// A picture that keeps trying while it's on screen.
struct Pic: View {
    let url: URL?
    let size: CGFloat
    var fill = true
    var spinner = false
    var loaded: () -> Void = {}
    @State private var shown: (URL, UIImage)?

    init(_ url: URL?, size: CGFloat, fill: Bool = true, spinner: Bool = false, loaded: @escaping () -> Void = {}) {
        self.url = url; self.size = size; self.fill = fill; self.spinner = spinner; self.loaded = loaded
    }
    init(_ address: String, size: CGFloat, fill: Bool = true) { self.init(URL(string: address), size: size, fill: fill) }

    var body: some View {
        let img = shown.flatMap { $0.0 == url ? $0.1 : nil } ?? url.flatMap { Pictures.shared.cached($0, size) }
        ZStack {
            if let img { Image(uiImage: img).resizable().aspectRatio(contentMode: fill ? .fill : .fit) }
            else { Color(.secondarySystemFill); if spinner { ProgressView().tint(.white) } }
        }
        .task(id: url) {
            guard let url else { return }
            var wait = 1.0
            while !Task.isCancelled {
                if let i = await Pictures.shared.load(url, size) { shown = (url, i); loaded(); return }
                try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
                wait = min(8, wait * 2)
            }
        }
    }
}

struct Face: View {
    let url: URL?; let size: CGFloat
    init(_ address: String, _ size: CGFloat) { url = URL(string: address); self.size = size }
    init(_ url: URL?, _ size: CGFloat) { self.url = url; self.size = size }
    var body: some View { Pic(url, size: size).frame(width: size, height: size).clipShape(Circle()) }
}
