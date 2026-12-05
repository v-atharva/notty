import CoreGraphics
import Foundation
import NottyCore
import PencilKit

struct NotebookUndoAvailability: Equatable, Sendable {
    let canUndo: Bool
    let canRedo: Bool
    let isUsingTool: Bool

    static let unavailable = Self(canUndo: false, canRedo: false, isUsingTool: false)
}

@MainActor
struct NotebookCanvasControls {
    let undo: () -> Void
    let redo: () -> Void
    let setPaletteSuppressed: (Bool) -> Void
    /// Grows the paper for a page the notebook adds on its own, as when writing reaches the foot
    /// of the last page; the paper never moves for it.
    let applyPageCount: (Int) -> Void
    /// Grows the paper for a page the user asked for, which the canvas brings into view. A host
    /// that passes none has the page added as the notebook's own, and nothing scrolls to it.
    let applyRequestedPageCount: (Int) -> Void
    /// Deletes a page, counted from zero, as one edit the canvas can undo; false when the canvas
    /// cannot delete one now. Nil for a host that offers no page deletion.
    let deletePage: ((Int) -> Bool)?
    /// The page filling the most of the paper in view, the one the Notebook menu offers to delete.
    /// The paper comes to rest first, so the page offered is the one that stays in view.
    let mostVisiblePage: (() -> Int?)?
    /// Marks a page, counted from zero, as the one a deletion is asked about, or clears the mark.
    let markPage: ((Int?) -> Void)?
    let currentAvailability: () -> NotebookUndoAvailability
    let retire: (() -> Void)?

    init(
        undo: @escaping () -> Void,
        redo: @escaping () -> Void,
        setPaletteSuppressed: @escaping (Bool) -> Void,
        applyPageCount: @escaping (Int) -> Void,
        applyRequestedPageCount: ((Int) -> Void)? = nil,
        deletePage: ((Int) -> Bool)? = nil,
        mostVisiblePage: (() -> Int?)? = nil,
        markPage: ((Int?) -> Void)? = nil,
        currentAvailability: @escaping () -> NotebookUndoAvailability = { .unavailable },
        retire: (() -> Void)? = nil
    ) {
        self.undo = undo
        self.redo = redo
        self.setPaletteSuppressed = setPaletteSuppressed
        self.applyPageCount = applyPageCount
        self.applyRequestedPageCount = applyRequestedPageCount ?? applyPageCount
        self.deletePage = deletePage
        self.mostVisiblePage = mostVisiblePage
        self.markPage = markPage
        self.currentAvailability = currentAvailability
        self.retire = retire
    }
}

struct NotebookToolCompletion: Sendable {
    let generation: UInt64
    let pageCount: Int
    /// The strokes the tool use added that reach the bottom fifth of the last page or below it.
    let nearEndStrokes: Set<UUID>
    let capturedAt: Date
    let uptime: TimeInterval

    /// Whether the tool use wrote near the end of the paper, which asks for another page.
    var nearPaperEnd: Bool { !nearEndStrokes.isEmpty }
}

enum NotebookPaperMetrics {
    static let pageWidth: Double = 794

    static var geometry: PaperGeometry { PaperGeometry(pageWidth: pageWidth) }

    /// Whether any of `strokes` reaches the bottom fifth of the last of `pageCount` pages or
    /// below it. Only ink a tool use has just added asks for another page, so ink already resting
    /// there, as on a page that moved up when a page before it was deleted, never does.
    static func isNearPaperEnd(_ strokes: some Sequence<PKStroke>, pageCount: Int) -> Bool {
        !geometry.strokesNearEnd(strokes, pageCount: pageCount).isEmpty
    }
}
