import AppKit
import Combine
import Darwin
import Foundation
import ImageIO
import Security
@preconcurrency import QuickLookThumbnailing
@preconcurrency import UserNotifications
import UniformTypeIdentifiers
import Vapor

struct Entry: Content, Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var text: String
    var side: String
    var time: Date
    var asset: UUID?
    var reactions: [String: String]?  // person → emoji
}

struct Blob: Content, Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var bytes: Int64
    var kind: String
    var guest: Bool? = nil  // uploaded by a guest
}

struct Snapshot: Content {
    var messages: [Entry]
    var files: [Blob]
    var you: String
    var own: [UUID]
}

struct Mark: Content { var mark: String }

struct Info: Content {
    var title: String
    var icon: String
    var pin: Bool
    var approval: Bool
    var live: Bool
    var drop: Bool
}

struct Join: Content {
    var name: String
    var pin: String?
}

struct Gate: Content {
    var state: String
    var id: UUID?
    var token: String?
    var reason: String?
}

struct Draft: Content { var text: String; var name: String }
struct Start: Content { var name: String; var bytes: Int64; var kind: String; var from: String? }

struct Notice: Identifiable {
    let id: UUID
    var name: String
    var detail: String
    var join: Bool
    var time: Date
    var outcome: String?
}

enum Thumbnail {
    static func png(_ url: URL, size: CGFloat = 900) async -> Data? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size), scale: 1, representationTypes: .thumbnail)
        return await withCheckedContinuation { done in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { result, _ in
                done.resume(returning: result.flatMap { NSBitmapImageRep(cgImage: $0.cgImage).representation(using: .png, properties: [:]) })
            }
        }
    }

    // Stored files have no extension, so give Quick Look a link that does.
    static func stored(_ path: String, name: String) async -> Data? {
        let source = URL(fileURLWithPath: path)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("preview-" + source.lastPathComponent)
        let cache = folder.appendingPathComponent("preview.png")
        if let data = try? Data(contentsOf: cache) { return data }
        let file = folder.appendingPathComponent("source").appendingPathExtension(URL(fileURLWithPath: name).pathExtension)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.path) {
            do { try FileManager.default.linkItem(at: source, to: file) }
            catch { try? FileManager.default.copyItem(at: source, to: file) }
        }
        guard let data = await png(file) else { return nil }
        try? data.write(to: cache)
        return data
    }
}
struct Config: Content { var pin: String?; var approval: Bool; var active: Bool }
struct Decision: Content { var accept: Bool }

struct Ask: Content, Identifiable, Equatable {
    var id: UUID
    var name: String
    var state: String
    var time: Date
}

private struct Record {
    var blob: Blob
    var path: String
    var written: Int64
    var from: String = "Guest"
}

