
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Home

struct Home: View {
    @EnvironmentObject var store: Store
    @State private var filter: DropFilter = .inbox
    @State private var query: String = ""
    @State private var isDropTarget: Bool = false

    private var visible: [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.files.filter { name in
            filter.matches(name)
                && (trimmed.isEmpty || name.localizedCaseInsensitiveContains(trimmed))
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(filter: $filter, query: $query)
                .frame(width: 248)

            InboxPane(filter: filter, query: query, files: visible, isDropTarget: isDropTarget)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 860, minHeight: 620)
        .onDrop(of: [.fileURL], isTargeted: $isDropTarget) { providers in
            Task {
                var urls: [URL] = []
                for provider in providers {
                    if let item = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier),
                       let data = item as? Data,
                       let url = URL(dataRepresentation: data, relativeTo: nil) {
                        urls.append(url)
                    } else if let url = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? URL {
                        urls.append(url)
                    }
                }
                if !urls.isEmpty {
                    await store.importFiles(urls)
                }
            }
            return true
        }
    }
}

// MARK: - Filters & file helpers

enum DropFilter: String, CaseIterable, Identifiable {
    case inbox, images, documents, folders

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inbox: return "Inbox"
        case .images: return "Images"
        case .documents: return "Documents"
        case .folders: return "Folders"
        }
    }

    var symbol: String {
        switch self {
        case .inbox: return "tray.full.fill"
        case .images: return "photo.fill"
        case .documents: return "doc.text.fill"
        case .folders: return "folder.fill"
        }
    }

    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "heic", "webp", "tiff", "bmp", "svg",
    ]

    private static let documentExtensions: Set<String> = [
        "txt", "md", "json", "swift", "js", "html", "css", "xml", "log", "py", "rs", "ts",
        "csv", "pdf", "rtf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "key", "pages", "numbers",
    ]

    func matches(_ name: String) -> Bool {
        switch self {
        case .inbox:
            return true
        case .images:
            return Self.imageExtensions.contains(DropFile.ext(name))
        case .documents:
            return Self.documentExtensions.contains(DropFile.ext(name))
        case .folders:
            return DropFile.isFolder(name)
        }
    }
}

enum DropFile {
    static func url(_ name: String) -> URL {
        Storage.location.appendingPathComponent(name)
    }

    static func ext(_ name: String) -> String {
        (name as NSString).pathExtension.lowercased()
    }

    static func isFolder(_ name: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url(name).path, isDirectory: &isDir) && isDir.boolValue
    }

    static func byteSize(_ name: String) -> Int64 {
        guard let attr = try? FileManager.default.attributesOfItem(atPath: url(name).path),
              let size = attr[.size] as? Int64
        else { return 0 }
        return size
    }

    static func sizeText(_ name: String) -> String {
        if isFolder(name) {
            let count = (try? FileManager.default.contentsOfDirectory(atPath: url(name).path).count) ?? 0
            return count == 1 ? "1 item" : "\(count) items"
        }
        let bytes = byteSize(name)
        guard bytes > 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject var store: Store
    @Binding var filter: DropFilter
    @Binding var query: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brandHeader

            searchField
                .padding(.horizontal, 14)
                .padding(.bottom, 10)

            ScrollView(.vertical) {
                VStack(spacing: 2) {
                    ForEach(DropFilter.allCases) { option in
                        SidebarRow(
                            title: option.title,
                            symbol: option.symbol,
                            count: store.files.filter(option.matches).count,
                            selected: filter == option
                        ) {
                            filter = option
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 2)
            }
            .scrollIndicators(.never)

            footer
        }
        .background(SidebarMaterial().ignoresSafeArea())
    }

    private var brandHeader: some View {
        HStack(spacing: 8) {
            LogoMark(size: 22)

            Text("Raindrops")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.primary)

            Spacer(minLength: 4)

            SoftIconButton(symbol: "folder", help: "Show drops in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([Storage.location])
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .padding(.top, 50)
        .padding(.bottom, 14)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Search", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.primary)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.field))
    }

    private var footer: some View {
        VStack(spacing: 2) {
            SidebarRow(title: "Clear Cache", symbol: "trash", tint: .red) {
                store.clear()
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }
}

struct SidebarRow: View {
    let title: String
    let symbol: String
    var count: Int? = nil
    var tint: Color? = nil
    var selected: Bool = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(iconTint)
                    .frame(width: 18)

                Text(title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(tint ?? Color.primary)

                Spacer(minLength: 4)

                if let count {
                    Text("\(count)")
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fill))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }

    private var iconTint: Color {
        if selected { return Theme.brand }
        return tint ?? .secondary
    }

    private var fill: Color {
        if selected { return Theme.selection }
        guard hovering else { return .clear }
        if tint != nil { return Color.red.opacity(0.12) }
        return Theme.rowHover
    }
}

struct LogoMark: View {
    var size: CGFloat

    var body: some View {
        if let url = Bundle.module.url(forResource: "Logo", withExtension: "svg"),
           let nsImage = NSImage(contentsOf: url) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "drop.fill")
                .font(.system(size: size * 0.8, weight: .semibold))
                .foregroundStyle(Theme.brand)
                .frame(width: size, height: size)
        }
    }
}

