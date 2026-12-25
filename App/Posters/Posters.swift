import AppleArchive
import AppKit
import Compression
import ImageIO
import System
import UniformTypeIdentifiers

/// The full-screen picture shown on the phone when this contact calls.
struct Poster: Sendable, Equatable, Codable {
    var id: String
    var contactID: String
    /// The poster itself: an archive of its picture layers and settings.
    var data: Data
    var metadata: Data?
    /// The small ready-made picture that travels with it, when there is one.
    var preview: Data?
    var used: Date?
}

/// Apple has no public way to read or write posters, so this goes through the private classes the Contacts app uses.
/// Every class and method is looked up first: if an update of macOS removes one, posters are off and the rest works.
enum PosterStore {
    private typealias ClassGet = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
    private typealias Fetch = @convention(c) (AnyObject, Selector, AnyObject, UnsafeMutablePointer<Unmanaged<NSError>?>) -> Unmanaged<NSArray>?
    private typealias Execute = @convention(c) (AnyObject, Selector, AnyObject, UnsafeMutablePointer<Unmanaged<NSError>?>) -> Bool
    private typealias Make = @convention(c) (AnyObject, Selector, NSString, NSData, NSData?, NSData?, NSDate, AnyObject?) -> Unmanaged<AnyObject>?

    private static let make = NSSelectorFromString("initWithIdentifier:posterData:posterMetadata:watchPosterData:lastUsedDate:itemDetails:")
    private static let needs: [(String, [String], [String])] = [
        ("CNContactPosterDataStore", ["xpcStore"], ["executeFetchRequest:error:", "executeCreateRequest:error:", "executeDeleteRequest:error:"]),
        ("CNContactPosterFetchRequest", ["allCurrentPostersRequest", "allPostersRequestForContactIdentifiers:"], []),
        ("CNContactPosterCreateRequest", ["requestToCreatePoster:forContactIdentifier:"], []),
        ("CNContactPosterDeleteRequest", ["requestToDeletePosterForIdentifier:"], []),
        ("CNContactPoster", [], ["initWithIdentifier:posterData:posterMetadata:watchPosterData:lastUsedDate:itemDetails:",
                                 "identifier", "contactIdentifier", "posterData", "posterMetadata", "watchPosterImageData", "lastUsedDate"]),
    ]
    static let available = needs.allSatisfy { name, onClass, onObject in
        guard let c: AnyClass = NSClassFromString(name) else { return false }
        return onClass.allSatisfy { class_getClassMethod(c, NSSelectorFromString($0)) != nil }
            && onObject.allSatisfy { class_getInstanceMethod(c, NSSelectorFromString($0)) != nil }
    }

    private static func type(_ name: String) -> NSObject.Type { NSClassFromString(name) as! NSObject.Type }
    private static func store() throws -> NSObject {
        guard available else { throw Failure(tr("This version of macOS does not offer contact posters.")) }
        guard let s = type("CNContactPosterDataStore").perform(NSSelectorFromString("xpcStore"))?.takeUnretainedValue() as? NSObject else {
            throw Failure(tr("Could not open the poster store."))
        }
        return s
    }

    /// Every contact's current poster, or all posters of the given contacts.
    static func read(_ contacts: [String]? = nil) throws -> [Poster] {
        if contacts?.isEmpty == true { return [] }
        let s = try store(), requests = type("CNContactPosterFetchRequest")
        let request = contacts.map { requests.perform(NSSelectorFromString("allPostersRequestForContactIdentifiers:"), with: $0) }
            ?? requests.perform(NSSelectorFromString("allCurrentPostersRequest"))
        guard let request = request?.takeUnretainedValue() else { throw Failure(tr("Could not read the posters.")) }
        let sel = NSSelectorFromString("executeFetchRequest:error:")
        var error: Unmanaged<NSError>?
        let list = unsafeBitCast(s.method(for: sel), to: Fetch.self)(s, sel, request, &error)?.takeUnretainedValue()
        guard let list else { throw error?.takeUnretainedValue() ?? Failure(tr("Could not read the posters.")) as any Error }
        return list.compactMap { item in
            guard let o = item as? NSObject, let id = o.value(forKey: "identifier") as? String,
                  let contact = o.value(forKey: "contactIdentifier") as? String, let data = o.value(forKey: "posterData") as? Data else { return nil }
            return Poster(id: id, contactID: contact, data: data, metadata: o.value(forKey: "posterMetadata") as? Data,
                          preview: o.value(forKey: "watchPosterImageData") as? Data, used: o.value(forKey: "lastUsedDate") as? Date)
        }
    }