actor Room {
    private let root: URL
    private let key: String
    private var entries: [Entry]
    private var blobs: [Blob]
    private var records: [UUID: Record] = [:]
    private var asks: [UUID: Ask] = [:]
    private var gates: [UUID: String] = [:]
    private var sessions: Set<String> = []
    private var people: [String: String] = [:]
    private var owners: [UUID: String] = [:]
    private var code: String?
    private var approval = false
    private var active = false
    private let inbox = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appendingPathComponent("Raindrops", isDirectory: true)

    init(root: URL, key: String) {
        self.root = root
        self.key = key
        entries = Self.load([Entry].self, root.appendingPathComponent("chat.json")) ?? []
        blobs = Self.load([Blob].self, root.appendingPathComponent("files.json")) ?? []
        for blob in blobs {
            let path = root.appendingPathComponent("Files", isDirectory: true).appendingPathComponent(blob.id.uuidString).path
            records[blob.id] = Record(blob: blob, path: path, written: blob.bytes)
        }
    }

    func configure(_ config: Config, key: String) throws {
        try host(key)
        code = config.pin?.isEmpty == false ? config.pin : nil
        approval = config.approval
        active = config.active
        if !UserDefaults.standard.bool(forKey: "mirrored") {
            for blob in blobs where blob.guest == true || entries.contains(where: { $0.asset == blob.id && $0.side == "guest" }) {
                if let record = records[blob.id] { mirror(blob.name, path: record.path) }
            }
            UserDefaults.standard.set(true, forKey: "mirrored")
        }
    }

    func info() -> Info { Info(title: UserDefaults.standard.string(forKey: "title").flatMap { $0.isEmpty ? nil : $0 } ?? "Raindrops", icon: UserDefaults.standard.string(forKey: "logo") ?? "000000,ffffff", pin: code != nil, approval: approval, live: active, drop: dropMode) }

    // Drop mode: guests can only view and download what the host shares.
    private var dropMode: Bool { UserDefaults.standard.bool(forKey: "dropMode") }

    private func closed(_ token: String) throws {
        if dropMode && token != key { throw Abort(.forbidden, reason: "Drop-only mode is on. You can only view and download files.") }
    }

    private func hidden(_ blob: Blob, from token: String) -> Bool {
        dropMode && token != key && (blob.guest == true || entries.contains { $0.asset == blob.id && $0.side == "guest" })
    }

    func join(_ input: Join) throws -> Gate {
        guard active else { return Gate(state: "offline", id: nil, token: nil, reason: "This Raindrops space is offline.") }
        if let code, input.pin != code { throw Abort(.unauthorized, reason: "That PIN didn’t match.") }
        let name = String(input.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !name.isEmpty else { throw Abort(.badRequest, reason: "Add a name to join.") }
        if approval {
            let ask = Ask(id: UUID(), name: name, state: "pending", time: Date())
            asks[ask.id] = ask
            return Gate(state: "pending", id: ask.id, token: nil, reason: nil)
        }
        let token = UUID().uuidString
        sessions.insert(token)
        return Gate(state: "accepted", id: nil, token: token, reason: nil)
    }

    func poll(_ id: UUID) -> Gate {
        guard let ask = asks[id] else { return Gate(state: "missing", id: id, token: nil, reason: "Request expired.") }
        guard ask.state == "accepted", let token = gates[id] else {
            return Gate(state: ask.state, id: id, token: nil, reason: ask.state == "declined" ? "The host declined this request." : nil)
        }
        return Gate(state: "accepted", id: id, token: token, reason: nil)
    }

    func pending(_ key: String) throws -> [Ask] {
        try host(key)
        return asks.values.filter { $0.state == "pending" }.sorted { $0.time < $1.time }
    }

    func decide(_ id: UUID, accept: Bool, key: String) throws {
        try host(key)
        guard var ask = asks[id] else { throw Abort(.notFound) }
        ask.state = accept ? "accepted" : "declined"
        asks[id] = ask
        if accept {
            let token = UUID().uuidString
            gates[id] = token
            sessions.insert(token)
        }
    }

    func snapshot(_ token: String, key: String) throws -> Snapshot {
        try access(token, key)
        if dropMode && token != key {
            return Snapshot(messages: [], files: blobs.filter { !hidden($0, from: token) }, you: person(token), own: [])
        }
        return Snapshot(messages: entries, files: blobs, you: person(token), own: owners.filter { $0.value == token }.map(\.key))
    }

    func send(_ draft: Draft, token: String, key: String) throws -> Entry {
        try access(token, key)
        try closed(token)
        let text = String(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        guard !text.isEmpty else { throw Abort(.badRequest, reason: "Message is empty.") }
        let name = String(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        let entry = Entry(id: UUID(), name: name.isEmpty ? "Guest" : name, text: text, side: token == key ? "host" : "guest", time: Date(), asset: nil)
        entries.append(entry)
        owners[entry.id] = token
        persist()
        return entry
    }

    func react(_ id: UUID, mark: String, token: String, key: String) throws {
        try access(token, key)
        try closed(token)
        guard ["❤️", "👍", "👎", "😂", "‼️", "❓"].contains(mark) else { throw Abort(.badRequest, reason: "Unknown reaction.") }
        guard let index = entries.firstIndex(where: { $0.id == id }) else { throw Abort(.notFound, reason: "That message was deleted.") }
        var all = entries[index].reactions ?? [:]
        let who = person(token)
        all[who] = all[who] == mark ? nil : mark
        entries[index].reactions = all.isEmpty ? nil : all
        persist()
    }

    func delete(_ id: UUID, token: String, key: String) throws {
        try access(token, key)
        try closed(token)
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        guard token == key || owners[id] == token else { throw Abort(.forbidden, reason: "You can only delete your own messages.") }
        let entry = entries.remove(at: index)
        owners[id] = nil
        if let asset = entry.asset, !entries.contains(where: { $0.asset == asset }) {
            blobs.removeAll { $0.id == asset }
            unname(asset)
            if let record = records.removeValue(forKey: asset) { try? FileManager.default.removeItem(atPath: record.path) }
            let temporary = FileManager.default.temporaryDirectory
            try? FileManager.default.removeItem(at: temporary.appendingPathComponent("preview-" + asset.uuidString))
            try? FileManager.default.removeItem(at: temporary.appendingPathComponent(asset.uuidString))
        }
        persist()
    }

    // Clearing the chat keeps every file in Attachments.
    func clearChat(key: String) throws {
        try host(key)
        // Remember which files came from guests before their messages go.
        let theirs = Set(entries.filter { $0.side == "guest" }.compactMap(\.asset))
        for index in blobs.indices where theirs.contains(blobs[index].id) { blobs[index].guest = true }
        entries = []
        owners = [:]
        persist()
    }

    func deleteFiles(_ ids: Set<UUID>?, key: String) throws {
        try host(key)
        let doomed = ids ?? Set(blobs.map(\.id))
        for id in doomed {
            unname(id)
            if let record = records.removeValue(forKey: id) { try? FileManager.default.removeItem(atPath: record.path) }
            let temporary = FileManager.default.temporaryDirectory
            try? FileManager.default.removeItem(at: temporary.appendingPathComponent("preview-" + id.uuidString))
            try? FileManager.default.removeItem(at: temporary.appendingPathComponent(id.uuidString))
        }
        blobs.removeAll { doomed.contains($0.id) }
        entries.removeAll { $0.asset.map(doomed.contains) ?? false }
        persist()
    }

    private func person(_ token: String) -> String {
        if token == key { return "host" }
        if let id = people[token] { return id }
        let id = UUID().uuidString
        people[token] = id
        return id
    }

    func begin(_ start: Start, token: String, key: String) throws -> Blob {
        try access(token, key)
        try closed(token)
        guard start.bytes >= 0 else { throw Abort(.badRequest, reason: "Invalid file size.") }
        let name = URL(fileURLWithPath: start.name).lastPathComponent
        guard !name.isEmpty else { throw Abort(.badRequest, reason: "Invalid file name.") }
        let id = UUID()
        let folder = root.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent(id.uuidString)
        guard FileManager.default.createFile(atPath: path.path, contents: Data()) else { throw Abort(.internalServerError) }
        let blob = Blob(id: id, name: name, bytes: start.bytes, kind: start.kind)
        let sender = String((start.from ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        let from = sender.isEmpty ? "Guest" : sender
        records[id] = Record(blob: blob, path: path.path, written: 0, from: from)
        if start.bytes == 0 { finish(blob, path: path.path, token: token, key: key, name: from) }
        return blob
    }

    func append(_ id: UUID, offset: Int64, data: Data, token: String, key: String) throws -> Bool {
        try access(token, key)
        try closed(token)
        guard var record = records[id] else { throw Abort(.notFound) }
        guard offset == record.written else { throw Abort(.conflict, reason: "Unexpected file chunk offset.") }
        guard record.written + Int64(data.count) <= record.blob.bytes else { throw Abort(.payloadTooLarge) }
        let file = try FileHandle(forWritingTo: URL(fileURLWithPath: record.path))
        try file.seek(toOffset: UInt64(offset))
        try file.write(contentsOf: data)
        try file.close()
        record.written += Int64(data.count)
        records[id] = record
        if record.written == record.blob.bytes {
            finish(record.blob, path: record.path, token: token, key: key, name: record.from)
            return true
        }
        return false
    }

    func local(_ source: URL, key: String) throws -> Blob {
        try host(key)
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let folder = root.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let id = UUID()
        let path = folder.appendingPathComponent(id.uuidString)
        try FileManager.default.copyItem(at: source, to: path)
        let attrs = try FileManager.default.attributesOfItem(atPath: path.path)
        let bytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let kind = UTType(filenameExtension: source.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let blob = Blob(id: id, name: source.lastPathComponent, bytes: bytes, kind: kind)
        records[id] = Record(blob: blob, path: path.path, written: bytes)
        blobs.append(blob)
        entries.append(Entry(id: UUID(), name: "You", text: "", side: "host", time: Date(), asset: id))
        persist()
        return blob
    }

    func path(_ id: UUID, token: String, key: String) throws -> String {
        try access(token, key)
        guard let record = records[id], record.written == record.blob.bytes, !hidden(blobs.first { $0.id == id } ?? record.blob, from: token) else { throw Abort(.notFound) }
        return record.path
    }

    func source(_ id: UUID, token: String, key: String) throws -> (path: String, name: String) {
        try access(token, key)
        guard let record = records[id], record.written == record.blob.bytes, !hidden(blobs.first { $0.id == id } ?? record.blob, from: token) else { throw Abort(.notFound) }
        return (record.path, record.blob.name)
    }

    // Stored files are named by ID, so link each one under its real name for Finder.
    func named(_ id: UUID, key: String) throws -> URL {
        try host(key)
        guard let record = records[id], record.written == record.blob.bytes else { throw Abort(.notFound) }
        if let found = twin(record.path) { return found }
        let folder = root.appendingPathComponent("Named", isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(URL(fileURLWithPath: record.blob.name).lastPathComponent)
        if !FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.linkItem(at: URL(fileURLWithPath: record.path), to: target)
        }
        return target
    }

    private func unname(_ id: UUID) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent("Named", isDirectory: true).appendingPathComponent(id.uuidString))
    }

    func open(_ id: UUID, key: String) throws -> URL {
        try host(key)
        guard let record = records[id], record.written == record.blob.bytes else { throw Abort(.notFound) }
        return URL(fileURLWithPath: record.path)
    }

    private func finish(_ blob: Blob, path: String, token: String, key: String, name: String) {
        guard !blobs.contains(where: { $0.id == blob.id }) else { return }
        var stored = blob
        stored.guest = token != key
        blobs.append(stored)
        if token != key { mirror(stored.name, path: path) }
        let entry = Entry(id: UUID(), name: token == key ? "You" : name, text: "", side: token == key ? "host" : "guest", time: Date(), asset: blob.id)
        entries.append(entry)
        owners[entry.id] = token
        persist()
    }

    private func mirror(_ name: String, path: String) {
        guard twin(path) == nil else { return }
        do {
            try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
            let file = URL(fileURLWithPath: name)
            let stem = file.deletingPathExtension().lastPathComponent
            let suffix = file.pathExtension.isEmpty ? "" : "." + file.pathExtension
            var target = inbox.appendingPathComponent(file.lastPathComponent)
            var count = 2
            while FileManager.default.fileExists(atPath: target.path) {
                target = inbox.appendingPathComponent("\(stem) \(count)\(suffix)")
                count += 1
            }
            do { try FileManager.default.linkItem(at: URL(fileURLWithPath: path), to: target) }
            catch { try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: target) }
            var values = URLResourceValues()
            values.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload]
            try target.setResourceValues(values)
        } catch { NSLog("Raindrops download failed: %@", error.localizedDescription) }
    }

    private func twin(_ path: String) -> URL? {
        func number(_ path: String) -> Int? { (try? FileManager.default.attributesOfItem(atPath: path))?[.systemFileNumber] as? Int }
        guard let wanted = number(path), let files = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil) else { return nil }
        return files.first { number($0.path) == wanted }
    }

    private func access(_ token: String, _ hostKey: String) throws {
        if token == key && hostKey == key { return }
        guard sessions.contains(token) else { throw Abort(.unauthorized, reason: "Join this Raindrops space first.") }
    }

    private func host(_ value: String) throws {
        guard value == key else { throw Abort(.unauthorized) }
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: root.appendingPathComponent("chat.json"), options: .atomic)
            try JSONEncoder().encode(blobs).write(to: root.appendingPathComponent("files.json"), options: .atomic)
        } catch { NSLog("Raindrops storage failed: %@", error.localizedDescription) }
    }

    private static func load<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