struct SoftIconButton: View {
    let symbol: String
    var help: String = ""
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(hovering ? Color.primary : Color.secondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(hovering ? Theme.rowHover : Color.clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(help)
    }
}

struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - Inbox pane

struct InboxPane: View {
    @EnvironmentObject var store: Store
    let filter: DropFilter
    let query: String
    let files: [String]
    let isDropTarget: Bool

    @State private var showCopied: Bool = false
    @State private var showPermissions: Bool = false
    @State private var linkHover = false
    @State private var regenerateTurns: Double = 0
    @Namespace private var glassSpace

    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.canvas

            AmbientBackdrop()

            VStack(spacing: 0) {
                header
                inboxBody
            }

            bottomBar
                .padding(.horizontal, 26)
                .padding(.bottom, 22)
                .frame(maxWidth: .infinity)

            if isDropTarget {
                dropBanner
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 84)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: isDropTarget)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(filter.title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.primary)

                Text(summary)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    tunnelButton
                    permissionsButton
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    private var summary: String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if store.files.isEmpty {
            return store.findingTunnel ? "Opening a public link…" : "Waiting for drops"
        }
        if files.isEmpty {
            return trimmed.isEmpty ? "Nothing here yet" : "No matches for “\(trimmed)”"
        }
        let total = files.reduce(Int64(0)) { $0 + DropFile.byteSize($1) }
        let size = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        return "\(files.count) \(files.count == 1 ? "item" : "items") · \(size)"
    }

    private var tunnelButton: some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                store.toggleTunnel()
            }
        } label: {
            HStack(spacing: 6) {
                ZStack {
                    if store.findingTunnel {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.6)
                            .tint(Theme.brand)
                            .transition(.opacity.combined(with: .scale(scale: 0.5)))
                    } else {
                        Image(systemName: "globe")
                            .font(.system(size: 12.5, weight: .semibold))
                            .symbolEffect(.bounce, value: store.isTunneling)
                            .transition(.opacity.combined(with: .scale(scale: 0.5)))
                    }
                }
                .frame(width: 14, height: 14)

                Text(tunnelTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize()
                    .geometryGroup()
                    .id(store.isTunneling)
                    .transition(.push(from: .bottom))
            }
            .foregroundStyle(store.isTunneling ? Theme.brand : Theme.onGlass)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassSurface(.regular.tint(store.isTunneling ? Theme.brand.opacity(0.3) : nil).interactive(), in: Capsule())
        .glassEffectID("tunnel", in: glassSpace)
        .help(store.isTunneling ? "Stop sharing outside this network" : "Get a public link anyone can open")
    }

    private var tunnelTitle: String {
        if store.findingTunnel { return "Opening…" }
        return store.isTunneling ? "Public" : "Go Public"
    }

    private var permissionsButton: some View {
        Button {
            showPermissions.toggle()
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Theme.onGlass)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassSurface(.regular.interactive(), in: Circle())
        .glassEffectID("permissions", in: glassSpace)
        .help("Guest permissions")
        .popover(isPresented: $showPermissions, arrowEdge: .bottom) {
            GuestPermissionsPopover()
                .environmentObject(store)
        }
    }

    // MARK: Inbox body

    @ViewBuilder
    private var inboxBody: some View {
        if files.isEmpty {
            EmptyState(query: query)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 40)
        } else {
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 168, maximum: 232), spacing: 16)],
                    spacing: 16
                ) {
                    ForEach(files, id: \.self) { name in
                        FileCard(name: name, store: store)
                            .transition(.scale(scale: 0.96).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 26)
                .padding(.top, 6)
                .padding(.bottom, 118)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: files)
            }
        }
    }

    private var dropBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .symbolEffect(.bounce, value: isDropTarget)

            Text("Drop to add to your inbox")
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(Theme.brand)
        .padding(.horizontal, 16)
        .frame(height: 40)
        .glassSurface(.regular.tint(Theme.brand.opacity(0.28)), in: Capsule())
        .allowsHitTesting(false)
    }

    // MARK: Bottom glass bar

    private var bottomBar: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                linkBar
                pinChip
            }
        }
        .frame(maxWidth: 700)
    }

    private var statusColor: Color {
        store.isTunneling ? Theme.brand : Color.green
    }

    private var linkText: String {
        if isDropTarget { return "Drop to add" }
        if showCopied { return "Copied Link!" }
        return store.host
    }

    private var linkBar: some View {
        Button(action: copyLink) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(statusColor.opacity(0.2))
                        .frame(width: 32, height: 32)

                    if store.findingTunnel {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.55)
                            .tint(Theme.brand)
                    } else {
                        Image(systemName: isDropTarget ? "arrow.down" : (store.isTunneling ? "globe" : "wifi"))
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(statusColor)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }

                Text(linkText)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.onGlass)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .contentTransition(.opacity)

                Spacer(minLength: 0)

                ZStack {
                    Circle()
                        .fill(showCopied ? Theme.brand.opacity(0.22) : Theme.glassWell)
                        .frame(width: 36, height: 36)

                    Image(systemName: showCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(showCopied ? Theme.brand : Theme.onGlass)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .frame(height: 52)
            .frame(maxWidth: .infinity)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassSurface(linkGlass, in: Capsule())
        .glassEffectID("link", in: glassSpace)
        .scaleEffect(scaleForLink)
        .onHover { hovering in
            withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                linkHover = hovering
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.78), value: showCopied)
        .animation(.spring(response: 0.3, dampingFraction: 0.78), value: isDropTarget)
        .help("Copy the share link")
        .accessibilityLabel("Share link, \(store.host)")
        .accessibilityHint("Copies the link")
    }

    private var linkGlass: Glass {
        var glass = Glass.regular.interactive()
        if store.isTunneling || store.findingTunnel {
            glass = glass.tint(Theme.brand.opacity(linkHover ? 0.32 : 0.24))
        } else if isDropTarget {
            glass = glass.tint(Theme.brand.opacity(0.3))
        }
        return glass
    }

    private var scaleForLink: CGFloat {
        if isDropTarget { return 1.03 }
        return linkHover ? 1.012 : 1
    }

    private var pinChip: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Theme.glassWell)
                    .frame(width: 32, height: 32)

                Image(systemName: "lock.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.onGlassSecondary)
            }

            Text(store.pin)
                .font(.system(size: 16, weight: .semibold))
                .monospacedDigit()
                .tracking(1.5)
                .foregroundStyle(Theme.onGlass)
                .contentTransition(.numericText())
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: store.pin)

            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
                    store.regeneratePin()
                    regenerateTurns += 180
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.onGlass)
                    .rotationEffect(.degrees(regenerateTurns))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Theme.glassWell))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Regenerate PIN")
            .accessibilityLabel("Regenerate PIN")
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: 52)
        .glassSurface(.regular.interactive(), in: Capsule())
        .glassEffectID("pin", in: glassSpace)
        .help("Guests enter this PIN to open the inbox")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Guest PIN \(store.pin)")
    }

    private func copyLink() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(store.host, forType: .string)
        store.playSound("Pop")
        withAnimation(.snappy) {
            showCopied = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation(.easeOut(duration: 0.3)) {
                showCopied = false
            }
        }
    }
}