    private static func execute(_ name: String, _ request: AnyObject?) throws {
        guard let request else { throw Failure(tr("Could not save the poster.")) }
        let s = try store(), sel = NSSelectorFromString(name)
        var error: Unmanaged<NSError>?
        guard unsafeBitCast(s.method(for: sel), to: Execute.self)(s, sel, request, &error) else {
            throw error?.takeUnretainedValue() ?? Failure(tr("The system refused to save the poster.")) as any Error
        }
    }

    static func add(_ p: Poster) throws {
        _ = try store()
        let empty = type("CNContactPoster").perform(NSSelectorFromString("alloc"))!.takeUnretainedValue() as! NSObject
        // `init` takes over the allocated object and hands back one reference.
        let poster = unsafeBitCast(empty.method(for: make), to: Make.self)(
            empty, make, p.id as NSString, p.data as NSData, p.metadata as NSData?, p.preview as NSData?, (p.used ?? .now) as NSDate, nil)
        guard let poster = poster?.takeRetainedValue() else { throw Failure(tr("Could not prepare the poster.")) }
        try execute("executeCreateRequest:error:", type("CNContactPosterCreateRequest")
            .perform(NSSelectorFromString("requestToCreatePoster:forContactIdentifier:"), with: poster, with: p.contactID)?.takeUnretainedValue())
    }

    static func remove(_ posterID: String) throws {
        _ = try store()
        try execute("executeDeleteRequest:error:", type("CNContactPosterDeleteRequest")
            .perform(NSSelectorFromString("requestToDeletePosterForIdentifier:"), with: posterID)?.takeUnretainedValue())
    }
}

/// Which part of the picture fills the poster. `x` and `y` are the centre, from the left and the top, 0 to 1.
struct PosterCrop: Equatable, Sendable {
    var zoom = 1.0, x = 0.5, y = 0.5

    /// The visible part of a picture of this size, in its own pixels with the origin at the top left.
    func frame(in size: CGSize) -> CGRect {
        let ratio = PosterImage.size.width / PosterImage.size.height
        var w = min(size.width, size.height * ratio), h = w / ratio
        (w, h) = (w / max(zoom, 1), h / max(zoom, 1))
        return CGRect(x: min(max(x * size.width - w / 2, 0), size.width - w), y: min(max(y * size.height - h / 2, 0), size.height - h), width: w, height: h)
    }
    /// The picture follows the pointer; `shown` is the width of the poster on the screen.
    func dragged(_ by: CGSize, in size: CGSize, shown: Double) -> PosterCrop {
        let scale = frame(in: size).width / shown
        return PosterCrop(zoom: zoom, x: x - by.width * scale / size.width, y: y - by.height * scale / size.height).settled(in: size)
    }
    /// Keeps the centre where the picture still covers the poster, so a drag back answers at once.
    func settled(in size: CGSize) -> PosterCrop {
        let f = frame(in: size)
        return PosterCrop(zoom: zoom, x: f.midX / size.width, y: f.midY / size.height)
    }
}

/// Turns a picture into a poster and a poster back into a picture.
enum PosterImage {
    static let size = CGSize(width: 1284, height: 2778)
    private static let versions = "configuration/versions/0/"
    private static let asset = "00000000-0000-4000-8000-000000000001", configuration = "00000000-0000-4000-8000-000000000002",
                       model = "00000000-0000-4000-8000-000000000003"
    private static let template: (files: [String: Data], metadata: Data)? = {
        guard let url = Bundle.main.url(forResource: "Poster", withExtension: "plist"), let data = try? Data(contentsOf: url),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let files = root["files"] as? [String: Data], let metadata = root["metadata"] as? Data else { return nil }
        return (files, metadata)
    }()

