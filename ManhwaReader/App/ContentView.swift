import SwiftUI

/// Temporary first screen. Phase 4 replaces it with the five tabs.
struct ContentView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "books.vertical.fill")
                .font(.system(size: 60))
                .foregroundStyle(.tint)
            Text("Manhwa Reader")
                .font(.title.bold())
            Text("It works!")
                .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    ContentView()
}