struct AmbientBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                RadialGradient(
                    colors: [Theme.brand.opacity(0.1), Theme.brand.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: geo.size.width * 0.42
                )
                .frame(width: geo.size.width * 0.84, height: geo.size.width * 0.84)
                .position(x: geo.size.width * 0.8, y: geo.size.height * 0.94)

                RadialGradient(
                    colors: [Color.white.opacity(0.05), Color.white.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: geo.size.width * 0.34
                )
                .frame(width: geo.size.width * 0.68, height: geo.size.width * 0.68)
                .position(x: geo.size.width * 0.16, y: geo.size.height * 0.06)
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}

struct GlassRim<S: InsettableShape>: View {
    let shape: S
    var opacity: Double = 1

    var body: some View {
        shape
            .strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: Theme.rimTop.opacity(min(1, opacity)), location: 0),
                        .init(color: Theme.rimMid.opacity(min(1, opacity)), location: 0.45),
                        .init(color: Theme.rimBottom.opacity(min(1, opacity)), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
            .allowsHitTesting(false)
    }
}

struct GlassSurface<S: InsettableShape>: ViewModifier {
    let glass: Glass
    let shape: S

    func body(content: Content) -> some View {
        content
            .background(shape.fill(Theme.glassWash))
            .glassEffect(glass, in: shape)
            .overlay(GlassRim(shape: shape))
    }
}

extension View {
    func glassSurface<S: InsettableShape>(_ glass: Glass = .regular, in shape: S) -> some View {
        modifier(GlassSurface(glass: glass, shape: shape))
    }
}

struct GuestPermissionsPopover: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Guest Permissions")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            VStack(spacing: 0) {
                PermissionRow(title: "Allow Viewing", symbol: "eye.fill", isOn: $store.allowRead)

                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 1)
                    .padding(.leading, 36)

                PermissionRow(title: "Allow Uploading", symbol: "arrow.up.doc.fill", isOn: $store.allowWrite)
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.field))
        }
        .padding(14)
        .frame(width: 264)
    }
}