    static func picture(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096] as CFDictionary)
    }

    // MARK: Making one

    static func make(_ picture: CGImage, crop: PosterCrop = PosterCrop(), for contactID: String) throws -> Poster {
        guard let template else { throw Failure(tr("The poster template is missing from the app.")) }
        let full = try draw(picture, crop, size), small = try draw(picture, crop, CGSize(width: 647, height: 1400))
        let photo = try encode(full, .heic, 0.85)
        let ids = [asset, configuration, model].map { ($0, UUID().uuidString) }
        // All identifiers have the same length, so they can be replaced inside the binary files.
        func fresh(_ data: Data) -> Data {
            var data = data
            for (old, new) in ids { while let r = data.range(of: Data(old.utf8)) { data.replaceSubrange(r, with: Data(new.utf8)) } }
            return data
        }
        var files: [String: Data] = [:]
        for (name, data) in template.files { files[name.replacingOccurrences(of: asset, with: ids[0].1)] = fresh(data) }
        let stack = "\(versions)contents/\(ids[0].1)/output.layerStack/"
        func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [String: Double] { ["X": x, "Y": y, "Width": w, "Height": h] }
        let all = rect(0, 0, size.width, size.height), dimensions = ["Width": Double(size.width), "Height": Double(size.height)]
        files[stack + "Contents.json"] = try JSONSerialization.data(withJSONObject: [
            "version": 10,
            "layers": [
                ["frame": all, "filename": "portrait-layer_background.HEIC", "zPosition": 0, "identifier": "background"] as [String: Any],
                ["frame": all, "filename": "portrait-layer_background-backfill.HEIC", "zPosition": -0.5, "identifier": "background-backfill"],
            ],
            "properties": [
                "portraitLayout": ["clockIntersection": 0, "deviceResolution": dimensions, "visibleFrame": all, "timeFrame": rect(132, 2097, 1020, 273),
                                   "clockLayerOrder": "ClockAboveForeground", "inactiveFrame": all, "imageSize": dimensions,
                                   "parallaxPadding": ["Width": 0, "Height": 0]] as [String: Any],
                "settlingEffectEnabled": false, "depthEnabled": false, "clockAreaLuminance": 0.5, "parallaxDisabled": true] as [String: Any],
        ] as [String: Any])
        files[stack + "portrait-layer_background.HEIC"] = photo
        files[stack + "portrait-layer_background-backfill.HEIC"] = photo
        return Poster(id: UUID().uuidString, contactID: contactID, data: Zip.pack(files, folders: ["\(versions)supplements/0/"]),
                      metadata: fresh(template.metadata), preview: try encode(small, .heic, 0.8), used: .now)
    }

    private static func draw(_ picture: CGImage, _ crop: PosterCrop, _ size: CGSize) throws -> CGImage {
        let source = CGSize(width: picture.width, height: picture.height), part = crop.frame(in: source), scale = size.width / part.width
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure(tr("Could not prepare the picture.")) }
        c.interpolationQuality = .high
        c.setFillColor(.white); c.fill(CGRect(origin: .zero, size: size))
        // Core Graphics counts from the bottom.
        c.draw(picture, in: CGRect(x: -part.minX * scale, y: -(source.height - part.maxY) * scale, width: source.width * scale, height: source.height * scale))
        guard let image = c.makeImage() else { throw Failure(tr("Could not prepare the picture.")) }
        return image
    }

    static func scaled(_ image: CGImage, _ by: Double) throws -> CGImage {
        let w = max(1, Int(Double(image.width) * by)), h = max(1, Int(Double(image.height) * by))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure(tr("Could not prepare the picture.")) }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = c.makeImage() else { throw Failure(tr("Could not prepare the picture.")) }
        return out
    }

    static func encode(_ image: CGImage, _ type: UTType, _ quality: Double) throws -> Data {
        let out = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { throw Failure(tr("Could not encode the picture.")) }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(d) else { throw Failure(tr("Could not encode the picture.")) }
        return out as Data
    }

    // MARK: Showing one

    /// The poster as the phone shows it, without the name. Posters made of initials or a Memoji only have their small picture.
    static func image(_ poster: Poster) -> CGImage? {
        (try? Zip.unpack(poster.data)).flatMap(compose) ?? poster.preview.flatMap(picture)
    }

    private struct Stack: Decodable {
        struct Frame: Decodable { let X, Y, Width, Height: Double; var rect: CGRect { CGRect(x: X, y: Y, width: Width, height: Height) } }
        struct Layer: Decodable { let frame: Frame; let filename: String; let zPosition: Double; let identifier: String }
        struct Size: Decodable { let Height: Double }
        struct Layout: Decodable { let visibleFrame: Frame; let imageSize: Size }
        struct Properties: Decodable { let portraitLayout: Layout }
        let layers: [Layer]; let properties: Properties
    }

    private static func compose(_ files: [String: Data]) -> CGImage? {
        guard let name = files.keys.filter({ $0.hasSuffix(".layerStack/Contents.json") }).min(),
              let stack = try? JSONDecoder().decode(Stack.self, from: files[name]!) else { return nil }
        // Layers are measured from the top of the picture, the visible part from its bottom.
        let tall = stack.properties.portraitLayout.imageSize.Height
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: tall - r.maxY, width: r.width, height: r.height) }
        let folder = name.dropLast("Contents.json".count), seen = stack.properties.portraitLayout.visibleFrame.rect
        let layers = stack.layers.filter { ["background-backfill", "background", "foreground"].contains($0.identifier) }
            .sorted { $0.zPosition < $1.zPosition }.compactMap { l in files[folder + l.filename].flatMap(picture).map { (flip(l.frame.rect), $0) } }
        guard seen.width > 0, seen.height > 0, !layers.isEmpty else { return nil }
        let size = CGSize(width: self.size.width, height: (self.size.width * seen.height / seen.width).rounded()), scale = size.width / seen.width
        guard size.height < 6000, let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                                    space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        func place(_ r: CGRect) -> CGRect { CGRect(x: (r.minX - seen.minX) * scale, y: (r.minY - seen.minY) * scale, width: r.width * scale, height: r.height * scale) }
        for (frame, image) in layers { c.draw(image, in: place(frame)) }
        return c.makeImage()
    }
}

