import SwiftUI

struct ReaderView: View {
    @StateObject private var model: ReaderModel
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var showBars = false
    @State private var showSettings = false
    @State private var scrub: Double?
    @State private var originalBrightness: CGFloat = 0.5
    @State private var modeRaw: String?

    init(manga: Manga, chapter: Chapter) {
        _model = StateObject(wrappedValue: ReaderModel(manga: manga, chapter: chapter))
        _modeRaw = State(initialValue: manga.readerModeRaw)
    }

    private var mode: ReaderMode { modeRaw.flatMap(ReaderMode.init) ?? settings.readerMode }

    var body: some View {
        ZStack {
            Color(settings.readerBackground.color).ignoresSafeArea()
            ReaderPages(model: model, config: ReaderConfig(mode: mode, gap: settings.pageGap, crop: settings.cropBorders,
                                                           background: settings.readerBackground.color, preload: settings.preloadPages, taps: settings.tapLayout)) {
                withAnimation(.easeInOut(duration: 0.2)) { showBars.toggle() }
            }
            .ignoresSafeArea()

            if model.isLoading { ProgressView().controlSize(.large).tint(.gray) }
            if let error = model.errorText {
                VStack(spacing: 16) {
                    Label(error, systemImage: "wifi.exclamationmark").multilineTextAlignment(.center)
                    Button("Try again") { model.open(model.chapter) }.buttonStyle(.borderedProminent)
                    Button("Close") { dismiss() }
                }
                .padding(24)
                .background(.regularMaterial, in: .rect(cornerRadius: 16))
                .padding(32)
            }
            if settings.showPageNumber, !showBars, model.pageCount > 0 {
                Text("\(model.pageIndex + 1) / \(model.pageCount)")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.black.opacity(0.55), in: .capsule)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 4)
                    .allowsHitTesting(false)
            }
            if showBars { bars.transition(.opacity) }
        }
        .statusBarHidden(!showBars)
        .persistentSystemOverlays(showBars ? .automatic : .hidden)
        .sheet(isPresented: $showSettings) { ReaderSettingsSheet(manga: model.manga, modeRaw: $modeRaw).presentationDetents([.medium, .large]) }
        .onAppear {
                originalBrightness = UIScreen.main.brightness
            model.open(model.chapter)
            UIApplication.shared.isIdleTimerDisabled = settings.keepAwake
            Orientation.set(settings.rotationLock)
        }
        .onDisappear {
            model.close()
            UIApplication.shared.isIdleTimerDisabled = false
            UIScreen.main.brightness = originalBrightness
            Orientation.set(.auto)
        }
        .onChange(of: settings.rotationLock) { _, new in Orientation.set(new) }
        .onChange(of: settings.keepAwake) { _, new in UIApplication.shared.isIdleTimerDisabled = new }
        .onChange(of: phase) { _, new in if new != .active { model.saveProgress() } }
    }

    private var bars: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Button("Close", systemImage: "chevron.left") { dismiss() }
                    .accessibilityIdentifier("closeReader")
                VStack(alignment: .leading) {
                    Text(model.manga.title).font(.headline).lineLimit(1)
                    Text(model.chapter.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("Bookmark", systemImage: model.chapter.bookmarked ? "bookmark.fill" : "bookmark") {
                    Library.setBookmarked([model.chapter], !model.chapter.bookmarked)
                }
                Button("Reader settings", systemImage: "gearshape") { showSettings = true }
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            .padding()
            .background(.regularMaterial)

            Spacer()

            HStack(spacing: 14) {
                chapterButton("Previous chapter", "backward.end.fill", model.neighbour(-1))
                Text("\(Int(scrub ?? Double(model.pageIndex)) + 1)").monospacedDigit()
                Slider(value: Binding(get: { scrub ?? Double(model.pageIndex) }, set: { scrub = $0 }),
                       in: 0...Double(max(model.pageCount - 1, 1)), step: 1) { editing in
                    if !editing, let scrub { model.scrub(to: Int(scrub)); self.scrub = nil }
                }
                .disabled(model.pageCount < 2)
                .environment(\.layoutDirection, mode == .rightToLeft ? .rightToLeft : .leftToRight)
                .accessibilityLabel("Page")
                Text("\(model.pageCount)").monospacedDigit()
                chapterButton("Next chapter", "forward.end.fill", model.neighbour(1))
            }
            .font(.subheadline)
            .padding()
            .background(.regularMaterial)
        }
    }

    private func chapterButton(_ title: String, _ icon: String, _ target: Chapter?) -> some View {
        Button(title, systemImage: icon) { if let target { model.open(target, fromStart: true) } }
            .labelStyle(.iconOnly)
            .font(.title3)
            .disabled(target == nil)
    }
}

struct ReaderSettingsSheet: View {
    var manga: Manga?
    @Binding var modeRaw: String?
    @ObservedObject private var settings = AppSettings.shared
    @State private var brightness = UIScreen.main.brightness

    var body: some View {
        NavigationStack {
            Form {
                if let manga {
                    Section("This series") {
                        Picker("Reading mode", selection: $modeRaw) {
                            Text("Default (\(settings.readerMode.label))").tag(String?.none)
                            ForEach(ReaderMode.allCases, id: \.self) { Text($0.label).tag(String?.some($0.rawValue)) }
                        }
                        .onChange(of: modeRaw) { _, new in manga.readerModeRaw = new; Store.save() }
                    }
                    Section("Brightness") {
                        Slider(value: $brightness, in: 0...1) { Text("Brightness") } minimumValueLabel: { Image(systemName: "sun.min") } maximumValueLabel: { Image(systemName: "sun.max") }
                            .onChange(of: brightness) { _, new in UIScreen.main.brightness = new }
                    }
                }
                ReaderOptions()
            }
            .navigationTitle("Reader")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Shared by the reader's sheet and the Settings screen.
struct ReaderOptions: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Section("All series") {
            Picker("Default mode", selection: $settings.readerMode) { ForEach(ReaderMode.allCases, id: \.self) { Text($0.label) } }
            Picker("Tap zones", selection: $settings.tapLayout) { ForEach(TapLayout.allCases, id: \.self) { Text($0.label) } }
            Picker("Background", selection: $settings.readerBackground) { ForEach(ReaderBackground.allCases, id: \.self) { Text($0.label) } }
            Picker("Rotation", selection: $settings.rotationLock) { ForEach(RotationLock.allCases, id: \.self) { Text($0.label) } }
            Toggle("Keep screen on", isOn: $settings.keepAwake)
            Toggle("Show page number", isOn: $settings.showPageNumber)
            Toggle("Crop borders", isOn: $settings.cropBorders)
            LabeledContent("Page gap (continuous vertical)") {
                Slider(value: $settings.pageGap, in: 0...40, step: 4).frame(width: 120)
            }
            Stepper("Preload \(settings.preloadPages) pages", value: $settings.preloadPages, in: 1...15)
        }
    }
}
