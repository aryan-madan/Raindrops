import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

actor Lens {
    private let root: URL
    private let file: URL
    private var cache: [UUID: String]
    private var live: Set<UUID> = []

    init(root: URL) {
        self.root = root
        file = root.appendingPathComponent("index.json")
        cache = (try? JSONDecoder().decode([UUID: String].self, from: Data(contentsOf: file))) ?? [:]
    }

    func prune(_ keep: Set<UUID>) -> [UUID: String] {
        live = keep
        let count = cache.count
        cache = cache.filter { keep.contains($0.key) }
        if cache.count != count { save() }
        return cache
    }

    func read(_ blob: Blob) async -> String {
        let source = root.appendingPathComponent("Files").appendingPathComponent(blob.id.uuidString)
        let type = UTType(filenameExtension: URL(fileURLWithPath: blob.name).pathExtension)
        var text = ""
        if type?.conforms(to: .pdf) == true {
            text = document(source)
        } else if type?.conforms(to: .text) == true {
            text = plain(source)
        } else if let image = load(source) {
            text = see(image)
        } else if let data = await Thumbnail.stored(source.path, name: blob.name),
                  let image = NSBitmapImageRep(data: data)?.cgImage {
            text = see(image)
        }
        if live.contains(blob.id) {
            cache[blob.id] = text
            save()
        }
        return text
    }

    private func load(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2400
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private func see(_ image: CGImage) -> String {
        let reader = VNRecognizeTextRequest()
        reader.recognitionLevel = .accurate
        reader.automaticallyDetectsLanguage = true
        let classifier = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try? handler.perform([reader])
        try? handler.perform([classifier])
        let lines = reader.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
        let labels = classifier.results?
            .filter { $0.hasMinimumRecall(0.01, forPrecision: 0.8) }
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ") } ?? []
        return (labels + lines).joined(separator: "\n")
    }

    private func document(_ url: URL) -> String {
        guard let pdf = PDFDocument(url: url) else { return "" }
        var text = ""
        for number in 0..<min(pdf.pageCount, 30) {
            guard let page = pdf.page(at: number) else { continue }
            let string = page.string ?? ""
            if string.trimmingCharacters(in: .whitespacesAndNewlines).count > 20 {
                text += string + "\n"
            } else if let image = page.thumbnail(of: NSSize(width: 1800, height: 1800), for: .mediaBox).cgImage(forProposedRect: nil, context: nil, hints: nil) {
                text += see(image) + "\n"
            }
        }
        return String(text.prefix(50000))
    }

    private func plain(_ url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 50000)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private func save() {
        try? JSONEncoder().encode(cache).write(to: file, options: .atomic)
    }
}
