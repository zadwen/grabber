import QuickLook
import SwiftUI

struct LibraryView: View {
    @EnvironmentObject var vm: DownloadViewModel
    @State private var files: [URL] = []
    @State private var preview: URL?

    var body: some View {
        NavigationStack {
            List {
                if files.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "tray").font(.largeTitle).foregroundStyle(.secondary)
                        Text("No downloads yet").foregroundStyle(.secondary)
                        Text("Files are also in the Files app › On My iPhone › Grabber.")
                            .font(.caption).foregroundStyle(.tertiary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .listRowBackground(Color.clear)
                }
                ForEach(files, id: \.self) { url in
                    Button { preview = url } label: { FileRow(url: url) }
                        .foregroundStyle(.primary)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { delete(url) } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .leading) {
                            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                                .tint(.blue)
                            if Library.isVideo(url) {
                                Button { vm.saveToPhotos(url) } label: {
                                    Label("Photos", systemImage: "photo")
                                }
                                .tint(.purple)
                            }
                        }
                        .contextMenu {
                            ShareLink(item: url)
                            if Library.isVideo(url) {
                                Button { vm.saveToPhotos(url) } label: {
                                    Label("Save to Photos", systemImage: "photo")
                                }
                            }
                            Button(role: .destructive) { delete(url) } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                }
            }
            .navigationTitle("Library")
            .refreshable { reload() }
            .onAppear { reload() }
            .onChange(of: vm.libraryVersion) { _ in reload() }
            .quickLookPreview($preview, in: files)
        }
    }

    private func reload() {
        files = Library.allFiles()
    }

    private func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        reload()
    }
}

private struct FileRow: View {
    let url: URL

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: Library.isVideo(url) ? "film.fill" : "music.note")
                .font(.title3)
                .frame(width: 40, height: 40)
                .background(Color.purple.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(.purple)
            VStack(alignment: .leading, spacing: 3) {
                Text(url.deletingPathExtension().lastPathComponent)
                    .font(.subheadline).lineLimit(2)
                Text("\(url.pathExtension.uppercased()) · \(Library.size(url).fileSizeString) · \(Library.modified(url).formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