/// Posters are zip files, or Apple Archives when they come from newer phones.
enum Zip {
    static func unpack(_ data: Data) throws -> [String: Data] {
        data.starts(with: Data("PK".utf8)) ? try unzip(Data(data)) : try unarchive(data)
    }

    private static func unarchive(_ data: Data) throws -> [String: Data] {
        let fm = FileManager.default, home = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let file = home.appending(path: "in"), folder = home.appending(path: "out", directoryHint: .isDirectory)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        try data.write(to: file)
        guard let path = FilePath(file), let out = FilePath(folder),
              let input = ArchiveByteStream.fileStream(path: path, mode: .readOnly, options: [], permissions: FilePermissions(rawValue: 0o600)) else { throw Failure(tr("The poster cannot be read.")) }
        defer { try? input.close() }
        // "AA01" is the plain form; anything else is compressed.
        let plain = data.starts(with: Data("AA01".utf8))
        let opened = plain ? nil : ArchiveByteStream.decompressionStream(readingFrom: input)
        defer { try? opened?.close() }
        guard let decode = ArchiveStream.decodeStream(readingFrom: opened ?? input),
              let extract = ArchiveStream.extractStream(extractingTo: out, flags: [.ignoreOperationNotPermitted]) else { throw Failure(tr("The poster cannot be read.")) }
        defer { try? extract.close(); try? decode.close() }
        _ = try ArchiveStream.process(readingFrom: decode, writingTo: extract)
        var files: [String: Data] = [:]
        for case let name as String in fm.enumerator(atPath: folder.path) ?? FileManager.DirectoryEnumerator() {
            if let d = try? Data(contentsOf: folder.appending(path: name), options: []) { files[name] = d }
        }
        return files
    }

