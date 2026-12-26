import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct SayoSignApp: App {
    @UIApplicationDelegateAdaptor(BackgroundDownloadAppDelegate.self) private var downloadDelegate
    @StateObject private var state = AppState.shared
    @StateObject private var certImport = CertificateImportCoordinator.shared
    @ObservedObject private var localization = LocalizationManager.shared

    init() {
        // The app ships its own floating glass tab bar on every supported iOS
        // version, so the native bar must never be laid out underneath it.
        UITabBar.appearance().isHidden = true
    }

    var body: some Scene {
        WindowGroup {
            let accent = AccentPalette(state.settings.accentHex) ?? AccentPalette(AccentPalette.defaultHex)!
            AppShell(state: state, certImport: certImport, localization: localization)
                .environment(\.sayoAccent, accent)
                .accentColor(accent.adaptiveInk)
                .tint(accent.adaptiveInk)
                .preferredColorScheme(state.settings.appearance == 1 ? .light : state.settings.appearance == 2 ? .dark : nil)
                .environment(\.locale, localization.locale)
                .environment(\.layoutDirection, localization.layoutDirection)
                .onOpenURL { state.handleOpen($0) }
        }
    }
}

private struct AppShell: View {
    @ObservedObject var state: AppState
    @ObservedObject var certImport: CertificateImportCoordinator
    @ObservedObject var localization: LocalizationManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showLaunch = true

    var body: some View {
        ZStack {
            RootView()
                .environmentObject(state)
                .environmentObject(certImport)
                .id(localization.revision)
                .opacity(showLaunch ? 0 : 1)

            if showLaunch {
                LaunchExperienceView()
                    .transition(.opacity.combined(with: .scale(scale: 1.015)))
                    .zIndex(100)
            }
        }
        .task {
            _ = BackgroundDownloads.shared
            await UpdateStore.shared.checkIfNeeded()
        }
        .onAppear {
            guard showLaunch else { return }
            guard !reduceMotion else {
                showLaunch = false
                return
            }
            // The signing engine and inbox scan already run behind this overlay.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.65) {
                withAnimation(.easeInOut(duration: 0.55)) { showLaunch = false }
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var certImport: CertificateImportCoordinator
    @Environment(\.scenePhase) var phase

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $state.tab) {
                LibraryView()
                    .floatingTabBarInset()
                    .tag(0)
                PluginLibraryView(isRoot: true)
                    .floatingTabBarInset()
                    .tag(1)
                SourcesView()
                    .floatingTabBarInset()
                    .tag(2)
                SettingsView()
                    .floatingTabBarInset()
                    .tag(3)
                DownloadCenterView()
                    .floatingTabBarInset()
                    .tag(4)
            }
            .hideSystemTabBar()
            .zIndex(0)

            VStack {
                Spacer()
                FloatingTabBar(selection: $state.tab, tabs: state.settings.visibleTabs)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .zIndex(5)

            if let t = state.toast {
                ToastView(text: t)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .padding(.top, 8)
                    .onTapGesture { state.toast = nil }
                    .zIndex(10)
                    .accessibilityAction(named: L("Dismiss")) { state.toast = nil }
            }
            if let b = state.busy {
                HStack(spacing: 10) {
                    ProgressView().tint(Theme.coral)
                    Text(b).font(SayoType.captionStrong)
                        .foregroundColor(Theme.textPrimary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .glassPanelCompat()
                .padding(.top, 8)
                .zIndex(9)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.82), value: state.toast)
        .animation(.easeInOut(duration: 0.25), value: state.busy)
        .background {
            if let review = state.versionReviews.first {
                Color.clear.id(review.id)
                    .alert(item: .constant(review)) { item in
                        let local = item.localVersion.map { "\n" + L("Imported") + "  " + $0 } ?? ""
                        let message = item.app.name + " · " + item.app.bundleID + local
                            + "\n" + L("Sources") + "  " + item.sourceVersion + "\nIPA  " + item.app.version
                        let replacing = item.localVersion != nil
                        let accept = { state.resolveVersionReview(item.id, accept: true) }
                        let mismatch = !item.sourceVersion.isEmpty && SourceAction.resolve(local: item.sourceVersion, remote: item.app.version) != .redownload
                        return Alert(title: Text(L(mismatch ? "The IPA version does not match the source." : "Replace the imported IPA?")),
                                     message: Text(message),
                                     primaryButton: replacing ? .destructive(Text(L("Replace")), action: accept)
                                                              : .default(Text(L("Import")), action: accept),
                                     secondaryButton: .cancel(Text(L("Cancel"))) {
                                         state.resolveVersionReview(item.id, accept: false)
                                     })
                    }
            }
        }
        .sheet(isPresented: $certImport.presented) {
            ImportCertificateView(prefillP12: certImport.p12, prefillProfile: certImport.profile)
                .environmentObject(state)
        }
        .fullScreenCover(item: $state.pendingSign) { app in
            SignView(app: app).environmentObject(state)
        }
        .task { await state.refreshSources() }
        .onChange(of: state.tab) { tab in
            if !state.settings.visibleTabs.contains(tab), (0...4).contains(tab) {
                var tabs = state.settings.visibleTabs
                tabs.insert(tab, at: max(0, tabs.count - 1))
                state.settings.tabOrder = tabs
            }
            if tab == 2 { Task { await state.refreshSources() } }
        }
        .onChange(of: phase) { p in
            if p == .active {
                DownloadActivityCoordinator.shared.sync(BackgroundDownloads.shared.records, force: true)
                Task { await state.scanInbox() }
                Task { await state.refreshSources() }
                Task { await UpdateStore.shared.checkIfNeeded() }
            }
        }
        .task {
            if Diagnostics.enabled { await Diagnostics.run(state) }
            await state.scanInbox()
            if state.certificates.contains(where: { $0.ocspChecked == nil || $0.ocspChecked! < Date().addingTimeInterval(-3600) }) {
                await state.refreshAllOCSP()
            }
        }
    }
}

extension UTType {
    static let ipa = UTType(filenameExtension: "ipa") ?? .data
    static let tipa = UTType(filenameExtension: "tipa") ?? .data
    static let p12 = UTType(filenameExtension: "p12") ?? .data
    static let mobileprovision = UTType(filenameExtension: "mobileprovision") ?? .data
    static let deb = UTType(filenameExtension: "deb") ?? .data
    static let dylib = UTType(filenameExtension: "dylib") ?? .data
}
