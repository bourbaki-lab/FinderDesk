import AppKit
import AVFoundation
import ImageIO
import PDFKit
import QuickLookThumbnailing

// NSTableView asks only for visible rows. Bound Quick Look work as the user
// scrolls, and drop replies for cells which have since been reused.
final class Thumbnails {
    static let shared = Thumbnails()

    private final class Ticket {
        let id = UUID()
        let key: NSString
        let file: FileRow
        let request: QLThumbnailGenerator.Request
        let apply: (NSImage) -> Void
        var fallback: Task<Void, Never>?

        init(_ file: FileRow, scale: CGFloat, key: NSString, apply: @escaping (NSImage) -> Void) {
            self.key = key
            self.file = file
            self.apply = apply
            request = .init(fileAt: file.url, size: CGSize(width: 72, height: 54), scale: scale, representationTypes: .thumbnail)
            request.iconMode = false
        }
    }

    private let cache = NSCache<NSString, NSImage>()
    private let misses = NSCache<NSString, NSDate>()
    private var waiting = [Ticket]()
    private var active = [UUID: Ticket]()
    private let generator = QLThumbnailGenerator.shared

    private init() {
        cache.countLimit = 320
        cache.totalCostLimit = 32 * 1024 * 1024
        misses.countLimit = 400
    }

    func load(_ file: FileRow, scale: CGFloat, apply: @escaping (NSImage) -> Void) -> UUID? {
        let key = "\(file.url.path)\u{0}\(file.modified?.timeIntervalSince1970 ?? 0):\(file.bytes ?? -1):\(scale)" as NSString
        if let image = cache.object(forKey: key) { apply(image); return nil }
        if let failed = misses.object(forKey: key), failed.timeIntervalSinceNow > -45 { return nil }
        let ticket = Ticket(file, scale: scale, key: key, apply: apply)
        waiting.append(ticket)
        pump()
        return ticket.id
    }

    func cancel(_ id: UUID) {
        waiting.removeAll { $0.id == id }
        if let job = active.removeValue(forKey: id) {
            generator.cancel(job.request)
            job.fallback?.cancel()
            pump()
        }
    }

    func cancelAll() {
        waiting.removeAll()
        for job in active.values {
            generator.cancel(job.request)
            job.fallback?.cancel()
        }
        active.removeAll()
    }

    private func pump() {
        while active.count < 6, !waiting.isEmpty {
            let job = waiting.removeLast()
            active[job.id] = job
            generator.generateBestRepresentation(for: job.request) { [weak self] representation, _ in
                DispatchQueue.main.async {
                    guard let self, self.active[job.id] != nil else { return }
                    if let representation, representation.type != .icon {
                        self.finish(job, image: representation.nsImage)
                    } else {
                        job.fallback = Task.detached(priority: .utility) {
                            let bitmap = await Self.localThumbnail(job.file)
                            guard !Task.isCancelled else { return }
                            await MainActor.run {
                                self.finish(job, image: bitmap.map { NSImage(cgImage: $0, size: .zero) })
                            }
                        }
                    }
                }
            }
        }
    }

    private func finish(_ job: Ticket, image: NSImage?) {
        guard active.removeValue(forKey: job.id) != nil else { return }
        if let image {
            let rep = image.representations.first
            let w = max(1, rep?.pixelsWide ?? Int(image.size.width))
            let h = max(1, rep?.pixelsHigh ?? Int(image.size.height))
            cache.setObject(image, forKey: job.key, cost: w * h * 4)
            job.apply(image)
        } else {
            misses.setObject(NSDate(), forKey: job.key)
        }
        pump()
    }

    private static func localThumbnail(_ file: FileRow) async -> CGImage? {
        guard !Task.isCancelled, let type = file.type else { return nil }
        if type.conforms(to: .image), let source = CGImageSourceCreateWithURL(file.url as CFURL, nil) {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 144]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        if type.conforms(to: .pdf), let page = PDFDocument(url: file.url)?.page(at: 0) {
            let thumb = page.thumbnail(of: CGSize(width: 120, height: 128), for: .cropBox)
            return thumb.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        if type.conforms(to: .movie) {
            let asset = AVURLAsset(url: file.url)
            let duration = (try? await asset.load(.duration).seconds) ?? 0
            guard !Task.isCancelled else { return nil }
            let reader = AVAssetImageGenerator(asset: asset)
            reader.maximumSize = CGSize(width: 144, height: 108)
            reader.appliesPreferredTrackTransform = true
            let seconds = duration.isFinite ? min(1, max(0, duration * 0.15)) : 0
            return try? await reader.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        }
        return nil
    }
}
