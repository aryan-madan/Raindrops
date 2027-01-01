import AppKit
import CoreImage.CIFilterBuiltins
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

@main
struct Raindrops: App {
    @NSApplicationDelegateAdaptor(Keeper.self) private var keeper
    @StateObject private var host = Service()

    init() {
        UserDefaults.standard.set(String(format: "%04d", Int.random(in: 0...9999)), forKey: "pinCode")
    }

    var body: some Scene {
        Window("Raindrops", id: "main") {
            Root(host: host).frame(width: 360, height: 520).tint(.primary)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)

        MenuBarExtra {
            Tray(host: host)
        } label: {
            Image(nsImage: host.asks.isEmpty ? trayIcon : waitingIcon)
                .accessibilityLabel(host.asks.isEmpty ? "Raindrops" : "Raindrops, someone wants to join")
        }
    }
}

// Keeps the app running in the menu bar, without a Dock icon, once the window is closed.
final class Keeper: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(self, selector: #selector(closing), name: NSWindow.willCloseNotification, object: nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        sender.setActivationPolicy(.regular)
        return true
    }

    @MainActor @objc private func closing(_ note: Notification) {
        guard let window = note.object as? NSWindow, window.identifier?.rawValue.hasPrefix("main") == true else { return }
        NSApp.setActivationPolicy(.accessory)
    }
}

private struct Tray: View {
    @ObservedObject var host: Service
    @Environment(\.openWindow) private var openWindow
    @AppStorage("sharing") private var sharing = true
    @AppStorage("pin") private var pin = false
    @AppStorage("pinCode") private var pinCode = ""
    @AppStorage("approval") private var approval = false
    @AppStorage("dropMode") private var dropMode = false

    private var link: String { host.tunnel.isEmpty ? host.address : host.tunnel }
    private var online: Bool { host.starting || !host.tunnel.isEmpty }

    var body: some View {
        if !host.asks.isEmpty {
            ForEach(host.asks) { ask in
                Menu("\(ask.name) wants to join") {
                    Button("Accept") { host.decide(ask.id, accept: true) }
                    Button("Decline") { host.decide(ask.id, accept: false) }
                }
            }
            Divider()
        }
        Button("Open Raindrops") {
            NSApp.setActivationPolicy(.regular)
            openWindow(id: "main")
            NSApp.activate()
        }
        Divider()
        Toggle("Sharing", isOn: Binding(get: { sharing }, set: { on in
            sharing = on
            if on { host.start(pin: pin ? pinCode : nil, approval: approval) } else { host.stop() }
        }))
        Toggle("Drop-only Mode", isOn: $dropMode)
        Button(online ? "Stop Internet Link" : "Start Internet Link") {
            if online { host.stopTunnel() } else { host.startTunnel() }
        }
        .disabled(!sharing && !online)
        Button("Copy Link") { copy(link) }
            .disabled(link.isEmpty)
        if pin {
            Button("Copy PIN") { copy(pinCode) }
        }
        Divider()
        Button("Quit Raindrops") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}

@MainActor private var hostStarted = false

// The logo as a template image, so macOS tints it to match the menu bar.
@MainActor private let trayIcon = logoImage(dot: false)
@MainActor private let waitingIcon = logoImage(dot: true)

@MainActor private func logoImage(dot: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 20, height: 20), flipped: true) { @Sendable rect in
        guard let context = NSGraphicsContext.current?.cgContext else { return false }
        context.addPath(Emblem().path(in: rect).cgPath)
        context.setFillColor(NSColor.black.cgColor)
        context.fillPath()
        if dot {
            let spot = CGRect(x: rect.maxX - 7, y: rect.minY, width: 7, height: 7)
            context.setBlendMode(.clear)
            context.fillEllipse(in: spot.insetBy(dx: -1.5, dy: -1.5))
            context.setBlendMode(.normal)
            context.fillEllipse(in: spot)
        }
        return true
    }
    image.isTemplate = true
    return image
}

struct Root: View {
    init(host: Service) { self.host = host }

    @ObservedObject var host: Service
    @State private var page = Page.chat
    @State private var monitor: Any?
    @State private var expanded = false
    @State private var copied = false
    @State private var copies = 0
    @State private var preview: URL?
    @State private var staged: [URL] = []
    @State private var text = ""
    @State private var query = ""
    @State private var picking = false
    @State private var info = false
    @State private var qr = false
    @State private var fault: String?
    @State private var doomed: Entry?
    @State private var doomedFile: Blob?
    @State private var limit = 100
    @State private var kind = "All"
    @State private var order = "Newest"
    @State private var drag: CGFloat = 0
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var hovered: String?
    @Namespace private var space
    @FocusState private var typing: Bool
    @AppStorage("title") private var title = ""
    @AppStorage("logo") private var look = "000000,ffffff"
    @AppStorage("pin") private var pin = false
    @AppStorage("pinCode") private var pinCode = ""
    @AppStorage("approval") private var approval = false
    @AppStorage("sharing") private var sharing = true
    @AppStorage("dropMode") private var dropMode = false
    @AppStorage("appearance") private var appearance = "System"

    private let spring = Animation.spring(response: 0.24, dampingFraction: 0.8)
    private var draft: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var messages: [Entry] { host.entries }
    private var assets: [Blob] { host.blobs }

    private var code: String? { pin ? pinCode : nil }

    @AppStorage("onboarded") private var onboarded = false

