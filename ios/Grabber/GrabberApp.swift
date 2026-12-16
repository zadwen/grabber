import SwiftUI

@main
struct GrabberApp: App {
    @StateObject private var vm = DownloadViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(vm)
                .tint(.purple)
                .onOpenURL { url in vm.handleIncoming(url) }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var vm: DownloadViewModel

    var body: some View {
        TabView(selection: $vm.selectedTab) {
            DownloadView()
                .tabItem { Label("Download", systemImage: "arrow.down.circle.fill") }
                .tag(DownloadViewModel.Tab.download)
            LibraryView()
                .tabItem { Label("Library", systemImage: "folder.fill") }
                .tag(DownloadViewModel.Tab.library)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(DownloadViewModel.Tab.settings)
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { vm.errorMessage != nil },
            set: { if !$0 { vm.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { vm.errorMessage = nil }
        } message: {
            Text(vm.errorMessage ?? "")
        }
        .overlay(alignment: .top) {
            if let toast = vm.toast {
                Text(toast)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task {
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        withAnimation { vm.toast = nil }
                    }
            }
        }
        .animation(.spring(), value: vm.toast)
    }
}
