import SwiftUI
import ImageIO
import UIKit

/// The photo at the top of a lottery card (owner, 2026-09-25: "are we not
/// able to get images for these?"). The listing's own photo where the agency
/// publishes one (SF DAHLIA, Access Housing LA, Doorway, NYC Housing Connect
/// since 2026-11-17); otherwise the street at its address from Apple Look
/// Around, the same picture the building cards use (Miami's lease-ups). No
/// photo and no place: no header.
struct LotteryPhoto: View {
    let key: String
    var url: URL? = nil
    var lat: Double? = nil
    var lng: Double? = nil
    /// The lottery's whole photo set, lead first (Housing Connect, 2026-11-18:
    /// "doesn't housing connect have multiple photos for these?"). Two or
    /// more swipe like a re-rental card's, with page dots.
    var urls: [URL] = []
    @State private var image: UIImage?
    /// The agency photo would not load: show the street instead of a blank.
    @State private var failed = false
    @State private var page = 0

    var body: some View {
        // The photos still on their server; the lead is the first of them.
        let urls = GonePhotos.shared.live(self.urls)
        let url = urls.first ?? self.url.flatMap { GonePhotos.shared.has($0) ? nil : $0 }
        if urls.count > 1 {
            TabView(selection: $page) {
                ForEach(Array(urls.enumerated()), id: \.offset) { i, u in
                    LotteryPhotoPage(url: u).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .background(ImagePlaceholder())
            .task(id: urls) { RemotePhotos.shared.prefetch(Array(urls.dropFirst())) }
            .frame(height: 190).frame(maxWidth: .infinity).clipped().contentShape(Rectangle())
            .onChange(of: page) { _, i in
                if i == 1 { Analytics.shared.track("lottery_photos_swipe", ["key": key, "photos": urls.count]) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "Photo \(page + 1) of \(urls.count)"))
            .accessibilityAdjustableAction { dir in
                page = dir == .increment ? min(page + 1, urls.count - 1) : max(page - 1, 0)
            }
            .accessibilityIdentifier("lottery-photo")
        } else if let url, !(failed && lat != nil && lng != nil) {
            ZStack {
                ImagePlaceholder()
                if let image { FillImage(image: image) }
            }
            .frame(height: 190).frame(maxWidth: .infinity).clipped().contentShape(Rectangle())
            .task(id: url) {
                image = await RemotePhotos.shared.image(url)
                failed = image == nil
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Photo of the building")
            .accessibilityIdentifier("lottery-photo")
        } else if let lat, let lng {
            BuildingImage(building: Building(bbl: "lot-\(key)", b: "", a: "", z: nil, lat: lat, lng: lng))
                .frame(height: 190).frame(maxWidth: .infinity).clipped().contentShape(Rectangle())
                .accessibilityElement(children: .ignore).accessibilityLabel("Photo of the building")
            .accessibilityIdentifier("lottery-photo")
        }
    }
}

/// One page of a lottery's photo set, loaded when it is first shown.
private struct LotteryPhotoPage: View {
    let url: URL
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            ImagePlaceholder()
            if let shown = image ?? RemotePhotos.shared.cached(url) { FillImage(image: shown) }
        }
        .task(id: url) { image = await RemotePhotos.shared.image(url) }
    }
}

/// Listing photos from the agencies' buckets, shrunk on the way in: some are
/// 4 MB originals, and a card needs ~900 px. Decoded off the main thread and
/// kept in memory for the session.
///
/// Not an actor any more (2026-10-02): an actor runs one call at a time, so a
/// screen of cards decoded its photos one after another on a single core.
/// NSCache is thread-safe, and each call owns its own data, so the fetches
/// and the ImageIO decodes now run side by side across the cores.
final class RemotePhotos: @unchecked Sendable {
    static let shared = RemotePhotos()
    /// Decoded photos, priced by their bytes: ~60 MB, room for every card's
    /// gallery in a session (215 re-rental photos on 2026-11-18). A count
    /// limit of 120 evicted photos the list scrolled back to, and they loaded
    /// again from the network (owner, 2026-11-18: "some of the images don't
    /// load until late").
    private let cache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.totalCostLimit = 60 * 1024 * 1024
        return c
    }()
    /// Its own disk cache: the shared session's (10 MB) could not hold a
    /// day's photos, so every launch fetched them again.
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024,
                                directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("remote-photos"))
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: cfg)
    }()
    /// One fetch per photo: a card on screen and a prefetch asking for the
    /// same photo share the download.
    private let lock = NSLock()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]

    func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    func image(_ url: URL, maxPixels: Int = 900) async -> UIImage? {
        if let hit = cached(url) { return hit }
        let session = session
        let t: Task<UIImage?, Never> = lock.withLock {
            if let t = inFlight[url] { return t }
            let t = Task<UIImage?, Never>(priority: .userInitiated) {
                let (img, gone) = await Self.load(url, maxPixels: maxPixels, session: session)
                // Told before the photo is handed back, so the views waiting
                // on it draw the street the first time round.
                if gone { await GonePhotos.shared.add(url) }
                return img
            }
            inFlight[url] = t
            return t
        }
        let img = await t.value
        lock.withLock { _ = inFlight.removeValue(forKey: url) }
        if let img { cache.setObject(img, forKey: url as NSURL, cost: img.cost) }
        return img
    }

    /// A photo sharp enough to zoom into, for the full-screen gallery. Read
    /// from the disk cache the card's copy came from, so nothing downloads
    /// twice; only the gallery's last few stay decoded (a 1600 px photo is
    /// ~6 MB in memory, against ~2 MB for a card's).
    private let sharpCache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.countLimit = 4
        return c
    }()

    func sharp(_ url: URL) async -> UIImage? {
        if let hit = sharpCache.object(forKey: url as NSURL) { return hit }
        let img = await Self.load(url, maxPixels: 2400, session: session).image
        if let img { sharpCache.setObject(img, forKey: url as NSURL) }
        return img
    }

    /// Start loading a card's other photos as soon as the card is built, so
    /// swiping to them finds them ready instead of blank.
    func prefetch(_ urls: [URL]) {
        for u in urls where cached(u) == nil {
            Task(priority: .utility) { _ = await self.image(u) }
        }
    }

    /// The photo, or whether its server says there is none (see `isGone`).
    private static func load(_ url: URL, maxPixels: Int, session: URLSession) async -> (image: UIImage?, gone: Bool) {
        let req = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 20)
        // No answer at all (offline, a timeout): nothing is known about the photo.
        guard let (data, resp) = try? await session.data(for: req), let status = (resp as? HTTPURLResponse)?.statusCode else { return (nil, false) }
        var image: UIImage?
        if status == 200, let src = CGImageSourceCreateWithData(data as CFData, nil) {
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceShouldCacheImmediately: true,
                                         kCGImageSourceThumbnailMaxPixelSize: maxPixels]
            image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary).map { UIImage(cgImage: $0) }
        }
        return (image, isGone(status: status, decoded: image != nil))
    }

    /// Whether a server's answer means the photo is not there and asking
    /// again will not help: a 404 and its kin, or a page where the picture
    /// should be. A busy or broken server (429, 5xx) may have it next time.
    static func isGone(status: Int, decoded: Bool) -> Bool {
        switch status {
        case 200: !decoded
        case 408, 429: false
        case 400..<500: true
        default: false
        }
    }
}

