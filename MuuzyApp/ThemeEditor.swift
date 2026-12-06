import ImageIO
import PhotosUI
import SwiftUI
import UIKit

extension View {
    @ViewBuilder
    func playerGlass(cornerRadius: CGFloat, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.17), lineWidth: 1).allowsHitTesting(false) }
        }
        #else
        background(.regularMaterial, in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.17), lineWidth: 1).allowsHitTesting(false) }
        #endif
    }
}

struct ThemeEditor: View {
    @ObservedObject var store: PlayerThemeStore
    @ObservedObject var audio: AudioLibrary
    let artwork: AnyView
    let defaultControls: [ThemeAction]
    @Environment(\.dismiss) private var dismiss

    @State private var theme: PlayerTheme
    @State private var original: PlayerTheme
    @State private var selection: UUID?
    @State private var undo: [PlayerTheme] = []
    @State private var redo: [PlayerTheme] = []
    @State private var preview = false
    @State private var inspector = false
    @State private var themes = false
    @State private var discard = false
    @State private var search = ""
    @State private var category: Category = .controls
    @State private var error: String?

    private enum Category: String, CaseIterable, Identifiable {
        case controls = "Controls", stickers = "Stickers", shapes = "Shapes", text = "Text"
        var id: Self { self }

        var icon: String {
            switch self {
            case .controls: "play.circle"
            case .stickers: "sparkles"
            case .shapes: "square.on.circle"
            case .text: "textformat"
            }
        }
    }

    private struct Asset: Identifiable {
        var name: String
        var category: Category
        var kind: ThemeElementKind
        var icon: String
        var action: ThemeAction = .none
        var shape: ThemeShape = .rectangle
        var id: String { name }
    }

    private var assets: [Asset] {
        let controls = ThemeAction.allCases.filter { $0 != .none }.map {
            Asset(name: $0.rawValue, category: .controls, kind: .control, icon: $0.symbol, action: $0, shape: .pill)
        }
        let components = [
            Asset(name: "Progress", category: .controls, kind: .progress, icon: "slider.horizontal.below.rectangle"),
            Asset(name: "Artwork", category: .controls, kind: .artwork, icon: "photo"),
            Asset(name: "Song title", category: .text, kind: .title, icon: "music.note"),
            Asset(name: "Artist", category: .text, kind: .artist, icon: "person"),
            Asset(name: "Elapsed time", category: .text, kind: .time, icon: "timer"),
            Asset(name: "Track duration", category: .text, kind: .duration, icon: "clock"),
            Asset(name: "Mix status", category: .text, kind: .mixStatus, icon: "waveform"),
            Asset(name: "Custom text", category: .text, kind: .text, icon: "textformat")
        ]
        let stickers = [
            ("Sparkles", "sparkles"), ("Star", "star.fill"), ("Heart", "heart.fill"),
            ("Cat", "cat.fill"), ("Smile", "face.smiling.inverse"), ("Bolt", "bolt.fill"),
            ("Music note", "music.note"), ("Moon", "moon.stars.fill")
        ].map { Asset(name: $0.0, category: .stickers, kind: .sticker, icon: $0.1) }
        let shapes = ThemeShape.allCases.map {
            Asset(name: $0.rawValue, category: .shapes, kind: .shape,
                  icon: $0 == .circle ? "circle.fill" : $0 == .diamond ? "diamond.fill" : "rectangle.fill",
                  shape: $0)
        }
        return controls + components + stickers + shapes
    }

    private var element: ThemeElement? { theme.elements.first { $0.id == selection } }
    private var changed: Bool { theme != original }

    init(store: PlayerThemeStore, audio: AudioLibrary, artwork: AnyView, controls: [ThemeAction]) {
        self.store = store
        self.audio = audio
        self.artwork = artwork
        self.defaultControls = controls
        let initial = store.activeTheme ?? PlayerTheme.starter(controls: controls)
        _theme = State(initialValue: initial)
        _original = State(initialValue: initial)
        _selection = State(initialValue: initial.elements.first { $0.action == .playPause }?.id)
    }