enum API {
    static func mount(_ app: Application, room: Room, key: String, web: URL) {
        app.middleware.use(FileMiddleware(publicDirectory: web.path + "/"))

        app.get("api", "info") { _ async -> Info in await room.info() }
        app.post("api", "join") { req async throws -> Gate in
            try await room.join(req.content.decode(Join.self))
        }
        app.get("api", "join", ":id") { req async throws -> Gate in
            try await room.poll(req.parameters.require("id", as: UUID.self))
        }
        app.get("api", "host", "requests") { req async throws -> [Ask] in
            try await room.pending(host(req, key: key))
        }
        app.post("api", "host", "settings") { req async throws -> HTTPStatus in
            try await room.configure(req.content.decode(Config.self), key: host(req, key: key))
            return .ok
        }
        app.post("api", "host", "requests", ":id") { req async throws -> HTTPStatus in
            let body = try req.content.decode(Decision.self)
            try await room.decide(req.parameters.require("id", as: UUID.self), accept: body.accept, key: host(req, key: key))
            return .ok
        }
        app.get("api", "state") { req async throws -> Snapshot in
            let value = try guest(req, key: key)
            return try await room.snapshot(value, key: key)
        }
        app.post("api", "messages") { req async throws -> Entry in
            let value = try guest(req, key: key)
            return try await room.send(req.content.decode(Draft.self), token: value, key: key)
        }
        app.delete("api", "messages", ":id") { req async throws -> HTTPStatus in
            let value = try guest(req, key: key)
            try await room.delete(req.parameters.require("id", as: UUID.self), token: value, key: key)
            return .ok
        }
        app.post("api", "messages", ":id", "reaction") { req async throws -> HTTPStatus in
            let value = try guest(req, key: key)
            let body = try req.content.decode(Mark.self)
            try await room.react(req.parameters.require("id", as: UUID.self), mark: body.mark, token: value, key: key)
            return .ok
        }
        app.post("api", "files", "start") { req async throws -> Blob in
            let value = try guest(req, key: key)
            return try await room.begin(req.content.decode(Start.self), token: value, key: key)
        }
        app.on(.PUT, "api", "files", ":id", ":offset", body: .collect(maxSize: "4mb")) { req async throws -> HTTPStatus in
            let value = try guest(req, key: key)
            guard let buffer = req.body.data else { throw Abort(.badRequest) }
            var copy = buffer
            let data = copy.readData(length: copy.readableBytes) ?? Data()
            let id = try req.parameters.require("id", as: UUID.self)
            let offset = try req.parameters.require("offset", as: Int64.self)
            _ = try await room.append(id, offset: offset, data: data, token: value, key: key)
            return .ok
        }
        app.get("api", "files", ":id") { req async throws -> Response in
            let value = try guest(req, key: key)
            let id = try req.parameters.require("id", as: UUID.self)
            let path = try await room.path(id, token: value, key: key)
            return req.fileio.streamFile(at: path)
        }
        app.get("api", "files", ":id", "preview") { req async throws -> Response in
            let value = try guest(req, key: key)
            let id = try req.parameters.require("id", as: UUID.self)
            let file = try await room.source(id, token: value, key: key)
            guard let data = await Thumbnail.stored(file.path, name: file.name) else { throw Abort(.notFound) }
            return Response(status: .ok, headers: ["content-type": "image/png", "cache-control": "private, max-age=3600"], body: .init(data: data))
        }
        app.get { req async throws -> Response in
            req.fileio.streamFile(at: web.appendingPathComponent("index.html").path)
        }
    }

