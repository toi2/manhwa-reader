import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Picks comics from the Files app and shows the ones imported before.
struct LocalImportView: View {
    @StateObject private var importer = LocalArchiveImporter()
    @Query(filter: #Predicate<Manga> { $0.sourceID == "local" }, sort: \Manga.title) private var imported: [Manga]
    @State private var picking = false
    @State private var target = ""
    @State private var added: Manga?
    @State private var removing: Manga?

    private static let types: [UTType] = [.zip, .folder] + [UTType(filenameExtension: "cbz")].compactMap { $0 }

    var body: some View {
        Form {
            Section {
                Button { picking = true } label: { Label("Choose files or folders", systemImage: "folder") }.disabled(importer.isWorking)
            } footer: { Text("Works with CBZ files, ZIP files and folders of pictures. Each file or folder becomes a chapter. They are copied into the app, so you can read them without internet.") }
            if importer.isWorking { Section { ProgressView(value: importer.progress) { Text(importer.chapters.isEmpty ? "Opening…" : "Copying…") } } }
            if !importer.chapters.isEmpty {
                Section("Add to") {
                    Picker("Series", selection: $target) {
                        Text("New series").tag("")
                        ForEach(imported) { Text($0.title).tag($0.key) }
                    }
                    if target.isEmpty { TextField("Series name", text: $importer.title) }
                    Button("Import \(importer.chapters.count) chapter\(importer.chapters.count == 1 ? "" : "s")") {
                        Task { added = await importer.save(to: imported.first { $0.key == target }) }
                    }
                    .bold()
                }
                .disabled(importer.isWorking)
                Section("Found") {
                    ForEach(importer.chapters) { chapter in LabeledContent(chapter.name, value: "\(chapter.count) pages") }
                }
            }
            if !imported.isEmpty {
                Section {
                    ForEach(imported) { manga in
                        NavigationLink { MangaDetailView(manga: manga) } label: { LabeledContent(manga.title, value: "\(manga.totalCount) chapters") }
                            .swipeActions { Button("Delete", systemImage: "trash") { removing = manga }.tint(.red) }
                    }
                } header: { Text("Imported") } footer: { Text("Swipe left to delete one from the app.") }
            }
        }
        .screenBackground()
        .navigationTitle("My files")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: Self.types, allowsMultipleSelection: true) { result in
            target = ""
            switch result {
            case .success(let urls): if !urls.isEmpty { Task { await importer.pick(urls) } }
            case .failure(let error): importer.errorText = error.localizedDescription
            }
        }
        .sheet(item: $added) { CategoryPicker(manga: $0).presentationDetents([.medium, .large]) }
        .confirmationDialog("Delete this comic from the app?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { manga in
            Button("Delete \(manga.title)", role: .destructive) { LocalArchiveImporter.delete(manga) }
        } message: { _ in Text("Your reading progress for it is deleted too. The original files stay in the Files app.") }
        .errorAlert($importer.errorText)
        .onDisappear { if !importer.isWorking, !picking { importer.clear() } }
    }
}
