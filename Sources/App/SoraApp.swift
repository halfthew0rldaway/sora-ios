import SwiftUI
import UniformTypeIdentifiers

@main
struct SoraApp: App {
    @StateObject private var viewModel = SoraViewModel()

    init() {
        SoraCrashLogger.install()
    }

    var body: some Scene {
        WindowGroup {
            SoraRootView(viewModel: viewModel)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct SoraRootView: View {
    @ObservedObject var viewModel: SoraViewModel
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var showPlayer = false
    @State private var showQueue = false
    @State private var showEq = false
    @State private var showLyrics = false
    @State private var showInfo = false
    @State private var showDiagnostics = false
    @State private var showSettings = false

    @State private var showFolderPicker = false
    @State private var showAudioFilePicker = false
    @State private var showM3UImporter = false
    @State private var albumAccent: Color = SoraPalette.alabaster.accentBlue

    private var isDark: Bool {
        switch viewModel.prefs.themeMode {
        case .light: return false
        case .dark: return true
        case .system: return systemScheme == .dark
        }
    }

    private var palette: SoraPalette {
        isDark ? .obsidian : .alabaster
    }

    private var playerOpen: Bool {
        showPlayer && viewModel.queueState.activeTrack != nil
    }

    var body: some View {
        ZStack {
            palette.background.ignoresSafeArea()

            // Base Explore Layer (recedes gently with depth scale when Player rises)
            ExploreScreen(
                viewModel: viewModel,
                onOpenPlayer: {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                        showPlayer = true
                    }
                },
                onPickFolder: { showFolderPicker = true },
                onImportFiles: { showAudioFilePicker = true },
                onImportM3U: { showM3UImporter = true }
            )
            .scaleEffect(playerOpen ? 0.94 : 1.0)
            .opacity(playerOpen ? 0.55 : 1.0)
            .clipShape(RoundedRectangle(cornerRadius: playerOpen ? 28 : 0, style: .continuous))
            .allowsHitTesting(!playerOpen)
            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: playerOpen)

            // Player Overlay
            if playerOpen {
                PlayerScreen(
                    viewModel: viewModel,
                    isVisible: showPlayer && !showLyrics,
                    onBack: {
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) {
                            showPlayer = false
                        }
                    },
                    onOpenQueue: { withAnimation(.easeOut(duration: 0.2)) { showQueue = true } },
                    onOpenEq: { withAnimation(.easeOut(duration: 0.2)) { showEq = true } },
                    onOpenLyrics: {
                        viewModel.loadLyricsForActiveTrack()
                        withAnimation(.easeOut(duration: 0.25)) { showLyrics = true }
                    },
                    onOpenInfo: { withAnimation(.easeOut(duration: 0.2)) { showInfo = true } },
                    onOpenDiagnostics: { withAnimation(.easeOut(duration: 0.2)) { showDiagnostics = true } },
                    onOpenSettings: { withAnimation(.easeOut(duration: 0.2)) { showSettings = true } }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(10)
            }

            // Conditionally Mounted Modal Sheets (0 overhead when closed)
            if showQueue {
                QueueSheet(
                    viewModel: viewModel,
                    onDismiss: { withAnimation(.easeOut(duration: 0.18)) { showQueue = false } }
                )
                .transition(.opacity)
                .zIndex(20)
            }

            if showEq {
                EqualizerSheet(
                    viewModel: viewModel,
                    onDismiss: { withAnimation(.easeOut(duration: 0.18)) { showEq = false } }
                )
                .transition(.opacity)
                .zIndex(21)
            }

            if showInfo, let track = viewModel.queueState.activeTrack {
                AudioStreamInfoSheet(
                    track: track,
                    isBitPerfect: viewModel.playbackState.isBitPerfect,
                    diagnostics: viewModel.playbackState.diagnostics,
                    onDismiss: { withAnimation(.easeOut(duration: 0.18)) { showInfo = false } }
                )
                .transition(.opacity)
                .zIndex(22)
            }

            if showDiagnostics {
                DiagnosticsSheet(
                    isBitPerfectMode: viewModel.playbackState.isBitPerfect,
                    diagnostics: viewModel.playbackState.diagnostics,
                    onDismiss: { withAnimation(.easeOut(duration: 0.18)) { showDiagnostics = false } }
                )
                .transition(.opacity)
                .zIndex(23)
            }

            if showSettings {
                SettingsSheet(
                    viewModel: viewModel,
                    onPickFolder: { showFolderPicker = true },
                    onImportFiles: { showAudioFilePicker = true },
                    onDismiss: { withAnimation(.easeOut(duration: 0.18)) { showSettings = false } }
                )
                .transition(.opacity)
                .zIndex(24)
            }

            if showLyrics, let track = viewModel.queueState.activeTrack {
                LyricsSheet(
                    track: track,
                    viewModel: viewModel,
                    onDismiss: { withAnimation(.easeOut(duration: 0.22)) { showLyrics = false } }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(25)
            }

            // Floating Toast + Undo Pill
            if let toast = viewModel.activeToast {
                VStack {
                    Spacer()
                    HStack(spacing: 12) {
                        Text(toast.message)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        if toast.canUndoQueue {
                            Button("UNDO") {
                                SoraHaptics.perform(viewModel.prefs.hapticIntensity, weight: 0.6)
                                viewModel.undoLastQueueAction()
                            }
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundStyle(albumAccent)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(isDark ? Color(hex: 0x282D38) : Color(hex: 0x1F2937))
                            .shadow(color: .black.opacity(0.28), radius: 10, x: 0, y: 4)
                    )
                    .padding(.horizontal, 20)
                    .padding(.bottom, 22)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(40)
            }
        }
        .environment(\.soraPalette, palette)
        .environment(\.soraAccent, albumAccent)
        .preferredColorScheme(viewModel.prefs.themeMode == .system ? nil : (isDark ? .dark : .light))
        .task(id: "\(viewModel.queueState.activeTrack?.coverPath ?? "")_\(isDark)") {
            let cover = viewModel.queueState.activeTrack?.coverPath ?? ""
            let nextColor = await AlbumAccentExtractor.extractAccent(
                coverPath: cover,
                isDark: isDark,
                fallback: palette.accentBlue
            )
            withAnimation(.easeInOut(duration: 0.42)) {
                albumAccent = nextColor
            }
        }
        .onOpenURL { url in
            viewModel.handleIncomingAudioURL(url)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background || phase == .inactive {
                viewModel.onAppBackgrounded()
            }
        }
        .sheet(isPresented: $showFolderPicker) {
            SoraDocumentPicker(
                contentTypes: SoraPickerTypes.folders,
                allowsMultipleSelection: false,
                asCopy: false,
                onPick: { urls in
                    showFolderPicker = false
                    if let first = urls.first {
                        viewModel.onFolderPicked(first)
                    }
                },
                onCancel: { showFolderPicker = false }
            )
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showAudioFilePicker) {
            SoraDocumentPicker(
                contentTypes: SoraPickerTypes.audioFiles,
                allowsMultipleSelection: true,
                asCopy: true,
                onPick: { urls in
                    showAudioFilePicker = false
                    viewModel.onAudioFilesImported(urls)
                },
                onCancel: { showAudioFilePicker = false }
            )
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showM3UImporter) {
            SoraDocumentPicker(
                contentTypes: SoraPickerTypes.playlists,
                allowsMultipleSelection: false,
                asCopy: true,
                onPick: { urls in
                    showM3UImporter = false
                    if let first = urls.first {
                        viewModel.importPlaylistFromM3U(first)
                    }
                },
                onCancel: { showM3UImporter = false }
            )
            .ignoresSafeArea()
        }
        .fileExporter(
            isPresented: $viewModel.exportingM3U,
            document: viewModel.exportM3UDocument,
            contentType: .m3uPlaylist,
            defaultFilename: viewModel.exportM3UFilename
        ) { result in
            switch result {
            case .success:
                viewModel.showToast("Exported \(viewModel.exportM3UFilename)")
            case .failure(let err):
                viewModel.showToast("Export failed: \(err.localizedDescription)")
            }
        }
    }
}