private extension UIImage {
    /// Decoded size in bytes, the NSCache cost.
    var cost: Int { cgImage.map { $0.bytesPerRow * $0.height } ?? 1 }
}

/// The listing photos their own servers no longer have (owner, 2026-12-07:
/// "do you know why the first apartment doesn't show a photo?"). A voucher
/// listing's one photo was a 404 at AffordableHousing.com: its card fell back
/// to the street, its page showed the grey placeholder, and a tap opened an
/// empty gallery. About one listing in forty had a dead lead photo that day.
///
/// Every card, page and gallery now asks here for the photos that are still
/// there, so a dead one drops out of the set everywhere at once and a listing
/// left with none shows the street at its address.
@MainActor @Observable final class GonePhotos {
    static let shared = GonePhotos()
    private(set) var urls: Set<URL> = []
    /// `--photos-gone`: no agency photo is there, for the UI tests.
    private let all: Bool

    init(all: Bool = CommandLine.arguments.contains("--photos-gone")) { self.all = all }

    func add(_ url: URL) { if !urls.contains(url) { urls.insert(url) } }
    func has(_ url: URL) -> Bool { all || urls.contains(url) }
    /// The photos of a set that are still there, in order.
    func live(_ list: [URL]) -> [URL] { all ? [] : (urls.isEmpty ? list : list.filter { !urls.contains($0) }) }
    /// The same for a set with a sharper copy of each photo, kept in step.
    func live(_ list: [URL], sharp: [URL?]) -> (urls: [URL], sharp: [URL?]) {
        guard sharp.count == list.count else { return (live(list), []) }
        let kept = list.indices.filter { !has(list[$0]) }
        return (kept.map { list[$0] }, kept.map { sharp[$0] })
    }
}

/// A remote photo through RemotePhotos — downsampled, decoded off the main
/// thread, cached — in place of AsyncImage, which decodes the full-size file
/// at draw time and keeps no cache (2026-10-02).
struct RemoteImage: View {
    let url: URL
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            // A prefetched photo shows on the first frame, not after a task hop.
            if let shown = image ?? RemotePhotos.shared.cached(url) { FillImage(image: shown) }
        }
        .task(id: url) { image = await RemotePhotos.shared.image(url) }
    }
}