    private static func host(_ req: Request, key: String) throws -> String {
        guard req.headers.first(name: "x-raindrops-host") == key else { throw Abort(.unauthorized) }
        return key
    }

    private static func guest(_ req: Request, key: String) throws -> String {
        let token = req.headers.first(name: "x-raindrops-session") ?? ""
        guard !token.isEmpty else { throw Abort(.unauthorized, reason: "Join this space first.") }
        return token
    }
}

enum Vault {
    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "Raindrops", kSecAttrAccount: "tunnel"]
    }

    static func read() -> String {
        var result: CFTypeRef?
        let search = query.merging([kSecReturnData: true]) { _, new in new }
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func write(_ text: String) {
        let value = text.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        SecItemAdd(query.merging([kSecValueData: Data(value.utf8)]) { _, new in new } as CFDictionary, nil)
    }
}

@MainActor
final class Service: ObservableObject {
    @Published var running = false
    @Published var address = ""
    @Published var tunnel = ""
    @Published var starting = false
    private let notifier = Notifier()
    private var seen: Set<UUID> = []
    private var known: Set<UUID> = []
    private var primed = false
    @Published var notices: [Notice] = []
    @Published var unread = 0
    @Published var error = ""
    @Published var entries: [Entry] = []
    @Published var blobs: [Blob] = []
    @Published var asks: [Ask] = []
    @Published var words: [UUID: String] = [:]
    private let lens: Lens
    private var scan: Task<Void, Never>?