    var body: some View {
        Group {
            if onboarded {
                importing.transition(.opacity)
            } else {
                Onboarding { withAnimation(.smooth(duration: 0.4)) { onboarded = true } }
                    .transition(.opacity)
            }
        }
            .background(WindowButtonsHidden())
            .onAppear {
                style()
                watchPaste()
            }
            .task {
                guard !hostStarted else { return }
                hostStarted = true
                host.start(pin: code, approval: approval)
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
            .onChange(of: appearance) { _, _ in crossfade() }
            .animation(.smooth(duration: 0.4), value: look)
            .onChange(of: pin) { _, _ in update() }
            .onChange(of: pinCode) { _, _ in update() }
            .onChange(of: approval) { _, _ in update() }
    }

    private var pages: some View {
        ZStack {
            switch page {
            case .chat: chat.transition(.move(edge: .trailing))
            case .settings: settings.transition(.opacity)
            case .files: files.transition(.move(edge: .trailing))
            case .alerts: alerts.transition(.move(edge: .trailing))
            }
        }
    }

    private var settings: some View {
        Panel(host: host)
            .safeAreaBar(edge: .top) { bar("Settings") { Color.clear.frame(width: 36, height: 36) } }
    }

    private var canvas: some View {
        pages
            .safeAreaPadding(.top, 14)
            .ignoresSafeArea(.container, edges: .top)
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(alignment: .top) { joinBanner }
            .animation(spring, value: host.asks.count)
            .onChange(of: host.unread) { _, _ in if page == .alerts { host.unread = 0 } }
    }

    @ViewBuilder private var joinBanner: some View {
        if let ask = host.asks.first, page == .chat || page == .files {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    initial(ask.name, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ask.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text("Wants to join").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                answers(ask.id)
            }
            .padding(14)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 14).padding(.top, 84)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private var deletingFile: Binding<Bool> {
        Binding<Bool>(get: { doomedFile != nil }, set: { if !$0 { doomedFile = nil } })
    }
    private var deletingNote: Binding<Bool> {
        Binding<Bool>(get: { doomed != nil }, set: { if !$0 { doomed = nil } })
    }
    private var failing: Binding<Bool> {
        Binding<Bool>(get: { fault != nil }, set: { if !$0 { fault = nil } })
    }

    private var dialogs: some View {
        canvas
            .confirmationDialog("Delete this file?", isPresented: deletingFile, presenting: doomedFile) { asset in
                Button("Delete", role: .destructive) { host.deleteFiles([asset.id]) }
            } message: { asset in
                Text("\(asset.name) is removed for everyone.")
            }
            .confirmationDialog("Delete this message?", isPresented: deletingNote, presenting: doomed) { note in
                Button("Delete", role: .destructive) { remove(note) }
            } message: { _ in
                Text("It’s removed for everyone, along with any attached file.")
            }
            .alert("Couldn’t add that file", isPresented: failing) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(fault ?? "")
            }
    }

    private var importing: some View {
        dialogs
            .quickLookPreview($preview)
            .fileImporter(isPresented: $picking, allowedContentTypes: [UTType.item], allowsMultipleSelection: true) { result in
                imported(result)
            }
            .dropDestination(for: URL.self) { urls, _ in
                add(urls)
                return true
            }
    }

    private func imported(_ result: Result<[URL], any Error>) {
        do { add(try result.get()) } catch { fault = error.localizedDescription }
    }

    private func remove(_ note: Entry) {
        host.delete(note.id)
    }

    private func watchPaste() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, event.charactersIgnoringModifiers == "w" {
                NSApp.keyWindow?.close()
                return nil
            }
            guard onboarded, page == .chat, event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "v", paste() else { return event }
            return nil
        }
    }

    // Lay a picture of the old theme over each window, then fade it away.
    private func crossfade() {
        for window in NSApp.windows where window.isVisible {
            guard let view = window.contentView, let parent = view.superview,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let image = NSImage(size: view.bounds.size)
            image.addRepresentation(bitmap)
            let cover = NSImageView(frame: view.frame)
            cover.image = image
            cover.imageScaling = .scaleAxesIndependently
            cover.wantsLayer = true
            if themePickerFrame != .zero {
                let frame = themePickerFrame
                let y = view.bounds.height - frame.maxY
                let path = CGMutablePath()
                path.addRect(CGRect(origin: .zero, size: view.bounds.size))
                path.addRoundedRect(in: CGRect(x: frame.minX, y: y, width: frame.width, height: frame.height),
                                    cornerWidth: frame.height / 2, cornerHeight: frame.height / 2)
                let mask = CAShapeLayer()
                mask.path = path
                mask.fillRule = .evenOdd
                cover.layer?.mask = mask
            }
            parent.addSubview(cover, positioned: .above, relativeTo: view)
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.45
                cover.animator().alphaValue = 0
            }, completionHandler: { MainActor.assumeIsolated { cover.removeFromSuperview() } })
        }
        style()
    }

    // System follows macOS. Light and Dark override it for this app.
    private func style() {
        switch appearance {
        case "Light": NSApp.appearance = NSAppearance(named: .aqua)
        case "Dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }

    private var chat: some View {
        scroller
            .safeAreaBar(edge: .top) { header }
            .safeAreaBar(edge: .bottom) { compose }
            .overlay(alignment: .top) { controls }
    }

    private var scroller: some View {
        ScrollView { thread }
            .scrollIndicators(.hidden)
            .scrollPosition($position)
            .defaultScrollAnchor(.bottom)
            .scrollEdgeEffectStyle(.soft, for: .all)
            .animation(spring, value: messages.count)
            .onChange(of: messages.count) { _, _ in withAnimation(spring) { position.scrollTo(edge: .bottom) } }
            .contentShape(Rectangle())
            .onTapGesture { dismiss() }
            .simultaneousGesture(swipe)
    }

    private var recent: [(offset: Int, element: Entry)] {
        Array(messages.enumerated().suffix(limit))
    }

    private var thread: some View {
        let lastMine: UUID? = messages.last(where: { $0.side == "host" })?.id
        return LazyVStack(spacing: 2) {
            if messages.count > limit {
                Button { limit += 100 } label: {
                    Text("Show earlier messages").font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 14).frame(height: 30)
                        .contentShape(Capsule())
                        .glassEffect(.regular.interactive(), in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 8)
            }
            ForEach(recent, id: \.element.id) { pair in
                message(pair.element, pair.offset, saved: pair.element.id == lastMine)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func message(_ note: Entry, _ index: Int, saved: Bool) -> some View {
        row(note, index, saved: saved)
            .transition(entrance(note))
            // Messages blur progressively as they slide under the header.
            .visualEffect { content, proxy in
                let amount: CGFloat = fade(proxy.frame(in: .global).midY)
                let radius: CGFloat = amount * 12
                let strength: Double = 1 - Double(amount) * 0.35
                return content.blur(radius: radius).opacity(strength)
            }
    }

    private func entrance(_ note: Entry) -> AnyTransition {
        let anchor: UnitPoint = note.side == "host" ? .bottomTrailing : .bottomLeading
        let rise: AnyTransition = AnyTransition.offset(y: 44)
        let grow: AnyTransition = AnyTransition.scale(scale: 0.5, anchor: anchor)
        let insertion: AnyTransition = rise.combined(with: grow).combined(with: .opacity)
        let removal: AnyTransition = AnyTransition.scale(scale: 0.8).combined(with: .opacity)
        return AnyTransition.asymmetric(insertion: insertion, removal: removal)
    }

    private func dismiss() {
        withAnimation(spring) { expanded = false; info = false }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                drag = max(-72, min(0, value.translation.width))
            }
            .onEnded { _ in withAnimation(spring) { drag = 0 } }
    }

    private var header: some View {
        Button { move(.settings) } label: {
            GlassEffectContainer(spacing: 4) {
                VStack(spacing: -4) {
                    Logo(look: look, size: 52, liquid: true)
                    Text(title.isEmpty ? "Raindrops" : title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .glassEffect(.regular.interactive(), in: Capsule())
                }
            }
            .frame(maxWidth: 160)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 6)
    }

    // Drawn over the chat, so an open menu never changes the header's height.
    private var controls: some View {
        ZStack(alignment: .top) {
            HStack {
                Spacer()
                bell.padding(.trailing, 44).opacity(info ? 0 : 1)
            }
            HStack(alignment: .top) {
                menu
                Spacer()
                share
            }
        }
        .padding(.horizontal, 14)
    }

    private var bell: some View {
        circle(host.unread > 0 ? "bell.badge" : "bell") { move(.alerts) }
            .accessibilityLabel("Notifications, \(host.unread) unread")
    }

    private var alerts: some View {
        VStack(spacing: 12) {
            bar("Notifications") { Color.clear.frame(width: 36, height: 36) }
                .zIndex(1)
            if host.notices.isEmpty {
                Spacer()
                Text("Join requests show up here.").font(.system(size: 13)).foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(host.notices) { notice in
                            noticeRow(notice)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .onAppear { host.unread = 0 }
    }

    @ViewBuilder private func noticeRow(_ notice: Notice) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                initial(notice.name, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(notice.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(notice.outcome ?? notice.detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Text(notice.time.formatted(date: .omitted, time: .shortened)).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            if host.asks.contains(where: { $0.id == notice.id }) { answers(notice.id) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        Divider()
    }

    private func initial(_ name: String, size: CGFloat) -> some View {
        Text(String(name.prefix(1)).uppercased()).font(.system(size: size * 0.42, weight: .semibold))
            .frame(width: size, height: size)
            .background(.quaternary, in: Circle())
    }

    private func answers(_ id: UUID) -> some View {
        HStack(spacing: 8) {
            answer("Decline", ink: .primary, fill: Color.primary.opacity(0.12)) { host.decide(id, accept: false) }
            answer("Accept", ink: onAccent(look), fill: accent(look)) { host.decide(id, accept: true) }
        }
    }

    // Drawn by hand: the app's white tint washed out the system's prominent glass button.
    private func answer(_ name: String, ink: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                .frame(maxWidth: .infinity).frame(height: 32)
                .background(fill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var link: String { host.tunnel.isEmpty ? host.address : host.tunnel }

    private var compose: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                HStack(alignment: .bottom, spacing: 8) {
                    circle("plus") { picking = true }
                    field
                }
            }
            .animation(spring, value: draft.isEmpty)
        }
        .padding(14)
        .onAppear { typing = true }
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !staged.isEmpty { tray }
            HStack(alignment: .bottom, spacing: 6) {
                TextField(dropMode ? "Attach or paste a file" : "Type or paste a file", text: $text, axis: .vertical)
                    .disabled(dropMode)
                    .textFieldStyle(.plain).font(.system(size: 15)).lineLimit(1...6)
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .focused($typing)
                    .onSubmit(send)
                    .padding(.vertical, 9)
                if !draft.isEmpty || !staged.isEmpty { sendButton }
            }
        }
        .padding(.leading, 14).padding(.trailing, 5)
        .frame(minHeight: 36)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18))
    }

    private var tray: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(staged, id: \.self) { url in attachment(url) }
            }
            .padding(.top, 8)
        }
        .scrollIndicators(.hidden)
    }

    private var sendButton: some View {
        Button(action: send) {
            Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold)).foregroundStyle(onAccent(look))
                .frame(width: 28, height: 28).background(accent(look), in: Circle())
        }
        .buttonStyle(.plain)
        .padding(.bottom, 4)
        .transition(.scale.combined(with: .opacity))
    }

    private func attachment(_ url: URL) -> some View {
        let picture = icon(url.lastPathComponent) == "photo"
        return HStack(spacing: 8) {
            Thumb(url: url, symbol: icon(url.lastPathComponent))
                .frame(width: picture ? 76 : 40, height: picture ? 76 : 40)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            if !picture {
                Text(url.lastPathComponent).font(.system(size: 12)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 110)
                    .padding(.trailing, 20)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { withAnimation(spring) { staged.removeAll { $0 == url } } } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 16)).symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.65))
            }
            .buttonStyle(.plain).padding(3)
            .accessibilityLabel("Remove \(url.lastPathComponent)")
        }
        .help(url.lastPathComponent)
    }

    private func row(_ note: Entry, _ index: Int, saved: Bool) -> some View {
        let mine = note.side == "host"
        let prior = index > 0 ? messages[index - 1] : nil
        let next = index + 1 < messages.count ? messages[index + 1] : nil
        let first = prior?.side != note.side || prior?.name != note.name
        let last = next?.side != note.side || next?.name != note.name
        let gap = prior.map { note.time.timeIntervalSince($0.time) > 900 } ?? true

        let topPadding: CGFloat = first ? 8 : 0
        let shift: CGFloat = mine ? drag : 0
        let timeOffset: CGFloat = 84 + drag

        return VStack(spacing: 2) {
            if gap {
                Text(note.time.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.vertical, 10)
            }
            HStack(alignment: .bottom, spacing: 8) {
                if mine { Spacer(minLength: 64) }
                VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                    if !mine && first {
                        Text(note.name).font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 12)
                    }
                    bubble(note, tail: last)
                }
                if !mine { Spacer(minLength: 48) }
            }
            if saved {
                Text("Saved").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.top, topPadding)
        .offset(x: shift)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) {
                Text(note.time.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 10)).foregroundStyle(.secondary)
                .frame(width: 66)
                .offset(x: timeOffset)
        }
    }

    private func bubble(_ note: Entry, tail: Bool) -> some View {
        let shape = Bubble(mine: note.side == "host", tail: tail)

        return face(note, shape: shape)
            .contentShape(shape)
            .onTapGesture { if let id = note.asset { show(id) } }
            .contextMenu { actions(note) }
    }

    @ViewBuilder private func face(_ note: Entry, shape: Bubble) -> some View {
        let asset: Blob? = assets.first { $0.id == note.asset }
        if let asset, category(asset.name) == "Images" {
            Photo(path: assetPath(asset.id), name: asset.name)
        } else if asset == nil, emojiOnly(note.text) {
            Text(note.text).font(.system(size: 48))
        } else {
            let mine: Bool = note.side == "host"
            let ink: Color = mine ? onAccent(look) : Color.primary
            let fill: Color = mine ? accent(look) : Color.gray.opacity(0.22)
            words(note, asset: asset)
                .font(.system(size: 15))
                .foregroundStyle(ink)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(fill, in: shape)
        }
    }

    // Like iMessage: up to three emoji on their own are shown large, without a bubble.
    private func emojiOnly(_ text: String) -> Bool {
        let characters = text.filter { !$0.isWhitespace }
        return (1...3).contains(characters.count) && characters.allSatisfy({ character in
            guard let first = character.unicodeScalars.first else { return false }
            return first.properties.isEmojiPresentation || (first.properties.isEmoji && character.unicodeScalars.count > 1)
        })
    }

    @ViewBuilder private func words(_ note: Entry, asset: Blob?) -> some View {
        if let asset {
            let title: String = asset.name + "  " + size(asset.bytes)
            Label(title, systemImage: icon(asset.name)).lineLimit(1)
        } else {
            Text(note.text)
        }
    }

    @ViewBuilder private func actions(_ note: Entry) -> some View {
        Button("Copy", systemImage: "doc.on.doc") { copy(label(note)) }
        if let id = note.asset {
            Button("Show in Finder", systemImage: "folder") { host.reveal(id) }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { doomed = note }
    }

    private var menu: some View {
        morph(expanded, "Menu", page == .chat ? "ellipsis" : "chevron.left", .topLeading) {
            if page == .chat { expanded = true; info = false } else { move(.chat) }
        } content: {
            item("Attachments", "paperclip") { move(.files) }.modifier(glow("files"))
            item("Notifications", "bell") { move(.alerts) }.modifier(glow("alerts"))
            item("Settings", "gearshape") { move(.settings) }.modifier(glow("settings"))
        }
    }

    private var share: some View {
        morph(info, "Share link", "link", .topTrailing) {
            info = true
            qr = false
            copied = false
            expanded = false
        } content: {
            ZStack(alignment: .top) {
                if qr { qrPanel.transition(.blurReplace) }
                else { VStack(spacing: 2) { linkItems }.transition(.blurReplace) }
            }
        }
    }

    @ViewBuilder private var linkItems: some View {
        MaskText(text: link.isEmpty ? "Sharing is off" : link)
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .padding(8)
        copyButton.modifier(glow("copy"))
        ShareLink(item: link) { line("Share", "square.and.arrow.up") }
            .buttonStyle(.plain)
            .modifier(glow("share"))
        item("Show QR", "qrcode") {
            hovered = nil
            withAnimation(.snappy(duration: 0.18)) { qr = true }
        }
            .modifier(glow("code"))
            .disabled(link.isEmpty)
        Button {
            copied = false
            if host.starting || !host.tunnel.isEmpty { host.stopTunnel() } else { host.startTunnel() }
        } label: {
            HStack(spacing: 8) {
                MaskIcon(symbol: host.starting ? "ellipsis" : host.tunnel.isEmpty ? "globe" : "stop.circle")
                MaskText(text: host.starting ? "Connecting…" : host.tunnel.isEmpty ? "Start internet link" : "Stop internet link")
            }
            .font(.system(size: 14, weight: .medium))
            .padding(.horizontal, 12).frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(glow("tunnel"))
        if !host.error.isEmpty {
            Text(host.error).font(.system(size: 11)).foregroundStyle(.secondary).padding(8)
        }
    }

    private var qrPanel: some View {
        VStack(spacing: 8) {
            if let image = qrImage(link) {
                Image(nsImage: image).interpolation(.none).resizable().scaledToFit()
                    .padding(12)
                    .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("QR code for \(link)")
                    .onTapGesture { withAnimation(.snappy(duration: 0.18)) { qr = false } }
            }
        }
    }

    private func qrImage(_ value: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }

    private var copyButton: some View {
        Button {
            guard !link.isEmpty else { return }
            copy(link)
            copies += 1
            let current = copies
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                if current == copies { copied = false }
            }
        } label: {
            HStack(spacing: 8) {
                MaskIcon(symbol: copied ? "checkmark" : "doc.on.doc")
                MaskText(text: copied ? "Link copied" : "Copy link")
            }
            .font(.system(size: 14, weight: .medium))
            .padding(.horizontal, 12).frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func morph(_ open: Bool, _ name: String, _ symbol: String, _ anchor: UnitPoint, action: @escaping () -> Void, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 2) {
            if open {
                VStack(spacing: 2, content: content)
                    .background { Highlight(id: hovered, space: space, shape: RoundedRectangle(cornerRadius: 12, style: .continuous)) }
                    .padding(6).frame(width: 200)
                    .transition(.scale(scale: 0.2, anchor: anchor).combined(with: .opacity))
            } else {
                Button {
                    hovered = nil
                    withAnimation(.snappy(duration: 0.18)) { action() }
                } label: {
                    Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .transition(.opacity)
            }
        }
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func glow(_ id: String) -> Glow {
        Glow(id: id, hovered: $hovered, space: space)
    }

    private func line(_ name: String, _ symbol: String) -> some View {
        Label(name, systemImage: symbol)
            .font(.system(size: 14, weight: .medium))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).frame(height: 36)
            .contentShape(Rectangle())
    }

    private func item(_ name: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { line(name, symbol) }.buttonStyle(.plain)
    }

    private func bar(_ name: String, @ViewBuilder trailing: () -> some View) -> some View {
        ZStack(alignment: .top) {
            Text(name).font(.headline).frame(height: 36)
            HStack(alignment: .top) {
                menu
                Spacer()
                trailing()
            }
        }
        .frame(height: 36, alignment: .top)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private func tile(_ asset: Blob) -> some View {
        Button { show(asset.id) } label: {
            Color.gray.opacity(0.15)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    Thumb(url: URL(fileURLWithPath: assetPath(asset.id)), name: asset.name, symbol: icon(asset.name))
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .help(asset.name)
        .contextMenu {
            Button("Show in Finder", systemImage: "folder") { host.reveal(asset.id) }
            Button("Delete", systemImage: "trash", role: .destructive) { doomedFile = asset }
        }
    }

    private func paste() -> Bool {
        let board = NSPasteboard.general
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            add(urls)
            return true
        }
        if let string = board.string(forType: .string), string.count > 600 {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            let url = folder.appending(path: "Pasted text.txt")
            guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
                  (try? string.write(to: url, atomically: true, encoding: .utf8)) != nil else { return false }
            add([url])
            return true
        }
        guard board.string(forType: .string) == nil,
              let data = NSImage(pasteboard: board)?.tiffRepresentation,
              let image = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else { return false }
        let url = FileManager.default.temporaryDirectory.appending(path: "Pasted-\(UUID().uuidString.prefix(8)).png")
        guard (try? image.write(to: url)) != nil else { return false }
        add([url])
        return true
    }

    private var found: [Blob] {
        var list: [Blob] = assets.filter { asset in matches(asset) }
        switch order {
        case "Newest": list.reverse()
        case "Name": list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case "Largest": list.sort { $0.bytes > $1.bytes }
        default: break
        }
        return list
    }

    private func matches(_ asset: Blob) -> Bool {
        if kind != "All" && category(asset.name) != kind { return false }
        if query.isEmpty || asset.name.localizedCaseInsensitiveContains(query) { return true }
        let text = asset.name + "\n" + (host.words[asset.id] ?? "")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { term in
            let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: String(term))
            return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    private var files: some View {
        grid
            .safeAreaBar(edge: .top) {
                VStack(spacing: 12) {
                    bar("Attachments") { circle("plus") { picking = true } }
                        .zIndex(1)
                    search.padding(.horizontal, 14)
                }
                .padding(.bottom, 10)
            }
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $query).textFieldStyle(.plain).font(.system(size: 15))
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .glassEffect(.regular, in: Capsule())
        .padding(.trailing, 44)
        .overlay(alignment: .trailing) { filter }
    }

    private var grid: some View {
        let columns: [GridItem] = Array(repeating: GridItem(.flexible(), spacing: 4), count: 3)
        return ScrollView {
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(found) { asset in
                    // The same progressive blur the messages get under their header.
                    tile(asset).visualEffect { content, proxy in
                        let amount: CGFloat = fade(proxy.frame(in: .global).midY)
                        return content.blur(radius: amount * 12).opacity(1 - Double(amount) * 0.35)
                    }
                }
            }
            .padding([.horizontal, .bottom], 14)
        }
        .scrollIndicators(.hidden)
        .scrollEdgeEffectStyle(.soft, for: .all)
    }

    private var filter: some View {
        Dropdown(sections: [(["All", "Images", "Videos", "Audio", "Documents", "Other"], $kind),
                            (["Newest", "Oldest", "Name", "Largest"], $order)]) {
            Image(systemName: kind == "All" ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 15, weight: .medium)).frame(width: 36, height: 36)
        }
        .accessibilityLabel("Filter: \(kind), \(order)")
    }

    private func category(_ name: String) -> String {
        guard let type = UTType(filenameExtension: URL(fileURLWithPath: name).pathExtension) else { return "Other" }
        if type.conforms(to: .image) { return "Images" }
        if type.conforms(to: .movie) { return "Videos" }
        if type.conforms(to: .audio) { return "Audio" }
        if [UTType.pdf, .text, .presentation, .spreadsheet, .compositeContent].contains(where: { type.conforms(to: $0) }) { return "Documents" }
        return "Other"
    }

    private func circle(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .frame(width: 36, height: 36)
                .contentShape(Circle())
                .glassEffect(.regular.interactive(), in: Circle())
        }
        .buttonStyle(.plain)
    }

    private func send() {
        let value = draft
        let picked = staged
        guard !value.isEmpty || !picked.isEmpty else { return }
        withAnimation(spring) { text = "" }
        staged = []
        host.post(value, files: picked)
        typing = true
    }

    private func show(_ id: UUID) {
        Task { preview = await host.file(id) }
    }

    private func add(_ urls: [URL]) {
        withAnimation(spring) {
            staged += urls.filter { !staged.contains($0) }
            page = .chat
        }
    }

    private func move(_ value: Page) {
        withAnimation(spring) {
            page = value
            expanded = false
            info = false
        }
    }

    private func label(_ note: Entry) -> String {
        assets.first { $0.id == note.asset }?.name ?? note.text
    }

    private func assetPath(_ id: UUID) -> String { URL.applicationSupportDirectory.appending(path: "Raindrops/Files/\(id.uuidString)").path }

    private func update() { host.configure(pin: code, approval: approval) }

    private func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    private func icon(_ name: String) -> String {
        let kind = UTType(filenameExtension: URL(fileURLWithPath: name).pathExtension)
        if kind?.conforms(to: .image) == true { return "photo" }
        if kind?.conforms(to: .movie) == true { return "film" }
        if kind?.conforms(to: .audio) == true { return "waveform" }
        return "doc.text"
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct InfoTip: View {
    let text: String
    @State private var shown = false
    @State private var hovering = false

    var body: some View {
        Image(systemName: "info.circle")
            .foregroundStyle(.secondary)
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if !inside { shown = false }
            }
            .task(id: hovering) {
                guard hovering else { return }
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { shown = true }
            }
            .onTapGesture { shown = true }
            .popover(isPresented: $shown, arrowEdge: .top) {
                Text(text).font(.caption).fixedSize().padding(10)
            }
            .accessibilityLabel(text)
    }
}

private struct Onboarding: View {
    let done: () -> Void
    @State private var step = 0
    @AppStorage("logo") private var look = "000000,ffffff"
    @AppStorage("pin") private var pin = false
    @AppStorage("pinCode") private var code = ""
    @AppStorage("approval") private var approval = false

    private let spring = Animation.spring(response: 0.35, dampingFraction: 0.85)

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Group {
                switch step {
                case 0:
                    page("Welcome to Raindrops", "Chat and share files with people, straight from your Mac.") {
                        Logo(look: look, size: 96, liquid: true)
                    }
                case 1:
                    page("Share your link", "Use the link button to copy it or show a QR code. Press ⌘W and Raindrops keeps running in the menu bar.") {
                        Image(systemName: "qrcode").font(.system(size: 40))
                            .frame(width: 96, height: 96)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                default:
                    page("Choose who gets in", "You can change these later in Settings.") { choices }
                }
            }
            .id(step)
            .transition(.blurReplace)
            Spacer()
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule().fill(Color.primary.opacity(index == step ? 0.8 : 0.2))
                        .frame(width: index == step ? 18 : 6, height: 6)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(step + 1) of 3")
            Button {
                if step < 2 { withAnimation(spring) { step += 1 } } else { done() }
            } label: {
                Text(step < 2 ? "Continue" : "Get Started").font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 40)
                    .contentShape(Capsule())
                    .glassEffect(.regular.interactive(), in: Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var choices: some View {
        VStack(spacing: 0) {
            choice(pin ? "Require a PIN: \(code)" : "Require a PIN", $pin)
            Divider()
            choice("Approve each guest", $approval)
        }
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func choice(_ name: String, _ value: Binding<Bool>) -> some View {
        HStack {
            Text(name)
            Spacer()
            Toggle(name, isOn: value).labelsHidden().toggleStyle(.switch)
        }
        .padding(14)
    }

    private func page(_ title: String, _ detail: String, @ViewBuilder art: () -> some View) -> some View {
        VStack(spacing: 14) {
            art()
            Text(title).font(.title2.bold()).padding(.top, 8)
            Text(detail).font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct Panel: View {
    @ObservedObject var host: Service
    @AppStorage("title") private var title = ""
    @AppStorage("logo") private var look = "000000,ffffff"
    @AppStorage("pin") private var pin = false
    @AppStorage("pinCode") private var code = ""
    @AppStorage("approval") private var approval = false
    @AppStorage("sharing") private var sharing = true
    @AppStorage("dropMode") private var dropMode = false
    @AppStorage("messageSound") private var messageSound = "Pop"
    @AppStorage("joinSound") private var joinSound = "Submarine"
    @State private var clearingChat = false
    @State private var clearingFiles = false
    @State private var roll = false
    @State private var picked = "System"
    @State private var scrolled: CGFloat = 0
    @State private var hovered: String?
    @AppStorage("appearance") private var appearance = "System"
    @Namespace private var ring

    private let looks: [String] = ["000000,ffffff", "ffffff,111111", "1c2b4a,9ec5ff", "0f3d3e,a7f3d0", "3b0d2e,ffb3d1", "2f6bff,ffffff", "6d5efc,ffffff", "ff5e7a,ffffff", "ff9f45,fff7e6", "e8dcc8,3a2f22"]
    private let slide = Animation.spring(response: 0.32, dampingFraction: 0.78)

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Logo(look: look, size: 80).headerBlur(scrolled)
                TextField("Raindrops", text: $title).textFieldStyle(.plain)
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .multilineTextAlignment(.center).font(.title3.bold())
                    .padding(10).glassEffect(.regular, in: Capsule())
                    .headerBlur(scrolled)
                card { swatches }
                themeRow
                card { access }
                card { sounds }
                card { clearing }
                if !host.error.isEmpty { Text(host.error).font(.caption).foregroundStyle(.secondary) }
                if !host.asks.isEmpty {
                    card { requests }
                }
            }
            .padding(14)
        }
        .scrollIndicators(.hidden)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            min(max((geometry.contentOffset.y + geometry.contentInsets.top) / 30, 0), 1)
        } action: { _, value in scrolled = value }
        .animation(.smooth(duration: 0.4), value: look)
        .onAppear { if title == "Raindrops" { title = "" } }
    }

    private var swatches: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(looks, id: \.self) { swatch($0) }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04),
                                   .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .onHover { inside in
            if !inside { withAnimation(slide) { hovered = nil } }
        }
    }

    private func swatch(_ value: String) -> some View {
        Button { withAnimation(slide) { look = value } } label: {
            Logo(look: value, size: 42)
                .scaleEffect(look == value ? 1 : hovered == value ? 0.94 : 0.84)
                .frame(width: 52, height: 52)
                .background {
                    if look == value {
                        Circle().fill(Color.primary.opacity(0.18)).matchedGeometryEffect(id: "chosen", in: ring)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Theme \((looks.firstIndex(of: value) ?? 0) + 1)")
        .accessibilityAddTraits(look == value ? .isSelected : [])
        .onHover { inside in
            if inside { withAnimation(slide) { hovered = value } }
        }
    }

    private var themeRow: some View {
        HStack(spacing: 0) {
            ForEach(["System", "Light", "Dark"], id: \.self) { value in
                Button { withAnimation(slide) { picked = value }
                    appearance = value } label: {
                    Text(value).font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .background {
                            if picked == value {
                                Capsule().fill(Color.primary.opacity(0.14)).matchedGeometryEffect(id: "appearance", in: ring)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(picked == value ? .isSelected : [])
            }
        }
        .padding(4)
        .glassEffect(.regular.interactive(), in: Capsule())
        .onAppear { picked = appearance }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { themePickerFrame = $0 }
        .onDisappear { themePickerFrame = .zero }
        .headerBlur(scrolled)
    }

    @ViewBuilder private var access: some View {
        row("Sharing", Binding(get: { sharing }, set: { on in
            sharing = on
            if on { host.start(pin: pin ? code : nil, approval: approval) } else { host.stop() }
        }))
        Divider()
        HStack(spacing: 10) {
            Text("Require a PIN")
            Spacer()
            if pin {
                Slots(code: code, roll: roll)
                    .id(code)
                    .transition(.opacity.animation(.easeInOut(duration: 0.25)))
            }
            Toggle("Require a PIN", isOn: Binding(get: { pin }, set: { on in
                if on {
                    let old = code
                    repeat { code = String(format: "%04d", Int.random(in: 0...9999)) } while code == old
                }
                roll = on
                pin = on
            })).labelsHidden().toggleStyle(.switch)
        }
        .frame(height: 50).padding(.horizontal, 14)
        Divider()
        row("Approve each guest", $approval)
        Divider()
        HStack(spacing: 6) {
            Text("Drop-only mode")
            InfoTip(text: "Guests can only view and download your files.")
            Spacer()
            Toggle("Drop-only mode", isOn: $dropMode).labelsHidden().toggleStyle(.switch)
        }
        .padding(14)
    }

    @ViewBuilder private var sounds: some View {
        sound("Message sound", $messageSound)
        Divider()
        sound("Join sound", $joinSound)
    }

    @ViewBuilder private var clearing: some View {
        destructive("Clear all chats") { clearingChat = true }
            .confirmationDialog("Clear all chats?", isPresented: $clearingChat) {
                Button("Clear chats", role: .destructive) { host.clearChat() }
            } message: { Text("Messages are removed for everyone. Files stay in Attachments.") }
        Divider()
        destructive("Clear all attachments") { clearingFiles = true }
            .confirmationDialog("Clear all attachments?", isPresented: $clearingFiles) {
                Button("Clear attachments", role: .destructive) { host.deleteFiles() }
            } message: { Text("Every shared file is deleted for everyone. Text messages stay.") }
    }

    private var requests: some View {
        ForEach(host.asks) { ask in
            request(ask)
        }
    }

    @ViewBuilder private func request(_ ask: Ask) -> some View {
        HStack {
            Text(ask.name).lineLimit(1)
            Spacer()
            Button("Decline") { host.decide(ask.id, accept: false) }
            Button("Accept") { host.decide(ask.id, accept: true) }
        }
        .padding(14)
        if ask.id != host.asks.last?.id { Divider() }
    }

    private func sound(_ name: String, _ value: Binding<String>) -> some View {
        HStack {
            Text(name)
            Spacer()
            Dropdown(sections: [(["Pop", "Tink", "Bottle", "Glass", "Ping", "Purr", "Submarine", "Hero"], value)]) {
                HStack(spacing: 6) {
                    Text(value.wrappedValue)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .padding(.horizontal, 12).frame(height: 30)
            }
            .accessibilityLabel(name)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .onChange(of: value.wrappedValue) { _, new in NSSound(named: new)?.play() }
    }

    private func destructive(_ name: String, action: @escaping () -> Void) -> some View {
        Button(role: .destructive, action: action) {
            Text(name).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(14).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func card(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: .infinity)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .headerBlur(scrolled)
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: pin)
    }

    private func row(_ name: String, _ value: Binding<Bool>) -> some View {
        HStack {
            Text(name)
            Spacer()
            Toggle(name, isOn: value).labelsHidden().toggleStyle(.switch)
        }
        .padding(14)
    }
}

@MainActor private let pictures: NSCache<NSString, NSImage> = {
    let cache = NSCache<NSString, NSImage>()
    cache.countLimit = 200
    return cache
}()

// Decodes a downsized picture once, then reuses it.
@MainActor private func picture(_ url: URL, name: String?) async -> NSImage? {
    if let hit = pictures.object(forKey: url.path as NSString) { return hit }
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    let data: Data?
    if let name { data = await Thumbnail.stored(url.path, name: name) }
    else { data = await Thumbnail.png(url, size: 300) }
    guard let image = data.flatMap({ NSImage(data: $0) }) else { return nil }
    pictures.setObject(image, forKey: url.path as NSString)
    return image
}

private struct Thumb: View {
    var url: URL
    var name: String?
    var symbol: String
    @State private var image: NSImage?

    init(url: URL, name: String? = nil, symbol: String) {
        self.url = url
        self.name = name
        self.symbol = symbol
    }

    var body: some View {
        Color.gray.opacity(0.15)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: symbol).font(.title3).foregroundStyle(.secondary)
                }
            }
            .clipped()
            .task(id: url) { image = await picture(url, name: name) }
    }
}

private struct Photo: View {
    let path: String
    let name: String
    @State private var image: NSImage?

    init(path: String, name: String) {
        self.path = path
        self.name = name
        _image = State(initialValue: pictures.object(forKey: path as NSString))
    }

    var body: some View {
        Group {
            if let image {
                // Size the frame to the picture, so it hugs its own side of the chat.
                let fit = min(250 / max(image.size.width, 1), 300 / max(image.size.height, 1), 1)
                Image(nsImage: image).resizable()
                    .frame(width: image.size.width * fit, height: image.size.height * fit)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
            } else {
                RoundedRectangle(cornerRadius: 18).fill(.quaternary).frame(width: 220, height: 160)
            }
        }
        .task(id: path) { image = await picture(URL(fileURLWithPath: path), name: name) }
    }
}

// The logo choice is also the app theme. Black and white stay monochrome.
private let accents = ["1c2b4a": 0x3d6bd6, "0f3d3e": 0x0f8a7e, "3b0d2e": 0xc2307a, "2f6bff": 0x2f6bff, "6d5efc": 0x6d5efc, "ff5e7a": 0xff4d6d, "ff9f45": 0xe57f18, "e8dcc8": 0x8a6a45]
private func fade(_ y: CGFloat) -> CGFloat {
    let raw: CGFloat = (111 - y) / 90
    return min(max(raw, 0), 1)
}
private func themed(_ look: String) -> Bool { accents[String(look.prefix(6))] != nil }
private func accent(_ look: String) -> Color {
    guard let value = accents[String(look.prefix(6))] else { return .primary }
    return Color(red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
}
private func onAccent(_ look: String) -> Color { themed(look) ? .white : Color(nsColor: .textBackgroundColor) }

private struct Blurred: ViewModifier {
    let y: CGFloat
    let hidden: Bool
    func body(content: Content) -> some View {
        content.blur(radius: hidden ? 4 : 0).opacity(hidden ? 0 : 1).offset(y: y)
    }
}

private extension AnyTransition {
    static var maskSlide: AnyTransition {
        let rest = Blurred(y: 0, hidden: false)
        let enter = AnyTransition.modifier(active: Blurred(y: 9, hidden: true), identity: rest)
        let leave = AnyTransition.modifier(active: Blurred(y: -9, hidden: true), identity: rest)
        return .asymmetric(insertion: enter.animation(.spring(response: 0.34, dampingFraction: 0.82).delay(0.09)),
                           removal: leave.animation(.easeIn(duration: 0.12)))
    }
}

private struct MaskIcon: View {
    let symbol: String

    var body: some View {
        ZStack {
            Image(systemName: symbol).id(symbol).transition(.maskSlide)
        }
        .frame(width: 18, height: 18)
        .animation(.smooth(duration: 0.35), value: symbol)
    }
}

// New text rises into a fixed mask while the old text leaves it.
private struct MaskText: View {
    let text: String

    var body: some View {
        ZStack(alignment: .leading) {
            Text(text).lineLimit(1).truncationMode(.middle)
                .id(text)
                .transition(.maskSlide)
        }
        .frame(maxWidth: .infinity, minHeight: 18, maxHeight: 18, alignment: .leading)
        .animation(.smooth(duration: 0.35), value: text)
    }
}

// A slot machine for the PIN. Reels spin only when `roll` is true and stop left to right.
struct Slots: View {
    let code: String
    let roll: Bool

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(code.enumerated()), id: \.offset) { index, character in
                Reel(digit: character.wholeNumberValue ?? 0, index: index, roll: roll)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("PIN \(code)")
        .contextMenu {
            Button("Copy PIN") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code, forType: .string)
            }
        }
    }

}

private struct Reel: View {
    let digit: Int
    let index: Int
    let roll: Bool
    @State private var position: Double
    @State private var spinning: Bool

    static func duration(_ index: Int) -> Double { 0.4 + Double(index) * 0.07 }

    init(digit: Int, index: Int, roll: Bool) {
        self.digit = digit
        self.index = index
        self.roll = roll
        _position = State(initialValue: Double(roll ? digit + 4 : digit))
        _spinning = State(initialValue: roll)
    }

    var body: some View {
        Strip(position: position)
            .blur(radius: spinning ? 0.8 : 0)
            .frame(width: 19, height: 28)
            .background(Color(nsColor: .windowBackgroundColor))
            // Shading at the top and bottom makes the reel look curved.
            .overlay {
                LinearGradient(colors: [.black.opacity(0.28), .clear, .clear, .black.opacity(0.28)],
                               startPoint: .top, endPoint: .bottom)
            }
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .task { await spin() }
    }

    private func spin() async {
        guard roll, spinning else { return }
        let target = Double(digit + 10)
        let time = Self.duration(index)
        // Ease all the way into the digit, with no snap at the end.
        withAnimation(.timingCurve(0.3, 0.35, 0.15, 1, duration: time)) { position = target }
        withAnimation(.easeInOut(duration: time * 0.8)) { spinning = false }
        try? await Task.sleep(for: .seconds(time * 0.85))
        guard !Task.isCancelled else { return }
        NSSound(named: "Tink")?.play()
    }
}

// Animatable, so every digit between the start and the target scrolls past.
private struct Strip: View, Animatable {
    nonisolated var position: Double

    nonisolated var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        let base = Int(position.rounded(.down))
        let part = position - Double(base)
        ZStack {
            ForEach(-1...2, id: \.self) { step in
                Text("\(((base + step) % 10 + 10) % 10)")
                    .font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit()
                    .frame(width: 19, height: 28)
                    .offset(y: (part - Double(step)) * 28)
            }
        }
    }
}

private struct Dropdown<Face: View>: View {
    let sections: [(options: [String], value: Binding<String>)]
    @ViewBuilder var face: () -> Face
    @State private var open = false
    @State private var hovered: String?
    @Namespace private var space

    var body: some View {
        Button { open.toggle() } label: { face().contentShape(Capsule()) }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Capsule())
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(spacing: 2) {
                    ForEach(sections.indices, id: \.self) { index in
                        if index > 0 { Divider().padding(.vertical, 4) }
                        ForEach(sections[index].options, id: \.self) { row($0, sections[index].value) }
                    }
                }
                .background { Highlight(id: hovered, space: space, shape: ConcentricRectangle(corners: .concentric(minimum: 12), isUniform: true)) }
                .padding(6).frame(width: 170)
            }
    }

    private func row(_ option: String, _ value: Binding<String>) -> some View {
        Button {
            withAnimation(.snappy) { value.wrappedValue = option }
            if sections.count == 1 { open = false }
        } label: {
            HStack {
                Text(option)
                Spacer()
                if value.wrappedValue == option { Image(systemName: "checkmark").transition(.scale) }
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 10).frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(Glow(id: option, hovered: $hovered, space: space))
    }
}

private struct Highlight<Outline: Shape>: View {
    let id: String?
    let space: Namespace.ID
    let shape: Outline

    var body: some View {
        if let id {
            shape.fill(Color.primary.opacity(0.1))
                .matchedGeometryEffect(id: id, in: space, isSource: false)
                .allowsHitTesting(false)
        }
    }
}

private struct Glow: ViewModifier {
    let id: String
    @Binding var hovered: String?
    let space: Namespace.ID
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content
            .matchedGeometryEffect(id: id, in: space)
            .onHover { inside in
                if inside && enabled { withAnimation(.snappy(duration: 0.2)) { hovered = id } }
            }
    }
}

@MainActor private var themePickerFrame = CGRect.zero

private extension View {
    // The chat's progressive blur, applied only once the page has scrolled.
    func headerBlur(_ scrolled: CGFloat) -> some View {
        visualEffect { content, proxy in
            let amount = fade(proxy.frame(in: .global).midY) * scrolled
            return content.blur(radius: amount * 12).opacity(1 - Double(amount) * 0.35)
        }
    }
}

private struct WindowButtonsHidden: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window?.standardWindowButton(kind)?.isHidden = true
            }
            let selector = NSSelectorFromString("_setCornerRadius:")
            guard let window, window.responds(to: selector) else { return }
            typealias Function = @convention(c) (NSWindow, Selector, CGFloat) -> Void
            unsafeBitCast(window.method(for: selector), to: Function.self)(window, selector, 32)
            window.invalidateShadow()
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}

