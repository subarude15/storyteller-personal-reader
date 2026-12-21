#if os(iOS) || os(macOS)
import SilveranKit
import SwiftUI
#if os(iOS)
import PhotosUI
#elseif os(macOS)
import UniformTypeIdentifiers
#endif

/// Settings screen for app-wide appearance mode, curated presets, custom themes,
/// and Home Screen / CarPlay widget palette syncing.
public struct AppThemesView: View {
    @Environment(\.colorScheme) private var colorScheme
    private var themeManager = AppThemeManager.shared

    @State private var studioContext: StudioLaunch?
    @State private var renamingTheme: InkAmpCustomAppTheme?
    @State private var renameDraft: String = ""
    @State private var showingImageImporter = false
    @State private var generateError: String?
    #if os(iOS)
    @State private var photoItem: PhotosPickerItem?
    #endif

    private struct StudioLaunch: Identifiable {
        let id = UUID()
        let theme: InkAmpCustomAppTheme
        let isNew: Bool
    }

    public init() {}

    public var body: some View {
        Form {
            Section {
                Picker(
                    "Appearance",
                    selection: Binding(
                        get: { themeManager.appearanceMode },
                        set: { themeManager.setAppearanceMode($0) },
                    ),
                ) {
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Toggle(
                    "Sync Home Screen & CarPlay Widgets",
                    isOn: Binding(
                        get: { themeManager.syncWidgetsWithAppTheme },
                        set: { themeManager.setSyncWidgets($0) },
                    ),
                )
            } header: {
                Text("Display")
            } footer: {
                Text("Applies to app chrome, tabs, mini-player, and widgets. Ebook Reader Themes stay separate under the reader's Aa menu.")
            }

            Section {
                ForEach(InkAmpCustomAppTheme.builtInThemes) { preset in
                    themeRow(preset, isCustom: false)
                }
            } header: {
                Text("Built-In Themes")
            }

            Section {
                if themeManager.customThemes.isEmpty {
                    Button {
                        launchNewTheme(startingFrom: themeManager.selectedTheme)
                    } label: {
                        Label("Create Your First Custom Theme", systemImage: "paintpalette")
                    }
                } else {
                    ForEach(themeManager.customThemes) { custom in
                        themeRow(custom, isCustom: true)
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            let theme = themeManager.customThemes[index]
                            themeManager.deleteCustomTheme(id: theme.id)
                        }
                    }

                    Button {
                        launchNewTheme(startingFrom: themeManager.selectedTheme)
                    } label: {
                        Label("New Custom Theme", systemImage: "plus")
                    }
                }
            } header: {
                Text("My Custom Themes")
            } footer: {
                Text("Custom themes are saved on this device and automatically included in Encrypted Local Backup & Restore.")
            }

            if themeManager.selectedTheme.id != InkAmpCustomAppTheme.classicID
                || themeManager.appearanceMode != .system
            {
                Section {
                    Button("Reset to ink+amp Classic (System)") {
                        themeManager.resetToClassic()
                    }
                }
            }
        }
        .navigationTitle("App Themes")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        launchNewTheme(startingFrom: themeManager.selectedTheme)
                    } label: {
                        Label("From Current Theme", systemImage: "sparkles")
                    }
                    Button {
                        launchGeneratedTheme(
                            AppThemePaletteGenerator.theme(
                                name: uniqueThemeName(base: "Generated Theme"),
                                accentHex: themeManager.selectedTheme.light.accent,
                            ) ?? fallbackGeneratedTheme()
                        )
                    } label: {
                        Label("Generate from Colors", systemImage: "paintpalette")
                    }
                    Button {
                        showingImageImporter = true
                    } label: {
                        Label("Generate from Screenshot", systemImage: "photo")
                    }
                    Divider()
                    ForEach(InkAmpCustomAppTheme.builtInThemes) { preset in
                        Button("Start from \(preset.name)") {
                            launchNewTheme(startingFrom: preset)
                        }
                    }
                } label: {
                    Label("New Theme", systemImage: "plus")
                }
            }
        }
        .sheet(item: $studioContext) { launch in
            AppThemeStudioView(
                theme: launch.theme,
                isNewTheme: launch.isNew,
                initialDark: colorScheme == .dark,
            ) { saved in
                themeManager.saveCustomTheme(saved, selectAfterSave: true)
            }
            .inkAmpAppThemed()
        }
        .alert(
            "Rename Theme",
            isPresented: Binding(
                get: { renamingTheme != nil },
                set: { if !$0 { renamingTheme = nil } },
            ),
        ) {
            TextField("Theme Name", text: $renameDraft)
            Button("Save") {
                if let target = renamingTheme {
                    themeManager.renameCustomTheme(id: target.id, name: renameDraft)
                }
                renamingTheme = nil
            }
            Button("Cancel", role: .cancel) {
                renamingTheme = nil
            }
        }
        .onAppear {
            themeManager.start()
        }
        #if os(macOS)
        .fileImporter(
            isPresented: $showingImageImporter,
            allowedContentTypes: [.png, .jpeg, .webP, .heic, .tiff, .gif],
            allowsMultipleSelection: false,
        ) { result in
            applyImportedImage(result)
        }
        #endif
        #if os(iOS)
        .photosPicker(
            isPresented: $showingImageImporter,
            selection: $photoItem,
            matching: .images,
        )
        .onChange(of: photoItem) { _, item in
            Task { await applyPhotoItem(item) }
        }
        #endif
        .alert(
            "Could Not Generate Theme",
            isPresented: Binding(
                get: { generateError != nil },
                set: { if !$0 { generateError = nil } },
            ),
        ) {
            Button("OK", role: .cancel) { generateError = nil }
        } message: {
            Text(generateError ?? "")
        }
    }

    private func launchNewTheme(startingFrom source: InkAmpCustomAppTheme) {
        let base = source.isBuiltIn ? "My \(source.name)" : "\(source.name) Copy"
        let fresh = InkAmpCustomAppTheme(
            id: UUID().uuidString,
            name: uniqueThemeName(base: base),
            isBuiltIn: false,
            light: source.light,
            dark: source.dark,
        )
        studioContext = StudioLaunch(theme: fresh, isNew: true)
    }

    private func uniqueThemeName(base: String) -> String {
        let existingNames = Set(themeManager.allThemes.map(\.name))
        var candidate = base
        var counter = 2
        while existingNames.contains(candidate) {
            candidate = "\(base) \(counter)"
            counter += 1
        }
        return candidate
    }

    private func fallbackGeneratedTheme() -> InkAmpCustomAppTheme {
        AppThemePaletteGenerator.theme(
            name: uniqueThemeName(base: "Generated Theme"),
            accent: AppThemePaletteGenerator.fallbackAccent,
        )
    }

    private func launchGeneratedTheme(_ theme: InkAmpCustomAppTheme) {
        studioContext = StudioLaunch(theme: theme, isNew: true)
    }

    private func applyImageData(_ data: Data) {
        let name = uniqueThemeName(base: "Generated Theme")
        guard let generated = AppThemeImageSampler.theme(from: data, name: name) else {
            generateError = "That image could not be read. Try another screenshot or photo."
            return
        }
        launchGeneratedTheme(generated.theme)
    }

    #if os(iOS)
    private func applyPhotoItem(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        let data = try? await item.loadTransferable(type: Data.self)
        await MainActor.run {
            photoItem = nil
            if let data {
                applyImageData(data)
            } else {
                generateError = "That image could not be read. Try another screenshot or photo."
            }
        }
    }
    #endif

    #if os(macOS)
    private func applyImportedImage(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first,
            let data = AppThemeImageSampler.data(from: url)
        else {
            generateError = "That image could not be read. Try another screenshot or photo."
            return
        }
        applyImageData(data)
    }
    #endif

    private func themeRow(_ theme: InkAmpCustomAppTheme, isCustom: Bool) -> some View {
        let isSelected = themeManager.selectedTheme.id == theme.id
        return HStack(spacing: 12) {
            Button {
                themeManager.selectTheme(id: theme.id)
            } label: {
                HStack(spacing: 12) {
                    AppThemeSwatchBadge(theme: theme)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(theme.name)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(.primary)
                        Text(isCustom ? "Custom" : "Built-in")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.tint)
                            .accessibilityLabel("Selected")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isCustom {
                Button {
                    studioContext = StudioLaunch(theme: theme, isNew: false)
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit \(theme.name)")
            }
        }
        .contextMenu {
            if isCustom {
                Button {
                    studioContext = StudioLaunch(theme: theme, isNew: false)
                } label: {
                    Label("Edit in Theme Studio", systemImage: "slider.horizontal.3")
                }
                Button {
                    renameDraft = theme.name
                    renamingTheme = theme
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Button {
                    let copy = themeManager.duplicateTheme(theme, selectAfterDuplicate: false)
                    studioContext = StudioLaunch(theme: copy, isNew: false)
                } label: {
                    Label("Duplicate & Edit", systemImage: "plus.square.on.square")
                }
                Divider()
                Button(role: .destructive) {
                    themeManager.deleteCustomTheme(id: theme.id)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            } else {
                Button {
                    launchNewTheme(startingFrom: theme)
                } label: {
                    Label("Customize Copy in Theme Studio", systemImage: "paintpalette")
                }
            }
        }
    }
}

/// Dual-polarity swatch showing Light (left) and Dark (right) background, surface, and accents.
public struct AppThemeSwatchBadge: View {
    let theme: InkAmpCustomAppTheme

    public init(theme: InkAmpCustomAppTheme) {
        self.theme = theme
    }

    public var body: some View {
        HStack(spacing: 0) {
            swatchHalf(theme.light)
            swatchHalf(theme.dark)
        }
        .frame(width: 48, height: 32)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
        )
    }

    private func swatchHalf(_ palette: AppThemePaletteHex) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Color(hex: palette.background) ?? .clear
            VStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color(hex: palette.surface) ?? .clear)
                    .frame(height: 8)
                HStack(spacing: 3) {
                    Circle()
                        .fill(Color(hex: palette.accent) ?? .accentColor)
                        .frame(width: 8, height: 8)
                    Circle()
                        .fill(Color(hex: palette.secondaryAccent) ?? .secondary)
                        .frame(width: 8, height: 8)
                }
            }
            .padding(3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
#endif
