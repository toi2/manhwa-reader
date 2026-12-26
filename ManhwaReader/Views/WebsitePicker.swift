import SwiftUI

/// Finds the same series on a website by hand, then moves your progress to it.
struct WebsitePicker: View {
    let manga: Manga
    let host: String
    @State var title: String
    var onMoved: () -> Void

    @StateObject private var model = BrowserModel()
    @State private var working = false
    @State private var found: Manga?
    @Environment(\.dismiss) private var dismiss

    private var ready: Bool { model.series != nil || model.webtoonLink != nil }

    /// Read chapters that the new place does not have.
    private func missing(_ new: Manga) -> Int {
        Set(manga.chapters.filter(\.read).map(\.number)).subtracting(new.chapters.map(\.number)).count
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button("Cancel") { dismiss() }.accessibilityIdentifier("cancelWebsite")
                TextField("Title or web address", text: $title)
                    .autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search)
                    .onSubmit { search() }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color(.secondarySystemFill), in: .capsule)
                    .accessibilityIdentifier("websiteSearch")
                Button("Back", systemImage: "chevron.left") { model.webView?.goBack() }.labelStyle(.iconOnly).disabled(!model.canGoBack)
            }
            .padding(.horizontal).padding(.vertical, 8)
            if model.isLoading { ProgressView(value: model.progress).progressViewStyle(.linear) }
            if let webView = model.webView { WebPage(webView: webView) } else { Spacer() }
            VStack(spacing: 8) {
                Button(action: check) {
                    HStack {
                        if working { ProgressView().tint(.white) }
                        Text("Move here")
                        if model.webtoonLink == nil, let count = model.series?.chapters.count { Text("\(count) chapters").font(.caption).opacity(0.8) }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(!ready || working)
                .accessibilityIdentifier("moveHere")
                if !ready { Text("Open the page of the series that lists its chapters.").font(.caption).foregroundStyle(.secondary) }
            }
            .padding().background(.bar)
        }
        .onAppear { search() }
        .alert("Move this series?", isPresented: Binding(get: { found != nil }, set: { if !$0 { found = nil } }), presenting: found) { new in
            Button("Cancel", role: .cancel) {}
            Button("Move") {
                Library.transfer(manga, to: new)
                dismiss()
                onMoved()
            }
        } message: { new in
            let lost = missing(new)
            Text("\"\(new.title)\" on \(SourceManager.shared.name(new.sourceID)) has \(new.totalCount) chapters."
                + (lost > 0 ? " \(lost) chapters you have read are missing there, so their read marks will not move." : " Everything you have read is there."))
        }
        .errorAlert($model.errorText)
    }

    /// Searches this website for the title, or opens the text when it is an address.
    private func search() {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let isAddress = !text.contains(" ") && text.contains(".")
        model.go(isAddress ? text : Websites.search(text, on: host))
    }

    private func check() {
        working = true
        Task {
            do {
                let new = try await model.saveSeries()
                if new.key == manga.key { throw AppError("This is the series you are moving. Open it on another website or source.") }
                guard new.totalCount > 0 else { throw AppError("No chapters were found on this page.") }
                found = new
            } catch { model.errorText = error.localizedDescription }
            working = false
        }
    }
}
