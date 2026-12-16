import Foundation
import Photos
import UIKit

@MainActor
final class DownloadViewModel: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case video, audio
        var id: String { rawValue }
        var title: String { self == .video ? "Video" : "Audio" }
    }

    enum Phase: Equatable {
        case idle
        case fetchingInfo
        case serverWorking(progress: Double?, label: String)
        case transferring(Double)
        case done(URL)
    }

    enum Tab: Hashable { case download, library, settings }

    @Published var selectedTab: Tab = .download
    @Published var urlText = ""
    @Published var info: MediaInfo?
    @Published var mode: Mode = .video
    @Published var quality = "best"
    @Published var audioFormat = "mp3"
    @Published var compat = true
    @Published var phase: Phase = .idle
    @Published var errorMessage: String?
    @Published var toast: String?
    @Published var libraryVersion = 0

    private var currentTask: Task<Void, Never>?
    private var infoTask: Task<Void, Never>?

    var isBusy: Bool {
        switch phase {
        case .fetchingInfo, .serverWorking, .transferring: return true
        default: return false
        }
    }

    var qualityOptions: [String] {
        let heights = info?.heights.filter { $0 >= 144 } ?? []
        let list = heights.isEmpty ? [1080, 720, 480] : heights
        return ["best"] + list.map(String.init)
    }

    // MARK: - Incoming links (grabber://download?url=… or a pasted link)

    func handleIncoming(_ url: URL) {
        var link: String?
        if url.scheme?.lowercased() == "grabber" {
            link = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "url" })?.value
        } else {
            link = url.absoluteString
        }
        guard let link, !link.isEmpty else { return }
        selectedTab = .download
        urlText = link
        fetchInfo()
    }

    /// Pulls the first http(s) link out of whatever text was pasted/shared.
    func extractLink(from text: String) -> String {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        if let match = detector?.firstMatch(in: text, range: range), let url = match.url,
           url.scheme?.hasPrefix("http") == true {
            return url.absoluteString
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Info

    func fetchInfo() {
        let link = extractLink(from: urlText)
        guard !link.isEmpty, !isBusy else { return }
        urlText = link
        info = nil
        quality = "best"
        phase = .fetchingInfo
        infoTask = Task {
            do {
                let client = try APIClient.fromSettings()
                let result = try await client.info(for: link)
                guard !Task.isCancelled else { return }
                info = result
                // No video formats at all (e.g. SoundCloud): switch to audio
                if result.heights.isEmpty && (result.extractor ?? "").lowercased().contains("soundcloud") {
                    mode = .audio
                }
                phase = .idle
            } catch {
                phase = .idle
                if !(error is CancellationError) && !Task.isCancelled {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Download

    func startDownload() {
        let link = extractLink(from: urlText)
        guard !link.isEmpty, !isBusy else { return }
        urlText = link
        currentTask = Task { await runDownload(link: link) }
    }

    func cancel() {
        infoTask?.cancel()
        currentTask?.cancel()
        phase = .idle
    }

    func reset() {
        urlText = ""
        info = nil
        phase = .idle
    }

    private func runDownload(link: String) async {
        let bgTask = UIApplication.shared.beginBackgroundTask(withName: "GrabberDownload")
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            UIApplication.shared.isIdleTimerDisabled = false
            UIApplication.shared.endBackgroundTask(bgTask)
        }

        var jobID: String?
        var client: APIClient?
        do {
            let api = try APIClient.fromSettings()
            client = api
            phase = .serverWorking(progress: nil, label: "Starting…")

            let request = JobRequest(url: link, mode: mode.rawValue, quality: quality,
                                     audioFormat: audioFormat, compat: compat)
            var status = try await api.createJob(request)
            jobID = status.id

            // Wait for the server to finish downloading/converting
            while status.status != "done" {
                if status.status == "error" {
                    throw APIError(message: status.error ?? "Download failed on the server.")
                }
                let label: String
                switch status.status {
                case "processing": label = "Processing on server…"
                case "queued": label = "Waiting in queue…"
                default:
                    if let p = status.progress {
                        label = "Server downloading \(Int(p * 100))%"
                    } else {
                        label = "Server downloading…"
                    }
                }
                phase = .serverWorking(progress: status.status == "processing" ? nil : status.progress, label: label)
                try await Task.sleep(nanoseconds: 700_000_000)
                status = try await api.job(status.id)
            }

            // Pull the finished file to the phone
            phase = .transferring(0)
            let name = status.filename ?? "download.\(mode == .audio ? audioFormat : "mp4")"
            let destination = Library.uniqueURL(for: name)
            let downloader = FileDownloader(destination: destination) { [weak self] p in
                Task { @MainActor in
                    guard let self else { return }
                    if case .transferring = self.phase { self.phase = .transferring(p) }
                }
            }
            let saved = try await downloader.download(api.fileRequest(status.id))
            await api.deleteJob(status.id)
            libraryVersion += 1
            phase = .done(saved)
        } catch {
            if let jobID, let client { await client.deleteJob(jobID) }
            if error is CancellationError || Task.isCancelled {
                phase = .idle
            } else {
                phase = .idle
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Photos

    func saveToPhotos(_ url: URL) {
        Task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                errorMessage = "Allow Grabber to add photos in Settings › Privacy › Photos."
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                }
                toast = "Saved to Photos"
            } catch {
                errorMessage = "Photos couldn't save this video. Try turning on \"iPhone-compatible\" and download again.\n\n\(error.localizedDescription)"
            }
        }
    }
}
