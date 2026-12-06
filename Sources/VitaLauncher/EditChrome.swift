import AppKit
import SwiftUI
import VitaCore

/// What the edit-mode controls show.
final class EditState: ObservableObject {
    @Published var editing = false
    @Published var page = 0
    @Published var pageCount = 1
    @Published var pageEmpty = false
    @Published var pickerOpen = false
    /// The current page's own choice ("" = the default from Settings).
    @Published var pageWallpaperID = ""
}

/// The launcher window's content: the home view, with the edit-mode controls on top. Each
/// control is its own small view, so clicks anywhere else go straight to the home view.
final class LauncherRootView: NSView {
    let home: HomeView
    let state = EditState()
    private let settings: LauncherSettings
    // The edit-mode controls are SwiftUI; making them costs ~25 ms (SwiftUI's first use), so they
    // are made shortly after launch, off the startup path (or at once if edit mode comes first).
    private var topBar: NSHostingView<EditTopBar>?
    private var deleteButton: NSHostingView<RoundIconButton>?
    private var waveButton: NSHostingView<RoundIconButton>?
    /// Made the first time it opens: it draws 34 wallpaper thumbnails (~0.1 s), which the
    /// launcher shouldn't pay for at startup.
    private var picker: NSHostingView<PagePicker>?
    /// Asks the app to let the user pick a photo; calls back with its path.
    var choosePhoto: ((@escaping (String) -> Void) -> Void)?

    init(home: HomeView, settings: LauncherSettings) {
        self.home = home
        self.settings = settings
        super.init(frame: home.frame)
        home.autoresizingMask = [.width, .height]
        addSubview(home)

        home.onEditingChanged = { [weak self] on in
            guard let self else { return }
            self.state.editing = on
            if !on { self.state.pickerOpen = false }
            self.refresh()
        }
        home.onPageChanged = { [weak self] _ in self?.refresh() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.makeControls() }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func makeControls() {
        guard topBar == nil else { return }
        topBar = NSHostingView(rootView: EditTopBar(state: state,
                                                    addPage: { [weak self] in self?.home.addPage(); self?.refocus() },
                                                    newFolder: { [weak self] in self?.home.newFolder(); self?.refocus() },
                                                    done: { [weak self] in self?.home.setEditing(false); self?.refocus() }))
        deleteButton = NSHostingView(rootView: RoundIconButton(symbol: "xmark", help: "Delete this empty page") { [weak self] in
            guard let self else { return }
            self.home.deletePage(self.state.page)
            self.refocus()
        })
        waveButton = NSHostingView(rootView: RoundIconButton(symbol: "water.waves", help: "Wallpaper for this page") { [weak self] in
            self?.state.pickerOpen.toggle()
            self?.needsLayout = true
            self?.refocus()
        })
        for v in [topBar, deleteButton, waveButton] as [NSView?] {
            v?.isHidden = true
            if let v { addSubview(v) }
        }
        needsLayout = true
    }

    override var isFlipped: Bool { true }

    func refresh() {
        state.page = home.currentPage
        state.pageCount = home.pageCount
        state.pageEmpty = home.isPageEmpty(home.currentPage)
        state.pageWallpaperID = home.wallpaperID(forPage: home.currentPage)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let b = bounds
        let editing = state.editing
        if editing { makeControls() }
        guard let topBar, let deleteButton, let waveButton else { return }
        // The page card on screen (the scene shrinks into the safe area, below any camera housing).
        let card = home.editCard
        let inset = home.topInset, top = topBar.fittingSize
        // Centred in the band above the card, never under the housing.
        let barY = max(inset > 0 ? inset + 6 : 8, inset + (card.minY - inset) / 2 - top.height / 2)
        topBar.frame = CGRect(x: b.midX - top.width / 2, y: barY, width: top.width, height: top.height)
        let r: CGFloat = 44
        deleteButton.frame = CGRect(x: card.minX - r / 2 + 6, y: card.minY - r / 2 + 6, width: r, height: r)
        waveButton.frame = CGRect(x: card.maxX - r - 18, y: card.maxY - r - 18, width: r, height: r)
        let pw = min(980, b.width - 80), ph = min(400, b.height * 0.5)
        if editing && state.pickerOpen && picker == nil { makePicker() }
        picker?.frame = CGRect(x: b.midX - pw / 2, y: card.maxY - ph - 8, width: pw, height: ph)
        topBar.isHidden = !editing
        waveButton.isHidden = !editing || state.pickerOpen
        deleteButton.isHidden = !editing || !state.pageEmpty || state.pageCount < 2
        picker?.isHidden = !editing || !state.pickerOpen
    }

    private func makePicker() {
        let p = NSHostingView(rootView: PagePicker(state: state, settings: settings,
                                                   select: { [weak self] id in self?.selectWallpaper(id) },
                                                   useOnAllPages: { [weak self] in self?.useOnAllPages() },
                                                   choosePhoto: { [weak self] in self?.pickPhoto() },
                                                   close: { [weak self] in self?.state.pickerOpen = false; self?.needsLayout = true; self?.refocus() }))
        addSubview(p)
        picker = p
    }

    private func selectWallpaper(_ id: String) {
        home.setWallpaper(id, forPage: home.currentPage)
        refresh()
        refocus()
    }

    /// A click on a control can leave the keyboard with it; give it back to the launcher, so
    /// Esc, Return and the arrow keys keep working in edit mode.
    private func refocus() {
        if let w = window, w.firstResponder !== home { w.makeFirstResponder(home) }
    }

    private func useOnAllPages() {
        let id = home.wallpaperID(forPage: home.currentPage)
        if !id.isEmpty { settings.wallpaperID = id }
        home.clearPageWallpapers()
        refresh()
    }

    private func pickPhoto() {
        let page = home.currentPage
        choosePhoto? { [weak self] path in
            self?.home.setWallpaper("image:" + path, forPage: page)
            self?.refresh()
        }
    }
}

struct EditTopBar: View {
    @ObservedObject var state: EditState
    var addPage: () -> Void
    var newFolder: () -> Void
    var done: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: addPage) { Label("Add Page", systemImage: "plus") }
                .buttonStyle(HUDButtonStyle())
            Button(action: newFolder) { Label("New Folder", systemImage: "folder.badge.plus") }
                .buttonStyle(HUDButtonStyle())
            Text("Page \(state.page + 1) of \(state.pageCount)")
                .font(.callout.monospacedDigit()).foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 6)
            Button(action: done) { Text("Done").bold() }
                .buttonStyle(HUDButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }
}

