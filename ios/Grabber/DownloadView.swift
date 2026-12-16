import SwiftUI

struct DownloadView: View {
    @EnvironmentObject var vm: DownloadViewModel
    @AppStorage("serverURL") private var serverURL = ""
    @FocusState private var linkFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                if serverURL.isEmpty {
                    Section {
                        Button {
                            vm.selectedTab = .settings
                        } label: {
                            Label("Set up your server address first", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                }

                Section("Link") {
                    TextField("Paste a video link", text: $vm.urlText, axis: .vertical)
                        .lineLimit(1...4)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($linkFocused)
                        .submitLabel(.go)
                        .onSubmit { vm.fetchInfo() }

                    HStack(spacing: 12) {
                        PasteButton(payloadType: String.self) { strings in
                            Task { @MainActor in
                                vm.urlText = vm.extractLink(from: strings.first ?? "")
                                vm.fetchInfo()
                            }
                        }
                        .labelStyle(.titleAndIcon)

                        Spacer()

                        if !vm.urlText.isEmpty {
                            Button(role: .destructive) { vm.reset() } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.borderless)
                            .disabled(vm.isBusy)
                        }

                        Button("Get info") {
                            linkFocused = false
                            vm.fetchInfo()
                        }
                        .buttonStyle(.borderless)
                        .disabled(vm.urlText.isEmpty || vm.isBusy)
                    }
                }

                if vm.phase == .fetchingInfo {
                    Section {
                        HStack { ProgressView(); Text("Looking up the link…").foregroundStyle(.secondary) }
                    }
                }

                if let info = vm.info {
                    Section { InfoCard(info: info) }
                }

                Section("Options") {
                    Picker("Type", selection: $vm.mode) {
                        ForEach(DownloadViewModel.Mode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if vm.mode == .video {
                        Picker("Quality", selection: $vm.quality) {
                            ForEach(vm.qualityOptions, id: \.self) { q in
                                Text(q == "best" ? "Best available" : "\(q)p").tag(q)
                            }
                        }
                        Toggle(isOn: $vm.compat) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("iPhone-compatible")
                                Text("H.264 MP4 that Photos can save. Turn off for 4K/max quality.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Picker("Format", selection: $vm.audioFormat) {
                            Text("MP3").tag("mp3")
                            Text("M4A (AAC)").tag("m4a")
                        }
                    }
                }
                .disabled(vm.isBusy)

                Section { actionArea }
            }
            .navigationTitle("Grabber")
        }
    }

    @ViewBuilder private var actionArea: some View {
        switch vm.phase {
        case .idle, .fetchingInfo:
            Button {
                linkFocused = false
                vm.startDownload()
            } label: {
                Label("Download", systemImage: "arrow.down.to.line")
                    .frame(maxWidth: .infinity)
                    .font(.headline)
            }
            .disabled(vm.urlText.isEmpty || vm.isBusy)

        case .serverWorking(let progress, let label):
            progressRow(progress: progress, label: label)

        case .transferring(let p):
            progressRow(progress: p, label: "Saving to iPhone \(Int(p * 100))%")

        case .done(let url):
            VStack(alignment: .leading, spacing: 12) {
                Label(url.lastPathComponent, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .lineLimit(2)
                HStack(spacing: 10) {
                    if Library.isVideo(url) {
                        Button {
                            vm.saveToPhotos(url)
                        } label: {
                            Label("Save to Photos", systemImage: "photo.on.rectangle")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    ShareLink(item: url) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                }
                Button("Download another") { vm.reset() }
                    .buttonStyle(.borderless)
            }
            .padding(.vertical, 4)
        }
    }

    private func progressRow(progress: Double?, label: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let progress {
                ProgressView(value: progress)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            HStack {
                Text(label).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .destructive) { vm.cancel() }
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct InfoCard: View {
    let info: MediaInfo

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: info.thumbnail.flatMap { URL(string: $0) }) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ZStack {
                    Color.secondary.opacity(0.15)
                    Image(systemName: "film").foregroundStyle(.secondary)
                }
            }
            .frame(width: 112, height: 63)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text(info.title).font(.subheadline.weight(.semibold)).lineLimit(3)
                if let up = info.uploader { Text(up).font(.caption).foregroundStyle(.secondary) }
                HStack(spacing: 8) {
                    if let d = info.duration { Text(d.durationString) }
                    if let ex = info.extractor { Text(ex) }
                    if let top = info.heights.first { Text("up to \(top)p") }
                }
                .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
