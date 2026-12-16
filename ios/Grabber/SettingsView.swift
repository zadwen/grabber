import SwiftUI

struct SettingsView: View {
    @AppStorage("serverURL") private var serverURL = ""
    @AppStorage("apiKey") private var apiKey = ""
    @State private var testing = false
    @State private var testResult: String?
    @State private var testOK = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("192.168.1.20:8787", text: $serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("API key (optional)", text: $apiKey)
                } header: {
                    Text("Server")
                } footer: {
                    Text("The address shown when you start the Grabber server on your PC. At home use your PC's Wi-Fi address; away from home use its Tailscale address.")
                }

                Section {
                    Button {
                        Task { await test() }
                    } label: {
                        HStack {
                            Text("Test connection")
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(serverURL.isEmpty || testing)

                    if let testResult {
                        Label(testResult, systemImage: testOK ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(testOK ? .green : .red)
                            .font(.subheadline)
                    }
                }

                Section("Share sheet shortcut") {
                    Text("To send links straight from TikTok, Instagram, YouTube and so on: make a Shortcut that receives URLs from the Share Sheet and runs Open URL with  grabber://download?url=[Shortcut Input]")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                    Link("Grabber on GitHub", destination: URL(string: "https://github.com/zadwen")!)
                }
            }
            .navigationTitle("Settings")
        }
    }

    private func test() async {
        testing = true
        defer { testing = false }
        do {
            let health = try await APIClient(address: serverURL, apiKey: apiKey).health()
            testOK = health.ffmpeg
            testResult = health.ffmpeg
                ? "Connected · yt-dlp \(health.ytdlpVersion)"
                : "Connected, but ffmpeg is missing on the server"
        } catch {
            testOK = false
            testResult = error.localizedDescription
        }
    }
}