struct HUDButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout)
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(prominent ? Color.accentColor : Color.white.opacity(0.14), in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct RoundIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
        .environment(\.colorScheme, .dark)
        .frame(width: 44, height: 44)
    }
}

/// The in-launcher wallpaper picker for one page (the Vita's per-page background picker).
struct PagePicker: View {
    @ObservedObject var state: EditState
    @ObservedObject var settings: LauncherSettings
    var select: (String) -> Void
    var useOnAllPages: () -> Void
    var choosePhoto: () -> Void
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Page \(state.page + 1) Wallpaper").font(.headline)
                Text("第 \(state.page + 1) 页壁纸").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("Use on All Pages", action: useOnAllPages)
                Button("Choose Photo…", action: choosePhoto)
                Button("Done", action: close).keyboardShortcut(.cancelAction)
            }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    row(title: "Default", zh: "默认", items: [nil])
                    ForEach(Wallpaper.Group.allCases, id: \.self) { g in
                        let items = Wallpaper.all.filter { $0.group == g && !($0.kind == .custom && settings.customURLs.isEmpty) }
                        if !items.isEmpty { row(title: g.rawValue, zh: g.zh, items: items.map { Optional($0) }) }
                    }
                }
            }
            HStack(spacing: 18) {
                Toggle("Colour follows page", isOn: $settings.colorFollowsPage)
                Toggle("Moves with pages", isOn: $settings.parallax)
                Spacer()
                if state.pageWallpaperID.hasPrefix("image:") {
                    Text((state.pageWallpaperID.dropFirst(6) as Substring).split(separator: "/").last.map(String.init) ?? "")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.12)))
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func row(title: String, zh: String, items: [Wallpaper?]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(title)  ·  \(zh)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, w in
                        let id = w?.id ?? ""
                        let shown = w ?? settings.wallpaper
                        VStack(spacing: 4) {
                            WallpaperTile(wallpaper: shown, selected: state.pageWallpaperID == id,
                                          custom: settings.customPreview)
                                .frame(width: 118)
                        }
                        .onTapGesture { select(id) }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}