    private static func unzip(_ d: Data) throws -> [String: Data] {
        let bad = Failure(tr("The poster cannot be read."))
        func n(_ at: Int, _ bytes: Int) throws -> Int {
            guard at >= 0, at + bytes <= d.count else { throw bad }
            return (0..<bytes).reduce(0) { $0 | Int(d[at + $1]) << (8 * $1) }
        }
        guard let end = d.range(of: Data([0x50, 0x4b, 5, 6]), options: .backwards)?.lowerBound else { throw bad }
        var at = try n(end + 16, 4), files: [String: Data] = [:]
        for _ in 0..<(try n(end + 10, 2)) {
            guard try n(at, 4) == 0x02014b50 else { throw bad }
            let method = try n(at + 10, 2), packed = try n(at + 20, 4), size = try n(at + 24, 4), nameSize = try n(at + 28, 2)
            let local = try n(at + 42, 4), start = try local + 30 + n(local + 26, 2) + n(local + 28, 2)
            guard at + 46 + nameSize <= d.count, start + packed <= d.count, size < 200_000_000 else { throw bad }
            let name = String(decoding: d[(at + 46)..<(at + 46 + nameSize)], as: UTF8.self), body = d[start..<(start + packed)]
            if !name.hasSuffix("/") {
                if method == 0 { files[name] = Data(body) } else if method == 8, size > 0 {
                    var out = Data(count: size)
                    let wrote = out.withUnsafeMutableBytes { o in body.withUnsafeBytes { i in
                        compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, size, i.bindMemory(to: UInt8.self).baseAddress!, packed, nil, COMPRESSION_ZLIB)
                    } }
                    guard wrote == size else { throw bad }
                    files[name] = out
                } else if size > 0 { throw bad }
            }
            at += try 46 + nameSize + n(at + 30, 2) + n(at + 32, 2)
        }
        return files
    }

    /// Stored without compression: the pictures inside are compressed already.
    static func pack(_ files: [String: Data], folders: [String]) -> Data {
        var names = Set(files.keys).union(folders)
        for name in names {
            var parent = (name as NSString).deletingLastPathComponent
            while !parent.isEmpty { names.insert(parent + "/"); parent = (parent as NSString).deletingLastPathComponent }
        }
        var out = Data(), index = Data()
        func put(_ d: inout Data, _ values: (Int, Int)...) { for (v, bytes) in values { for i in 0..<bytes { d.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } } }
        for name in names.sorted() {
            let body = files[name] ?? Data(), start = out.count, title = Data(name.utf8)
            let crc = body.withUnsafeBytes { b in b.reduce(UInt32.max) { table[Int(($0 ^ UInt32($1)) & 255)] ^ ($0 >> 8) } } ^ .max
            // 1 January 2024: the time of day says nothing here.
            let common = [(20, 2), (0, 2), (0, 2), (0, 2), (44 << 9 | 1 << 5 | 1, 2), (Int(crc), 4), (body.count, 4), (body.count, 4), (title.count, 2), (0, 2)]
            put(&out, (0x04034b50, 4)); for c in common { put(&out, c) }
            out += title; out += body
            put(&index, (0x02014b50, 4), (3 << 8 | 20, 2)); for c in common { put(&index, c) }
            // Unix modes: without them the files unpack as unreadable and the poster stays black.
            put(&index, (0, 2), (0, 2), (0, 2), ((name.hasSuffix("/") ? 0o40755 : 0o100644) << 16, 4), (start, 4))
            index += title
        }
        let at = out.count
        out += index
        put(&out, (0x06054b50, 4), (0, 2), (0, 2), (names.count, 2), (names.count, 2), (index.count, 4), (at, 4), (0, 2))
        return out
    }
    private static let table: [UInt32] = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 } }
}