private struct Logo: View {
    var look: String
    var size: CGFloat
    var liquid = false

    var body: some View {
        let parts = look.split(separator: ",")
        let mark = Emblem().fill(shade(parts.last))
            .frame(width: size * 0.68, height: size * 0.68)
            .frame(width: size, height: size)
        if liquid {
            mark.glassEffect(.regular.tint(shade(parts.first).opacity(0.75)).interactive(), in: Circle())
        } else {
            mark.background(shade(parts.first), in: Circle())
                .overlay(Circle().strokeBorder(.gray.opacity(0.45)))
        }
    }
    private func shade(_ hex: Substring?) -> Color {
        let value = Int(hex ?? "0", radix: 16) ?? 0
        return Color(red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }
}

private struct Emblem: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = rect.width / 340
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + (x - 80) * scale, y: rect.minY + (y - 80) * scale) }
        var path = Path()
        path.move(to: at(250.5, 106))
        path.addCurve(to: at(402.959, 255.027), control1: at(333.563, 106), control2: at(401.113, 172.408))
        path.addLine(to: at(403, 255.027))
        path.addLine(to: at(403, 370.586))
        path.addLine(to: at(402.983, 370.586))
        path.addCurve(to: at(397.205, 381.874), control1: at(402.792, 374.932), control2: at(400.744, 379.08))
        path.addCurve(to: at(387.739, 385.168), control1: at(394.455, 384.055), control2: at(391.104, 385.168))
        path.addCurve(to: at(380.374, 383.271), control1: at(385.213, 385.168), control2: at(382.677, 384.542))
        path.addCurve(to: at(353.508, 376.048), control1: at(371.692, 378.478), control2: at(362.652, 376.048))
        path.addCurve(to: at(316.445, 390.414), control1: at(340.022, 376.048), control2: at(326.861, 381.147))
        path.addCurve(to: at(306.31, 394.267), control1: at(313.574, 392.971), control2: at(309.949, 394.267))
        path.addCurve(to: at(297.342, 391.349), control1: at(303.173, 394.267), control2: at(300.026, 393.301))
        path.addCurve(to: at(294.815, 389.59), control1: at(296.509, 390.743), control2: at(295.666, 390.158))
        path.addCurve(to: at(250.5, 376.119), control1: at(283.399, 381.258), control2: at(267.756, 376.119))
        path.addCurve(to: at(206.407, 389.427), control1: at(233.356, 376.119), control2: at(217.804, 381.19))
        path.addCurve(to: at(203.646, 391.343), control1: at(205.477, 390.044), control2: at(204.556, 390.682))
        path.addCurve(to: at(194.679, 394.261), control1: at(200.962, 393.295), control2: at(197.815, 394.261))
        path.addCurve(to: at(184.543, 390.408), control1: at(191.044, 394.261), control2: at(187.42, 392.965))
        path.addCurve(to: at(147.48, 376.042), control1: at(174.127, 381.146), control2: at(160.966, 376.042))
        path.addCurve(to: at(120.614, 383.266), control1: at(138.335, 376.042), control2: at(129.297, 378.472))
        path.addCurve(to: at(113.248, 385.162), control1: at(118.311, 384.536), control2: at(115.774, 385.162))
        path.addCurve(to: at(103.783, 381.873), control1: at(109.883, 385.162), control2: at(106.538, 384.048))
        path.addCurve(to: at(98.0176, 370.586), control1: at(100.256, 379.079), control2: at(98.2102, 374.931))
        path.addLine(to: at(98, 370.586))
        path.addLine(to: at(98, 255.027))
        path.addLine(to: at(98.041, 255.027))
        path.addCurve(to: at(250.5, 106), control1: at(99.8871, 172.408), control2: at(167.437, 106))
        path.closeSubpath()
        path.move(to: at(198.651, 206.748))
        path.addCurve(to: at(187.4, 206.735), control1: at(195.923, 202.514), control2: at(190.137, 202.506))
        path.addCurve(to: at(161.146, 269.158), control1: at(176.598, 223.429), control2: at(161.146, 254.384))
        path.addCurve(to: at(193.036, 301.126), control1: at(161.147, 286.814), control2: at(175.427, 301.126))
        path.addCurve(to: at(224.925, 269.158), control1: at(210.645, 301.126), control2: at(224.925, 286.814))
        path.addCurve(to: at(198.651, 206.748), control1: at(224.925, 254.41), control2: at(209.371, 223.383))
        path.closeSubpath()
        path.move(to: at(312.947, 206.748))
        path.addCurve(to: at(301.696, 206.735), control1: at(310.219, 202.514), control2: at(304.433, 202.506))
        path.addCurve(to: at(275.442, 269.158), control1: at(290.894, 223.429), control2: at(275.442, 254.384))
        path.addCurve(to: at(307.332, 301.126), control1: at(275.443, 286.814), control2: at(289.723, 301.126))
        path.addCurve(to: at(339.221, 269.158), control1: at(324.941, 301.126), control2: at(339.221, 286.814))
        path.addCurve(to: at(312.947, 206.748), control1: at(339.221, 254.41), control2: at(323.667, 223.383))
        path.closeSubpath()
        return path
    }
}

private enum Page { case chat, files, settings, alerts }
private struct Bubble: Shape {
    var mine: Bool
    var tail: Bool

    func path(in rect: CGRect) -> Path {
        let body = Path(roundedRect: rect, cornerRadius: 18, style: .continuous)
        guard tail else { return body }
        var tip = Path()
        tip.move(to: CGPoint(x: rect.maxX - 14, y: rect.maxY - 16))
        tip.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - 14))
        tip.addQuadCurve(to: CGPoint(x: rect.maxX + 6, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY - 3))
        tip.addQuadCurve(to: CGPoint(x: rect.maxX - 13, y: rect.maxY - 3), control: CGPoint(x: rect.maxX - 4, y: rect.maxY + 2))
        tip.closeSubpath()
        if !mine {
            tip = tip.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.minX + rect.maxX, ty: 0))
        }
        return body.union(tip)
    }
}