    var body: some View {
        VStack(spacing: 10) {
            header
            GeometryReader { geometry in
                let height = max(geometry.size.height - (preview ? 0 : 50), 40)
                let width = max(min(geometry.size.width - 24, height * 0.73, 470), 1)
                VStack(spacing: 8) {
                    ThemeCanvas(theme: theme, audio: audio, artwork: artwork,
                                editing: !preview, selected: selection, onSelect: { selection = $0 },
                                onChange: update)
                        .frame(width: width)
                    if !preview { elementToolbar }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !preview { assetTray }
        }
        .background(Color(red: 0.095, green: 0.095, blue: 0.11).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(changed)
        .sheet(isPresented: $inspector) {
            ThemeInspector(theme: theme, selection: selection, onChange: commit)
        }
        .sheet(isPresented: $themes) { themeLibrary }
        .confirmationDialog("Discard changes?", isPresented: $discard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("Your applied theme and saved drafts will stay as they are.")
        }
        .alert("Couldn’t save theme", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("OK", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                if changed { discard = true } else { dismiss() }
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.bold())
                    .frame(width: 40, height: 40)
                    .playerGlass(cornerRadius: 20, interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close editor")
            Spacer(minLength: 0)
            Button {
                preview.toggle()
            } label: {
                Label(preview ? "Edit" : "Preview", systemImage: preview ? "pencil" : "eye")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 11)
                    .frame(minHeight: 40)
                    .playerGlass(cornerRadius: 20, interactive: true)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            Menu {
                saveOptions
                Button("My Themes", systemImage: "square.stack") { themes = true }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 40, height: 40)
                    .playerGlass(cornerRadius: 20)
            }
            .accessibilityLabel("Theme options")
            Button(action: save) {
                Text("Save")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 40)
                    .background(Color(red: 0.44, green: 0.94, blue: 0.54), in: Capsule())
            }
            .buttonStyle(.plain)
            .contextMenu { saveOptions }
            .accessibilityHint("Touch and hold for draft options")
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    @ViewBuilder
    private var saveOptions: some View {
        Button("Save as Draft", systemImage: "tray.and.arrow.down") {
            persist { try store.draft(namedTheme) }
        }
        Button("Discard Changes", systemImage: "trash", role: .destructive) {
            discard = true
        }
    }

    private var elementToolbar: some View {
        HStack(spacing: 4) {
            if let element {
                tool("Element settings", icon: "slider.horizontal.3") { inspector = true }
                tool("Duplicate element", icon: "plus.square.on.square") { duplicate(element) }
                tool("Bring to front", icon: "square.3.layers.3d.top.filled") { layer(element, front: true) }
                tool("Send to back", icon: "square.3.layers.3d.bottom.filled") { layer(element, front: false) }
                tool("Remove element", icon: "trash") {
                    commit { $0.elements.removeAll { $0.id == element.id } }
                    selection = nil
                }
            } else {
                tool("Canvas settings", icon: "slider.horizontal.3") { inspector = true }
            }
            Divider().frame(height: 18)
            tool("Undo", icon: "arrow.uturn.backward") { stepUndo() }
                .disabled(undo.isEmpty)
                .opacity(undo.isEmpty ? 0.40 : 1)
            tool("Redo", icon: "arrow.uturn.forward") { stepRedo() }
                .disabled(redo.isEmpty)
                .opacity(redo.isEmpty ? 0.40 : 1)
            Menu {
                Button("Canvas settings", systemImage: "paintpalette") {
                    selection = nil
                    inspector = true
                }
                ForEach(theme.elements.reversed()) { layer in
                    Button(layer.kind.rawValue, systemImage: layer.hidden ? "eye.slash" : "square") {
                        selection = layer.id
                        inspector = true
                    }
                }
            } label: {
                Image(systemName: "square.3.layers.3d").frame(width: 34, height: 42)
            }
            .accessibilityLabel("Layers")
        }
        .padding(.horizontal, 7)
        .playerGlass(cornerRadius: 18)
    }

    private func tool(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .frame(width: 31, height: 42)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var assetTray: some View {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let available = assets.filter { term.isEmpty ? $0.category == category : $0.name.localizedStandardContains(term) }
        return VStack(spacing: 8) {
            HStack(spacing: 5) {
                ForEach(Category.allCases) { group in
                    Button {
                        category = group
                        search = ""
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: group.icon).font(.system(size: 17, weight: .semibold))
                            Text(group.rawValue).font(.caption2.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 41)
                        .background(category == group && term.isEmpty ? .white.opacity(0.16) : .clear,
                                    in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(category == group && term.isEmpty ? .isSelected : [])
                }
            }
            if available.isEmpty {
                Text("No matching elements").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 49)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(available) { asset in
                            Button {
                                add(asset)
                            } label: {
                                VStack(spacing: 3) {
                                    Image(systemName: asset.icon).font(.system(size: 17, weight: .semibold))
                                    Text(asset.name).font(.caption2).lineLimit(1)
                                }
                                .padding(.horizontal, 8)
                                .frame(minWidth: 54, minHeight: 49)
                                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Add \(asset.name)")
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search elements", text: $search)
                    .font(.subheadline)
                    .submitLabel(.done)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 35)
            .background(.black.opacity(0.17), in: Capsule())
        }
        .padding(9)
        .playerGlass(cornerRadius: 22)
        .padding(.horizontal, 10)
        .padding(.bottom, 5)
    }

    private var themeLibrary: some View {
        NavigationStack {
            List {
                Section("Drafts") {
                    if store.collection.drafts.isEmpty { Text("No drafts").foregroundStyle(.secondary) }
                    ForEach(store.collection.drafts) { item in
                        Button(item.name) { open(item) }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { store.collection.drafts[$0].id }
                        for id in ids {
                            do { try store.deleteDraft(id) } catch { self.error = error.localizedDescription }
                        }
                    }
                }
                Section("Saved Themes") {
                    ForEach(store.collection.themes) { item in
                        Button(item.name) { open(item) }
                    }
                    Button("New Theme", systemImage: "plus") {
                        open(PlayerTheme.starter(controls: defaultControls))
                    }
                    if store.activeTheme != nil {
                        Button("Use Era Layout") {
                            persist { try store.useEraLayout() }
                        }
                    }
                }
            }
            .navigationTitle("My Themes")
            .toolbar { Button("Done") { themes = false } }
        }
    }

    private var namedTheme: PlayerTheme {
        var output = theme
        let name = output.name.trimmingCharacters(in: .whitespacesAndNewlines)
        output.name = name.isEmpty ? "My Theme" : name
        return output
    }

    private func save() { persist { try store.apply(namedTheme) } }

    private func persist(_ action: () throws -> Void) {
        do {
            try action()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func open(_ item: PlayerTheme) {
        commit { $0 = item }
        selection = nil
        themes = false
    }

    private func commit(_ edit: (inout PlayerTheme) -> Void) {
        var next = theme
        edit(&next)
        guard next != theme else { return }
        undo.append(theme)
        if undo.count > 40 { undo.removeFirst() }
        redo.removeAll()
        theme = next
    }

    private func stepUndo() {
        guard let last = undo.popLast() else { return }
        redo.append(theme)
        theme = last
    }

    private func stepRedo() {
        guard let last = redo.popLast() else { return }
        undo.append(theme)
        theme = last
    }

    private func update(_ element: ThemeElement) {
        commit { model in
            if let index = model.elements.firstIndex(where: { $0.id == element.id }) {
                model.elements[index] = element
            }
        }
    }

    private func add(_ asset: Asset) {
        var item = ThemeElement(kind: asset.kind, y: 0.79,
                                tint: asset.category == .controls ? .dark : .mint,
                                fill: asset.kind == .control ? .mint : asset.category == .shapes ? .violet : .clear,
                                shape: asset.shape, symbol: asset.icon, action: asset.action)
        if asset.kind == .artwork || asset.kind == .progress || asset.category == .text {
            item.width = 0.72
        }
        if asset.kind == .artwork {
            item.y = 0.28
            item.height = 0.39
        }
        if asset.kind == .progress { item.tint = .mint }
        item.keepOnCanvas()
        commit { $0.elements.append(item) }
        selection = item.id
    }

    private func duplicate(_ element: ThemeElement) {
        var copy = element
        copy.id = UUID()
        copy.x += 0.035
        copy.y += 0.04
        copy.keepOnCanvas()
        commit { $0.elements.append(copy) }
        selection = copy.id
    }

    private func layer(_ element: ThemeElement, front: Bool) {
        commit {
            $0.elements.removeAll { $0.id == element.id }
            $0.elements.insert(element, at: front ? $0.elements.endIndex : 0)
        }
    }
}

private struct ThemeInspector: View {
    let selection: UUID?
    let onChange: ((inout PlayerTheme) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var theme: PlayerTheme
    @State private var photo: PhotosPickerItem?
    @State private var importError = false

    init(theme: PlayerTheme, selection: UUID?, onChange: @escaping ((inout PlayerTheme) -> Void) -> Void) {
        _theme = State(initialValue: theme)
        self.selection = selection
        self.onChange = onChange
    }

    private var index: Int? { theme.elements.firstIndex { $0.id == selection } }

    var body: some View {
        NavigationStack {
            Form {
                if let index {
                    elementSettings($theme.elements[index])
                } else {
                    Section("Canvas") {
                        TextField("Theme name", text: $theme.name)
                        ColorPicker("Background color", selection: color($theme.background))
                        PhotosPicker("Choose background photo", selection: $photo, matching: .images)
                        if theme.backgroundPhoto != nil {
                            Button("Remove background photo", role: .destructive) { theme.backgroundPhoto = nil }
                        }
                    }
                }
            }
            .navigationTitle(index == nil ? "Canvas Settings" : "Element Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onChange { $0 = theme }
                        dismiss()
                    }
                }
            }
            .task(id: photo) {
                guard let photo else { return }
                do {
                    guard let data = try await photo.loadTransferable(type: Data.self),
                          !Task.isCancelled,
                          let image = Self.thumbnail(data) else {
                        if !Task.isCancelled { importError = true }
                        return
                    }
                    if let index { theme.elements[index].artwork = image } else { theme.backgroundPhoto = image }
                } catch {
                    if !Task.isCancelled { importError = true }
                }
            }
            .alert("Couldn’t open photo", isPresented: $importError) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private func elementSettings(_ item: Binding<ThemeElement>) -> some View {
        let kind = item.wrappedValue.kind
        return Group {
            Section("On tap") {
                Picker("Action", selection: item.action) {
                    ForEach(ThemeAction.allCases) { action in Text(action.rawValue).tag(action) }
                }
            }
            Section("Appearance") {
                Toggle("Hidden", isOn: item.hidden)
                if kind != .artwork {
                    ColorPicker("Color", selection: color(item.tint))
                    ColorPicker("Fill", selection: color(item.fill))
                }
                if kind == .artwork {
                    PhotosPicker("Choose artwork", selection: $photo, matching: .images)
                    if item.wrappedValue.artwork != nil {
                        Button("Use player artwork") { item.artwork.wrappedValue = nil }
                    }
                }
                if kind == .control {
                    Toggle("Use action icon", isOn: item.followsAction)
                }
                if kind == .sticker || (kind == .control && !item.wrappedValue.followsAction) {
                    Picker("Icon", selection: item.symbol) {
                        ForEach(iconChoices(for: item.wrappedValue), id: \.self) { symbol in
                            Label(symbol, systemImage: symbol).tag(symbol)
                        }
                    }
                }
                if kind == .shape || kind == .control {
                    Toggle("Glossy finish", isOn: Binding(
                        get: { item.glossy.wrappedValue ?? false },
                        set: { item.glossy.wrappedValue = $0 }
                    ))
                    Picker("Shape", selection: item.shape) {
                        ForEach(ThemeShape.allCases) { shape in Text(shape.rawValue).tag(shape) }
                    }
                }
                if kind == .text { TextField("Text", text: item.text) }
                if [.title, .artist, .text, .time, .duration, .mixStatus].contains(kind) {
                    Picker("Typeface", selection: item.typeface) {
                        ForEach(ThemeTypeface.allCases) { face in Text(face.rawValue).tag(face) }
                    }
                    setting("Text size", value: item.fontSize, range: 8...64, step: 1)
                }
                setting("Opacity", value: item.opacity, range: 0.1...1, step: 0.05)
            }
            Section("Position and size") {
                setting("Horizontal", value: item.x, range: 0...1, step: 0.01)
                setting("Vertical", value: item.y, range: 0...1, step: 0.01)
                setting("Width", value: item.width, range: 0.10...1, step: 0.01)
                setting("Height", value: item.height, range: 0.07...1, step: 0.01)
                setting("Rotate", value: item.rotation, range: -180...180, step: 1)
            }
        }
        .onChange(of: item.wrappedValue) { _, value in
            var adjusted = value
            adjusted.keepOnCanvas()
            if adjusted != value { item.wrappedValue = adjusted }
        }
    }

    private func setting(_ name: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name)
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(name)
        }
    }

    private func color(_ value: Binding<ThemeColor>) -> Binding<Color> {
        Binding(get: { value.wrappedValue.color }, set: { value.wrappedValue = ThemeColor($0) })
    }

    private func iconChoices(for element: ThemeElement) -> [String] {
        let icons = ["play.fill", "pause.fill", "forward.end.fill", "backward.end.fill", "goforward.10",
                     "gobackward.10", "sparkles", "star.fill", "heart.fill", "cat.fill", "bolt.fill",
                     "face.smiling.inverse", "music.note", "moon.stars.fill"]
        return icons.contains(element.symbol) ? icons : [element.symbol] + icons
    }

    private static func thumbnail(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1_000
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.82)
    }
}
