#if os(iOS) || os(macOS)
import SilveranKit
import SwiftUI
#if os(iOS)
import PhotosUI
#elseif os(macOS)
import UniformTypeIdentifiers
#endif

/// Interactive in-app custom theme builder for ink+amp app chrome (Light + Dark variants).
public struct AppThemeStudioView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var draft: InkAmpCustomAppTheme
    @State private var editingDark: Bool
    @State private var activeHexFieldRole: PaletteRole?
    @State private var hexInputText: String = ""
    @State private var seedAccent: Color
    @State private var seedSecondary: Color
    @State private var includeSecondarySeed = false
    @State private var generateNote: String?
    @State private var showingImageImporter = false
    #if os(iOS)
    @State private var photoItem: PhotosPickerItem?
    #endif

    private let isNewTheme: Bool
    private let onSave: (InkAmpCustomAppTheme) -> Void

    private enum PaletteRole: String, CaseIterable, Identifiable {
        case accent
        case secondaryAccent
        case background
        case surface
        case surfaceElevated
        case primaryText
        case secondaryText

        var id: String { rawValue }

        var title: String {
            switch self {
                case .accent: return "Primary Accent"
                case .secondaryAccent: return "Secondary Accent"
                case .background: return "Background Canvas"
                case .surface: return "Card Surface"
                case .surfaceElevated: return "Tab Bar & Mini-Player"
                case .primaryText: return "Primary Text"
                case .secondaryText: return "Secondary Text"
            }
        }

        var subtitle: String {
            switch self {
                case .accent: return "Active tab, buttons, progress bar"
                case .secondaryAccent: return "Badges and secondary highlights"
                case .background: return "Main page background behind cards"
                case .surface: return "Cards, rows, and grouped tiles"
                case .surfaceElevated: return "Tab bar, mini-player, elevated bars"
                case .primaryText: return "Titles and main labels"
                case .secondaryText: return "Authors, captions, timestamps"
            }
        }
    }

    private static let quickAccentHexes: [String] = [
        "#D41F26", "#F58F20", "#2563EB", "#246A47",
        "#7C3AED", "#0EA5A4", "#C93B52", "#B84A27",
    ]

    public init(
        theme: InkAmpCustomAppTheme,
        isNewTheme: Bool = false,
        initialDark: Bool = false,
        onSave: @escaping (InkAmpCustomAppTheme) -> Void,
    ) {
        _draft = State(initialValue: theme)
        _editingDark = State(initialValue: initialDark)
        _seedAccent = State(initialValue: Color(hex: theme.light.accent) ?? .accentColor)
        _seedSecondary = State(initialValue: Color(hex: theme.light.secondaryAccent) ?? .secondary)
        self.isNewTheme = isNewTheme
        self.onSave = onSave
    }

    private var activePalette: AppThemePaletteHex {
        get { editingDark ? draft.dark : draft.light }
    }

    private func updateActivePalette(_ mutate: (inout AppThemePaletteHex) -> Void) {
        if editingDark {
            mutate(&draft.dark)
            draft.dark.tertiaryText = nil
            draft.dark.divider = nil
            draft.dark.border = nil
            draft.dark.progress = nil
        } else {
            mutate(&draft.light)
            draft.light.tertiaryText = nil
            draft.light.divider = nil
            draft.light.border = nil
            draft.light.progress = nil
        }
    }

    private var previewTheme: InkAmpAppTheme {
        InkAmpAppTheme(
            colorScheme: editingDark ? .dark : .light,
            paletteHex: activePalette,
        )
    }

    private var contrastReport: AppThemeContrastReport {
        activePalette.contrastReport()
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    livePreviewCard
                        .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                        .listRowBackground(Color.clear)
                } header: {
                    Text("Live Preview (\(editingDark ? "Dark" : "Light"))")
                }

                Section("Theme Details") {
                    TextField("Theme Name", text: $draft.name)
                    Picker("Editing Variant", selection: $editingDark) {
                        Text("Light Mode").tag(false)
                        Text("Dark Mode").tag(true)
                    }
                    .pickerStyle(.segmented)

                    Button {
                        let generated = activePalette.derivedCounterpart(toDark: !editingDark)
                        if editingDark {
                            draft.light = generated
                        } else {
                            draft.dark = generated
                        }
                    } label: {
                        Label(
                            editingDark
                                ? "Auto-Generate Light Mode From Dark"
                                : "Auto-Generate Dark Mode From Light",
                            systemImage: "wand.and.stars",
                        )
                    }
                }

                generateSection

                Section("Quick Accent Swatches") {
                    HStack(spacing: 10) {
                        ForEach(Self.quickAccentHexes, id: \.self) { hex in
                            let selected = activePalette.accent.caseInsensitiveCompare(hex) == .orderedSame
                            Button {
                                updateActivePalette { $0.accent = hex }
                            } label: {
                                Circle()
                                    .fill(Color(hex: hex) ?? .accentColor)
                                    .frame(width: 28, height: 28)
                                    .overlay {
                                        if selected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .overlay(
                                        Circle()
                                            .strokeBorder(
                                                selected ? Color.primary : Color.primary.opacity(0.18),
                                                lineWidth: selected ? 2 : 1,
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Accent \(hex)")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 4)
                }

                Section {
                    ForEach(PaletteRole.allCases) { role in
                        paletteColorRow(for: role)
                    }
                } header: {
                    Text("\(editingDark ? "Dark" : "Light") Palette Colors")
                } footer: {
                    Text("Tap a swatch to pick a color or tap the hex code to enter an exact #RRGGBB value. Borders and dividers adapt automatically.")
                }

                Section("Readability Check") {
                    contrastCard
                }

                Section {
                    Button(role: .destructive) {
                        let base = InkAmpCustomAppTheme.classic
                        if editingDark {
                            draft.dark = base.dark
                        } else {
                            draft.light = base.light
                        }
                    } label: {
                        Label(
                            "Reset \(editingDark ? "Dark" : "Light") Variant to Classic",
                            systemImage: "arrow.counterclockwise",
                        )
                    }
                }
            }
            .navigationTitle(isNewTheme ? "New Theme" : "Theme Studio")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(draft)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .alert(
                activeHexFieldRole?.title ?? "Hex Color",
                isPresented: Binding(
                    get: { activeHexFieldRole != nil },
                    set: { if !$0 { activeHexFieldRole = nil } },
                ),
            ) {
                TextField("#RRGGBB", text: $hexInputText)
                #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                #endif
                Button("Apply") {
                    if let role = activeHexFieldRole,
                        CoverRGB8(hex: hexInputText) != nil
                    {
                        setHex(
                            AppThemePaletteHex.normalizedHex(hexInputText, fallback: hexValue(for: role)),
                            for: role,
                        )
                    }
                    activeHexFieldRole = nil
                }
                Button("Cancel", role: .cancel) {
                    activeHexFieldRole = nil
                }
            } message: {
                Text("Enter a 6-digit hex color such as #2563EB.")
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
            .onChange(of: photoItem) { _, item in
                Task { await applyPhotoItem(item) }
            }
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 620)
        #endif
    }

    // MARK: - Generate

    private var generateSection: some View {
        Section {
            ColorPicker("Accent color", selection: $seedAccent, supportsOpacity: false)
            Toggle("Use a second color", isOn: $includeSecondarySeed)
            if includeSecondarySeed {
                ColorPicker("Second color", selection: $seedSecondary, supportsOpacity: false)
            }
            Button {
                generateFromSeedColors()
            } label: {
                Label("Generate from Colors", systemImage: "paintpalette")
            }

            #if os(iOS)
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label("Generate from Screenshot or Photo", systemImage: "photo")
            }
            #else
            Button {
                showingImageImporter = true
            } label: {
                Label("Generate from Screenshot or Photo", systemImage: "photo")
            }
            #endif

            if let generateNote {
                Text(generateNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Generate Cohesive Theme")
        } footer: {
            Text("Fills Light and Dark together from one or two colors, or from a screenshot processed on this device. Review the preview, then Save.")
        }
    }

    private func generateFromSeedColors() {
        guard let accentHex = seedAccent.inkAmpHexString(),
            let accent = CoverRGB8(hex: accentHex)
        else { return }
        let secondary: CoverRGB8?
        if includeSecondarySeed, let hex = seedSecondary.inkAmpHexString() {
            secondary = CoverRGB8(hex: hex)
        } else {
            secondary = nil
        }
        applyGeneratedTheme(
            AppThemePaletteGenerator.theme(
                name: draft.name,
                accent: accent,
                secondary: secondary,
                id: draft.id,
            ),
            note: includeSecondarySeed
                ? "Generated Light and Dark from two colors."
                : "Generated Light and Dark from one color.",
        )
    }

    private func applyGeneratedTheme(_ theme: InkAmpCustomAppTheme, note: String) {
        draft.light = theme.light
        draft.dark = theme.dark
        seedAccent = Color(hex: theme.light.accent) ?? seedAccent
        seedSecondary = Color(hex: theme.light.secondaryAccent) ?? seedSecondary
        generateNote = note
    }

    private func applyImageData(_ data: Data) {
        guard let generated = AppThemeImageSampler.theme(from: data, name: draft.name, id: draft.id)
        else {
            generateNote = "That image could not be read. Try another screenshot or photo."
            return
        }
        applyGeneratedTheme(
            generated.theme,
            note: generated.usedLowColorFallback
                ? "That image had little color, so a muted accent was used."
                : "Generated Light and Dark from the image.",
        )
    }

    #if os(iOS)
    private func applyPhotoItem(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        let data = try? await item.loadTransferable(type: Data.self)
        await MainActor.run {
            if let data {
                applyImageData(data)
            } else {
                generateNote = "That image could not be read. Try another screenshot or photo."
            }
        }
    }
    #endif

    #if os(macOS)
    private func applyImportedImage(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first,
            let data = AppThemeImageSampler.data(from: url)
        else {
            generateNote = "That image could not be read. Try another screenshot or photo."
            return
        }
        applyImageData(data)
    }
    #endif

    // MARK: - Live Preview

    private var livePreviewCard: some View {
        let theme = previewTheme
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Home")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(theme.primaryText)
                Spacer()
                Text("SYNC")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(theme.isDark ? theme.secondaryAccent : theme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(theme.secondaryAccent.opacity(theme.isDark ? 0.28 : 0.24))
                    )
            }

            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [theme.accent, theme.secondaryAccent],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing,
                        )
                    )
                    .frame(width: 48, height: 64)
                    .overlay {
                        Image(systemName: "headphones")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(theme.onAccentLabel)
                    }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Project Hail Mary")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                    Text("Chapter 12 · 28m left")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)

                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(theme.border)
                            Capsule()
                                .fill(theme.progress)
                                .frame(width: proxy.size.width * 0.64)
                        }
                    }
                    .frame(height: 5)
                    .padding(.top, 2)

                    HStack(spacing: 6) {
                        Text("Continue")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(theme.onAccentLabel)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(theme.accent))
                        Text("POD")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(theme.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                Capsule().fill(theme.secondaryAccent.opacity(theme.isDark ? 0.18 : 0.20))
                            )
                    }
                    .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(theme.border, lineWidth: 1)
            )

            // Miniature elevated mini-player & tab bar strip
            HStack(spacing: 8) {
                Circle()
                    .fill(theme.accent)
                    .frame(width: 24, height: 24)
                    .overlay {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(theme.onAccentLabel)
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Now Playing Preview")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.primaryText)
                    Text("Mini-player & tab bar surface")
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.secondaryText)
                }
                Spacer()
                Image(systemName: "house.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.accent)
                Image(systemName: "books.vertical")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.tertiaryText)
                Image(systemName: "mic")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.tertiaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.surfaceElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(theme.divider, lineWidth: 1)
            )
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(theme.background)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    // MARK: - Color Rows & Contrast

    private func paletteColorRow(for role: PaletteRole) -> some View {
        let hex = hexValue(for: role)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(role.title)
                    .font(.subheadline.weight(.medium))
                Text(role.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button {
                hexInputText = hex
                activeHexFieldRole = role
            } label: {
                Text(hex)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.secondary.opacity(0.12))
                    )
            }
            .buttonStyle(.plain)

            ColorPicker(
                "",
                selection: colorBinding(for: role),
                supportsOpacity: false,
            )
            .labelsHidden()
        }
    }

    private var contrastCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let warning = contrastReport.warningSummary {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(warning)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button {
                    updateActivePalette { palette in
                        palette = palette.fixingTextContrast(isDark: editingDark)
                    }
                } label: {
                    Label("Auto-Fix Text Contrast", systemImage: "checkmark.shield")
                        .font(.subheadline.weight(.medium))
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    Text(
                        String(
                            format: "Legibility looks great (%.1f:1 text contrast).",
                            min(contrastReport.primaryOnBackground, contrastReport.primaryOnSurface),
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Bindings

    private func hexValue(for role: PaletteRole) -> String {
        let palette = activePalette
        switch role {
            case .accent: return palette.accent
            case .secondaryAccent: return palette.secondaryAccent
            case .background: return palette.background
            case .surface: return palette.surface
            case .surfaceElevated: return palette.surfaceElevated
            case .primaryText: return palette.primaryText
            case .secondaryText: return palette.secondaryText
        }
    }

    private func setHex(_ hex: String, for role: PaletteRole) {
        updateActivePalette { palette in
            switch role {
                case .accent: palette.accent = hex
                case .secondaryAccent: palette.secondaryAccent = hex
                case .background: palette.background = hex
                case .surface: palette.surface = hex
                case .surfaceElevated: palette.surfaceElevated = hex
                case .primaryText: palette.primaryText = hex
                case .secondaryText: palette.secondaryText = hex
            }
        }
    }

    private func colorBinding(for role: PaletteRole) -> Binding<Color> {
        Binding(
            get: { Color(hex: hexValue(for: role)) ?? .primary },
            set: { newColor in
                if let hex = newColor.inkAmpHexString() {
                    setHex(hex, for: role)
                }
            },
        )
    }
}
#endif