    let key: String
    private let room: Room
    private var app: Application?
    private var poll: Task<Void, Never>?
    private var process: Process?
    private var pipe: Pipe?
    private let port = 8787

    init() {
        let secret = UUID().uuidString
        key = secret
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Raindrops", isDirectory: true)
        room = Room(root: root, key: secret)
        lens = Lens(root: root)
        notifier.setup { [weak self] id, accept in self?.decide(id, accept: accept) }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopTunnel() }
        }
    }

    func start(pin: String?, approval: Bool) {
        guard app == nil else { Task { try? await room.configure(Config(pin: pin, approval: approval, active: true), key: key) }; return }
        error = ""
        Task {
            do {
                let instance = try await Application.make(.production)
                instance.http.server.configuration.hostname = "0.0.0.0"
                instance.http.server.configuration.port = port
                let web = Bundle.module.resourceURL!.appendingPathComponent("site", isDirectory: true)
                API.mount(instance, room: room, key: key, web: web)
                try await room.configure(Config(pin: pin, approval: approval, active: true), key: key)
                try await instance.asyncBoot()
                try await instance.server.start(address: .hostname("0.0.0.0", port: port))
                app = instance
                address = "http://\(ip()):\(port)"
                running = true
                poll = Task { [weak self] in
                    while !Task.isCancelled {
                        await self?.refresh()
                        try? await Task.sleep(for: .milliseconds(1100))
                    }
                }
            } catch {
                self.error = error.localizedDescription
                running = false
            }
        }
    }

    func stop() {
        poll?.cancel(); poll = nil
        if let process, process.isRunning { process.terminate() }
        process = nil; tunnel = ""
        guard let instance = app else { return }
        app = nil; running = false
        Task {
            try? await room.configure(Config(pin: nil, approval: false, active: false), key: key)
            await instance.server.shutdown()
            try? await instance.asyncShutdown()
        }
    }

    func configure(pin: String?, approval: Bool) {
        Task { try? await room.configure(Config(pin: pin, approval: approval, active: running), key: key); await refresh() }
    }

    func refresh() async {
        do {
            let snapshot = try await room.snapshot(key, key: key)
            // Publish only real changes, so an idle chat never redraws.
            if entries != snapshot.messages { entries = snapshot.messages }
            if blobs != snapshot.files {
                blobs = snapshot.files
                catalog()
            }
            let waiting = try await room.pending(key)
            if asks != waiting { asks = waiting }
            var sound: String?
            for entry in entries where known.insert(entry.id).inserted && primed && entry.side == "guest" {
                sound = UserDefaults.standard.string(forKey: "messageSound") ?? "Pop"
            }
            primed = true
            for ask in asks where seen.insert(ask.id).inserted {
                notify(Notice(id: ask.id, name: ask.name, detail: "Wants to join", join: true, time: ask.time))
                notifier.post(ask.id, ask.name)
                sound = UserDefaults.standard.string(forKey: "joinSound") ?? "Submarine"
            }
            if let sound { NSSound(named: sound)?.play() }
        } catch { self.error = error.localizedDescription }
    }

    private func catalog() {
        scan?.cancel()
        let list = blobs
        scan = Task { [weak self, lens] in
            let known = await lens.prune(Set(list.map(\.id)))
            guard !Task.isCancelled else { return }
            self?.words = known
            for blob in list where known[blob.id] == nil {
                let text = await lens.read(blob)
                guard !Task.isCancelled else { return }
                self?.words[blob.id] = text
            }
        }
    }

    private func notify(_ notice: Notice) {
        notices.insert(notice, at: 0)
        if notices.count > 100 { notices.removeLast() }
        unread += 1
    }

    func react(_ id: UUID, _ mark: String) {
        Task {
            do { try await room.react(id, mark: mark, token: key, key: key) }
            catch { self.error = error.localizedDescription }
            await refresh()
        }
    }

    func delete(_ id: UUID) {
        Task {
            do {
                try await room.delete(id, token: key, key: key)
                notices.removeAll { $0.id == id }
                unread = min(unread, notices.count)
            } catch { self.error = error.localizedDescription }
            await refresh()
        }
    }

    func clearChat() {
        Task {
            do { try await room.clearChat(key: key) } catch { self.error = error.localizedDescription }
            await refresh()
        }
    }

    func deleteFiles(_ ids: Set<UUID>? = nil) {
        Task {
            do { try await room.deleteFiles(ids, key: key) } catch { self.error = error.localizedDescription }
            await refresh()
        }
    }

    func post(_ text: String, files: [URL]) {
        Task {
            do {
                if !text.isEmpty { _ = try await room.send(Draft(text: text, name: "You"), token: key, key: key) }
                for url in files { _ = try await room.local(url, key: key) }
            } catch { self.error = error.localizedDescription }
            await refresh()
        }
    }

    func reveal(_ id: UUID) {
        Task {
            do { NSWorkspace.shared.activateFileViewerSelecting([try await room.named(id, key: key)]) }
            catch { self.error = error.localizedDescription }
        }
    }

    /// A copy of a shared file under its real name, ready for Quick Look.
    func file(_ id: UUID) async -> URL? {
        do {
            let source = try await room.open(id, key: key)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString)
            let name = blobs.first { $0.id == id }?.name ?? id.uuidString
            var target = folder.appendingPathComponent(URL(fileURLWithPath: name).lastPathComponent)
            // If the bytes are an image but the name says otherwise, trust the bytes.
            if let image = CGImageSourceCreateWithURL(source as CFURL, nil),
               let found = CGImageSourceGetType(image) as String?,
               let kind = UTType(found), kind.conforms(to: .image),
               UTType(filenameExtension: target.pathExtension)?.conforms(to: .image) != true,
               let ext = kind.preferredFilenameExtension {
                target.appendPathExtension(ext)
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.copyItem(at: source, to: target)
            }
            var values = URLResourceValues()
            values.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload]
            try target.setResourceValues(values)
            return target
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func decide(_ id: UUID, accept: Bool) {
        notifier.clear(id)
        if let index = notices.firstIndex(where: { $0.id == id }) { notices[index].outcome = accept ? "Accepted" : "Declined" }
        Task { try? await room.decide(id, accept: accept, key: key); await refresh() }
    }

    func startTunnel() {
        guard running else { error = "Start sharing before opening a tunnel."; return }
        guard process?.isRunning != true else { return }
        guard let path = binary() else { error = "Install cloudflared with: brew install cloudflared"; return }
        let token = Vault.read()
        let domain = (UserDefaults.standard.string(forKey: "domain") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard token.isEmpty || !domain.isEmpty else { error = "Add the tunnel’s hostname in Settings."; return }
        error = ""
        let child = Process()
        let output = Pipe()
        child.executableURL = URL(fileURLWithPath: path)
        if token.isEmpty {
            child.arguments = ["tunnel", "--no-autoupdate", "--url", "http://127.0.0.1:\(port)"]
        } else {
            child.arguments = ["tunnel", "--no-autoupdate", "run"]
            child.environment = ProcessInfo.processInfo.environment.merging(["TUNNEL_TOKEN": token]) { _, new in new }
        }
        child.standardOutput = output; child.standardError = output
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            guard let text = String(data: data, encoding: .utf8) else { return }
            let value: String
            if token.isEmpty {
                guard let match = text.range(of: "https://[A-Za-z0-9-]+\\.trycloudflare\\.com", options: .regularExpression) else { return }
                value = String(text[match])
            } else {
                guard text.contains("Registered tunnel connection") else { return }
                value = "https://" + domain
            }
            Task { @MainActor in self?.tunnel = value; self?.starting = false }
        }
        child.terminationHandler = { [weak self] ended in
            let id = ObjectIdentifier(ended)
            Task { @MainActor in
                guard let self, let current = self.process, ObjectIdentifier(current) == id else { return }
                self.error = token.isEmpty ? "The tunnel stopped. Try again later." : "The tunnel stopped. Check the token."
                self.stopTunnel()
            }
        }
        starting = true
        do { try child.run(); process = child; pipe = output }
        catch { self.error = error.localizedDescription; starting = false }
    }

    func stopTunnel() {
        starting = false
        if let process, process.isRunning { process.terminate() }
        process = nil; pipe?.fileHandleForReading.readabilityHandler = nil; pipe = nil; tunnel = ""
    }

    private func binary() -> String? {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/cloudflared").path
        let paths = [bundled, "/opt/homebrew/bin/cloudflared", "/usr/local/bin/cloudflared"]
        return paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func ip() -> String {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return "127.0.0.1" }
        defer { freeifaddrs(first) }
        var current = first
        while let item = current {
            defer { current = item.pointee.ifa_next }
            guard let address = item.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET), let name = item.pointee.ifa_name else { continue }
            let interface = String(cString: name)
            guard interface == "en0" || interface == "en1" else { continue }
            var value = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &value, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            return String(cString: buffer)
        }
        return "127.0.0.1"
    }
}

@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private var reply: ((UUID, Bool) -> Void)?
    private var center: UNUserNotificationCenter? { Bundle.main.bundleIdentifier == nil ? nil : .current() }

    func setup(_ action: @escaping (UUID, Bool) -> Void) {
        reply = action
        guard let center else { return }
        center.delegate = self
        let actions = [UNNotificationAction(identifier: "accept", title: "Accept"), UNNotificationAction(identifier: "decline", title: "Decline", options: .destructive)]
        center.setNotificationCategories([UNNotificationCategory(identifier: "join", actions: actions, intentIdentifiers: [])])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func post(_ id: UUID, _ name: String) {
        let content = UNMutableNotificationContent()
        content.title = "Join request"
        content.body = "\(name) wants to join"
        content.categoryIdentifier = "join"
        center?.add(UNNotificationRequest(identifier: id.uuidString, content: content, trigger: nil))
    }

    func clear(_ id: UUID) {
        center?.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let name = response.actionIdentifier
        guard let id = UUID(uuidString: response.notification.request.identifier), name == "accept" || name == "decline" else { return }
        await MainActor.run { reply?(id, name == "accept") }
    }
}