struct PermissionRow: View {
    let title: String
    let symbol: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 18)

            Text(title)
                .font(.system(size: 13))

            Spacer()

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
    }
}

struct EmptyState: View {
    let query: String

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(Theme.brand.opacity(0.12))
                    .frame(width: 96, height: 96)

                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(Theme.brand)
            }
            .padding(.bottom, 12)

            Text(headline)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)

            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                Text("Drag files into this window, or send them from any device on your network.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
        }
    }

    private var headline: String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Waiting for drops" : "No drops match “\(trimmed)”"
    }
}

// MARK: - File card

struct FileCard: View {
    let name: String
    @ObservedObject var store: Store
    @State private var textPreview: String = ""
    @State private var hovering = false

    private let thumbHeight: CGFloat = 148
    private let corner: CGFloat = 18

    var url: URL { Storage.location.appendingPathComponent(name) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            preview
                .frame(maxWidth: .infinity)
                .frame(height: thumbHeight)
                .clipped()

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(fileSize)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.top, 9)
            .padding(.bottom, 11)
        }
        .background(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(hovering ? Theme.tileHover : Theme.tile)
        )
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .shadow(color: Theme.tileShadow, radius: hovering ? 12 : 6, x: 0, y: hovering ? 6 : 2)
        .scaleEffect(hovering ? 1.015 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.78), value: hovering)
        .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture {
            store.open(name)
        }
        .contextMenu {
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
                Label("Show in Finder", systemImage: "folder")
            }

            Divider()

            Button(role: .destructive) {
                withAnimation {
                    store.delete(name)
                }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private var preview: some View {
        if isImage {
            GeometryReader { geo in
                AsyncImage(url: url) { image in
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } placeholder: {
                    ZStack {
                        Theme.tile
                        ProgressView()
                            .scaleEffect(0.6)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
        } else if isFolder {
            glyphTile(symbol: "folder.fill", caption: "Folder")
        } else if isText {
            ZStack(alignment: .topLeading) {
                Theme.tile

                Text(textPreview.isEmpty ? "Empty file" : textPreview)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(8)
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .task {
                if textPreview.isEmpty {
                    textPreview = (try? String(contentsOf: url, encoding: .utf8))
                        .map { String($0.prefix(600)) } ?? ""
                }
            }
        } else {
            glyphTile(symbol: "doc.fill", caption: url.pathExtension.lowercased())
        }
    }

    private func glyphTile(symbol: String, caption: String) -> some View {
        ZStack {
            Theme.tile

            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Theme.brand.opacity(0.14))
                        .frame(width: 56, height: 56)

                    Image(systemName: symbol)
                        .font(.system(size: 25, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                }

                if !caption.isEmpty {
                    Text(caption)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    var isFolder: Bool { DropFile.isFolder(name) }

    var isImage: Bool {
        ["jpg", "jpeg", "png", "gif", "heic", "webp"].contains(DropFile.ext(name))
    }

    var isText: Bool {
        ["txt", "md", "json", "swift", "js", "html", "css", "xml", "log", "py", "rs", "ts"]
            .contains(DropFile.ext(name))
    }

    var fileSize: String { DropFile.sizeText(name) }
}

// MARK: - Menu bar

struct MenuBarView: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) var openWindow
    @State private var showPermissions = false
    @State private var showCopied = false
    @Namespace private var glassSpace

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

            Divider().opacity(0.5)

            VStack(spacing: 14) {
                if let qr = store.qr {
                    qrCard(qr)
                }

                GlassEffectContainer(spacing: 8) {
                    VStack(spacing: 8) {
                        linkButton
                        pinRow
                    }
                }

                permissionsDisclosure
            }
            .padding(14)

            Divider().opacity(0.5)

            VStack(spacing: 2) {
                MenuBarItem(title: "Open Inbox", icon: "arrow.up.left.and.arrow.down.right") {
                    NSApp.setActivationPolicy(.regular)
                    openWindow(id: "mainWindow")
                    NSApp.activate(ignoringOtherApps: true)
                }

                MenuBarItem(title: "Quit", icon: "power") {
                    NSApp.terminate(nil)
                }
            }
            .padding(6)
        }
        .frame(width: 280)
    }

    private var header: some View {
        HStack(spacing: 8) {
            LogoMark(size: 18)

            Text("Raindrops")
                .font(.system(size: 13, weight: .semibold))

            Spacer()

            HStack(spacing: 5) {
                Circle()
                    .fill(store.isTunneling ? Theme.brand : Color.green)
                    .frame(width: 6, height: 6)

                Text(store.isTunneling ? "Public" : "Local")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Theme.field, in: Capsule())
        }
    }

    private func qrCard(_ qr: NSImage) -> some View {
        ZStack {
            Color.white

            Image(nsImage: qr)
                .resizable()
                .interpolation(.none)
                .aspectRatio(contentMode: .fit)
                .padding(10)
        }
        .frame(width: 176, height: 176)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 5, x: 0, y: 2)
    }

    private var linkButton: some View {
        Button {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(store.host, forType: .string)
            store.playSound("Pop")
            withAnimation(.snappy) { showCopied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                withAnimation(.easeOut(duration: 0.3)) { showCopied = false }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: showCopied ? "checkmark" : "link")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(showCopied ? Theme.brand : Theme.onGlassSecondary)

                Text(showCopied ? "Copied Link!" : store.host)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(Theme.onGlass)

                Spacer(minLength: 0)

                Image(systemName: "doc.on.doc")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.onGlassSecondary)
            }
            .padding(.horizontal, 11)
            .frame(height: 40)
            .frame(maxWidth: .infinity)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassSurface(.regular.tint(store.isTunneling ? Theme.brand.opacity(0.24) : nil).interactive(), in: Capsule())
        .glassEffectID("link", in: glassSpace)
        .help("Copy the share link")
    }

    private var pinRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.onGlassSecondary)

                Text(store.pin)
                    .font(.system(size: 14, weight: .semibold))
                    .monospacedDigit()
                    .tracking(1.2)
                    .foregroundStyle(Theme.onGlass)
                    .contentTransition(.numericText())

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .frame(maxWidth: .infinity)
            .glassSurface(.regular, in: Capsule())
            .glassEffectID("pin", in: glassSpace)

            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    store.regeneratePin()
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.onGlass)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassSurface(.regular.interactive(), in: Circle())
            .help("Regenerate PIN")
        }
    }

    private var permissionsDisclosure: some View {
        VStack(spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    showPermissions.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11, weight: .semibold))

                    Text("Guest permissions")
                        .font(.system(size: 12, weight: .medium))

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(showPermissions ? 90 : 0))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)

            if showPermissions {
                VStack(spacing: 0) {
                    PermissionRow(title: "Allow Viewing", symbol: "eye.fill", isOn: $store.allowRead)

                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 1)
                        .padding(.leading, 36)

                    PermissionRow(title: "Allow Uploading", symbol: "arrow.up.doc.fill", isOn: $store.allowWrite)
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.field))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

struct MenuBarItem: View {
    let title: String
    let icon: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 13))
                Spacer()
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(isHovering ? Color.white : Color.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 11)
                    .fill(isHovering ? Color.accentColor : Color.clear)
            )
            .foregroundStyle(isHovering ? .white : .primary)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
