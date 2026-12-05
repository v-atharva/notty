import Foundation
import NottyCore
import SwiftUI

@MainActor
struct NotebookScreen: View {
    /// How far below the top safe area the header reaches.
    static let headerExtent = NotebookTheme.headerTopGap + NotebookTheme.headerHeight
    /// Room the toolbar host keeps below the top safe area for the header, so a docked toolbar sits
    /// just below the header and stays put when the header leaves.
    static let headerReservation = headerExtent + NotebookTheme.headerToolbarGap - EditorToolbarLayout.margin

    @StateObject private var session: NotebookSession

    private let startNewNotebook: (@MainActor () async -> Void)?

    init(
        session: NotebookSession = NotebookSession(),
        startNewNotebook: (@MainActor () async -> Void)? = nil
    ) {
        _session = StateObject(wrappedValue: session)
        self.startNewNotebook = startNewNotebook
    }
    @State private var showsRecoveryCopies = false
    /// The window scene's tool store, resolved while the notebook opens, so the toolbar shows with
    /// the header in the editor's first frame.
    @State private var sceneStore: NotebookSceneToolStore?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let _ = session.renderDiagnostics.screenBodyCount += 1
        // Kept for the future library; the editor draws its own header in place of the bar.
        NavigationStack {
            Group {
                switch session.loadState {
                case .loading:
                    NotebookStatusCard(loading: "Opening notebook")
                        .centredOnPaper()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let failure):
                    NotebookStatusCard(title: "Couldn't open notebook", message: failure.message) {
                        Button("Try opening again") { Task { await session.load() } }
                    } secondary: {
                        if let startNewNotebook {
                            Button("Start new notebook and keep this one") {
                                Task { await startNewNotebook() }
                            }
                        }
                    }
                    .centredOnPaper()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ready:
                    editor
                }
            }
            .background { NotebookTheme.paperIvory.color.ignoresSafeArea() }
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle(session.title)
        }
        .tint(NotebookTheme.controlTint.color)
        .preferredColorScheme(.light)
        .modifier(NotebookStatusBarScheme(model: session.statusBarModel))
        .sheet(isPresented: $showsRecoveryCopies, onDismiss: session.endRecoveryCopiesPresentation) {
            NotebookRecoveryView(session: session)
        }
        .notebookChromePresentation(showsRecoveryCopies, chrome: session.writingChrome)
        .modifier(NotebookPageDeletionAlert(
            prompt: session.pageDeletionPrompt, gate: session.gateModel, commands: session.commandModel
        ))
        .background {
            NotebookWindowSceneReader { scene in
                let owner = NotebookSceneToolStore.owner(for: scene)
                if sceneStore !== owner { sceneStore = owner }
            }
        }
        .task { await session.load() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { session.flush() }
        }
        .onDisappear { session.flush() }
    }

    private var editor: some View {
        ZStack(alignment: .top) {
            NotebookToolbarHost(
                store: sceneStore, extendsCanvasUnderChrome: true, topReservation: Self.headerReservation,
                headerExtent: Self.headerExtent
            ) {
                NotebookCanvas(session: session)
                    .id(session.canvasGeneration)
            }
            NotebookHeaderHost(session: session, openRecoveryCopies: openRecoveryCopies)
                .frame(height: Self.headerExtent)
                .padding(.horizontal, NotebookTheme.headerSideInset)
                // The header is read first, then the toolbar, then the page.
                .accessibilitySortPriority(2)
        }
        .background { NotebookWritingCommands(chrome: session.writingChrome) }
    }

    private func openRecoveryCopies() {
        guard session.beginRecoveryCopiesPresentation() else { return }
        showsRecoveryCopies = true
    }
}

/// The writing view's keyboard commands and its home-indicator preference. They live in the
/// screen's own hierarchy, which the canvas's responder chain reaches, and apart from the screen's
/// body, so only a change of writing view or of an open presentation redraws them.
private struct NotebookWritingCommands: View {
    @ObservedObject var chrome: NotebookWritingChrome

    var body: some View {
        ZStack {
            Button("Show or Hide Tools and Title", action: chrome.toggle)
                .keyboardShortcut("t", modifiers: [.command, .option])
            // While a popover or sheet is open, Escape is left to close it.
            if !chrome.isPresenting {
                Button("Show Tools and Title") { chrome.reveal(.sticky) }
                    .keyboardShortcut(.escape, modifiers: [])
            }
            // Titled for the shortcut overlay, where they appear without the menu around them.
            ForEach(EditorChromeMode.allCases, id: \.self) { mode in
                Button("Writing View: \(mode.title)") { chrome.setMode(mode) }
                    .keyboardShortcut(mode.shortcutKey, modifiers: [.command, .control])
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
        // Focus keeps the status bar but lets the home indicator fade over the page.
        .persistentSystemOverlays(chrome.mode == .focus ? .hidden : .automatic)
    }
}

/// Whether the status bar lies over the near-black below the last page rather than over paper.
@MainActor
final class NotebookStatusBarModel: ObservableObject {
    @Published private(set) var isOverDarkBackdrop = false

    func update(isOverDarkBackdrop: Bool) {
        guard isOverDarkBackdrop != self.isOverDarkBackdrop else { return }
        self.isOverDarkBackdrop = isOverDarkBackdrop
    }
}

/// Dark status-bar text over the paper, light over the near-black below it. Only this modifier
/// follows the model, so the change never redraws the screen it is applied to.
struct NotebookStatusBarScheme: ViewModifier {
    @ObservedObject var model: NotebookStatusBarModel

    func body(content: Content) -> some View {
        content.toolbarColorScheme(model.isOverDarkBackdrop ? .dark : .light, for: .statusBar)
    }
}
