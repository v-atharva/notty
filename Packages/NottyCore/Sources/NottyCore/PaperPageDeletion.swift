import CoreGraphics
import PencilKit

extension PaperGeometry {
    /// The page that fills the most of the visible paper, the span `top..<bottom` in paper points.
    /// Where pages fill it equally, as whole pages do when zoomed out, the one holding the span's
    /// centre wins, or failing that the one nearest it. The span is clipped to the paper first, so
    /// the head margin and the space below the last page count for nothing; a span wholly above
    /// or below the paper picks the nearer end page, and one that cannot be measured the first.
    public func mostVisiblePage(top: Double, bottom: Double, pageCount: Int) -> Int {
        guard pageCount > 1, top.isFinite, bottom.isFinite else { return 0 }
        let end = contentHeight(pageCount: pageCount)
        let lower = min(max(top, 0), end)
        let upper = min(max(bottom, 0), end)
        guard upper > lower else { return lower >= end ? pageCount - 1 : 0 }
        let centre = page(holding: (lower + upper) / 2, pageCount: pageCount)
        // Divider positions are products, so two whole pages can differ by a rounding error.
        let tolerance = pageHeight * 1e-9
        var best = centre
        var bestShown = -Double.infinity
        for index in page(holding: lower, pageCount: pageCount)...page(holding: upper, pageCount: pageCount) {
            let shown = min(upper, boundaryPosition(at: index + 1)) - max(lower, boundaryPosition(at: index))
            let isTie = abs(shown - bestShown) <= tolerance
            if shown > bestShown + tolerance || (isTie && abs(index - centre) < abs(best - centre)) {
                best = index
                bestShown = shown
            }
        }
        return best
    }

    /// The page holding the vertical position `y`; positions above the paper belong to the first
    /// page and positions below it to the last, so every position has one page.
    public func page(holding y: Double, pageCount: Int) -> Int {
        min(sectionIndex(atVerticalPosition: y), max(pageCount - 1, 0))
    }
}

/// Removing one page from the paper. The ink on that page goes, and the ink on every later page
/// moves up by exactly one page height to close the gap, so each later page keeps its writing.
///
/// A stroke belongs to the page holding the vertical midpoint of its rendered bounds, so a stroke
/// crossing a divider goes with the page holding most of its height. Ink above the first page or
/// below the last belongs to that end page. A stroke with no measurable bounds draws nothing and
/// is kept where it is.
public struct PaperPageDeletion: Sendable, Equatable {
    public enum Fate: Sendable, Equatable {
        /// On an earlier page: unchanged.
        case kept
        /// On the deleted page: removed.
        case removed
        /// On a later page: moved up by one page height.
        case movedUp
    }

    /// The deleted page, counted from zero.
    public let page: Int
    public let pageCount: Int
    public let geometry: PaperGeometry

    /// Nil unless `page` is one of `pageCount` pages and at least one page would remain.
    public init?(page: Int, pageCount: Int, geometry: PaperGeometry) {
        guard pageCount > 1, (0..<pageCount).contains(page) else { return nil }
        self.page = page
        self.pageCount = pageCount
        self.geometry = geometry
    }

    public var remainingPageCount: Int { pageCount - 1 }

    /// How far ink on later pages moves vertically: up by one page height.
    public var verticalShift: Double { -geometry.pageHeight }

    /// What becomes of a stroke whose rendered bounds run from `minY` to `maxY`.
    public func fate(ofStrokeFrom minY: Double, to maxY: Double) -> Fate {
        let midpoint = (minY + maxY) / 2
        guard midpoint.isFinite else { return .kept }
        let holder = geometry.page(holding: midpoint, pageCount: pageCount)
        if holder < page { return .kept }
        return holder == page ? .removed : .movedUp
    }
}

extension PaperGeometry {
    /// Whether ink reaching down to `maxY` lies in the bottom fifth of the last of `pageCount`
    /// pages or below it, where writing asks for another page.
    public func isNearEnd(maxY: Double, pageCount: Int) -> Bool {
        guard pageCount > 0, maxY.isFinite else { return false }
        let threshold = pageHeight * (Double(pageCount) - 0.2)
        return threshold.isFinite && maxY > threshold
    }
}

@available(iOS 27.0, macOS 27.0, *)
extension PaperGeometry {
    /// The identities of the strokes among `strokes` whose rendered ink reaches near the end of
    /// `pageCount` pages. A stroke with no measurable bounds reaches nowhere.
    public func strokesNearEnd(_ strokes: some Sequence<PKStroke>, pageCount: Int) -> Set<UUID> {
        var result = Set<UUID>()
        for stroke in strokes {
            let bounds = stroke.renderBounds
            guard !bounds.isNull, !bounds.isEmpty, bounds.minY.isFinite,
                  isNearEnd(maxY: Double(bounds.maxY), pageCount: pageCount) else { continue }
            result.insert(stroke.id)
        }
        return result
    }
}

/// A stroke's transform before and after a page step moved it, so the opposite step can put back
/// the exact transform of a stroke nothing else has moved since.
struct PaperStrokeMove: Sendable, Equatable {
    let before: CGAffineTransform
    let after: CGAffineTransform

    /// `stroke`'s transform once moved back by `shift`: the transform it had before the step if
    /// it still has the step's, otherwise its own with the shift.
    func reversed(_ stroke: PKStroke, by shift: CGAffineTransform) -> CGAffineTransform {
        stroke.transform == after ? before : stroke.transform.concatenating(shift)
    }
}

@available(iOS 27.0, macOS 27.0, *)
extension PaperPageDeletion {
    /// `drawing` with the page removed. The remaining strokes keep their order and their native
    /// identities; a moved stroke's transform gains the shift, which carries its path and its
    /// eraser mask together, so the codec stores it again under the same identity.
    public func apply(to drawing: PKDrawing) -> PKDrawing {
        removal(from: drawing).drawing
    }

    /// Removes the page from `drawing`, recording which strokes went, moved or stayed so that
    /// `PaperPageRemoval.reinsertion(into:pageCount:maximumPageCount:)` can put the page back on
    /// the paper as it is found later.
    public func removal(from drawing: PKDrawing) -> PaperPageRemoval {
        removal(from: drawing, classifying: { _ in nil })
    }

    /// Removes the page, sorting each stroke by `recorded` where it gives a fate and by the page
    /// holding the stroke's midpoint otherwise.
    func removal(
        from drawing: PKDrawing, keepingPageCount: Bool = false, classifying recorded: (UUID) -> Classified?
    ) -> PaperPageRemoval {
        let shift = CGAffineTransform(translationX: 0, y: CGFloat(verticalShift))
        var strokes: [PKStroke] = []
        var removed: [PaperPageRemoval.RemovedStroke] = []
        var moved: [UUID: PaperStrokeMove] = [:]
        var kept = Set<UUID>()
        strokes.reserveCapacity(drawing.strokes.count)
        for (index, var stroke) in drawing.strokes.enumerated() {
            let classified = recorded(stroke.id)
            let fate = classified?.fate ?? {
                let bounds = stroke.renderBounds
                return self.fate(ofStrokeFrom: Double(bounds.minY), to: Double(bounds.maxY))
            }()
            switch fate {
            case .kept:
                kept.insert(stroke.id)
                strokes.append(stroke)
            case .removed:
                removed.append(PaperPageRemoval.RemovedStroke(index: index, stroke: stroke))
            case .movedUp:
                let before = stroke.transform
                stroke.transform = classified?.move?.reversed(stroke, by: shift) ?? before.concatenating(shift)
                moved[stroke.id] = PaperStrokeMove(before: before, after: stroke.transform)
                strokes.append(stroke)
            }
        }
        return PaperPageRemoval(
            drawing: PKDrawing(strokes: strokes), page: page,
            pageCount: keepingPageCount ? pageCount : remainingPageCount,
            geometry: geometry, removed: removed, moved: moved, kept: kept
        )
    }

    /// A fate recorded by an earlier step, with the move that step made.
    struct Classified {
        let fate: Fate
        let move: PaperStrokeMove?
    }
}

/// A page deletion as applied to a drawing: the paper it leaves, and the record its undo uses to
/// put the page back. The undo is the deletion's inverse on the paper as it is then, not a
/// snapshot of the paper before it, so ink added since, whether or not the canvas's undo stack
/// knew of it, stays.
@available(iOS 27.0, macOS 27.0, *)
public struct PaperPageRemoval {
    struct RemovedStroke {
        /// The stroke's position in the drawing the page was removed from.
        let index: Int
        let stroke: PKStroke
    }

    /// The paper without the page.
    public let drawing: PKDrawing
    /// The removed page, counted from zero.
    public let page: Int
    /// The pages left.
    public let pageCount: Int
    let geometry: PaperGeometry
    let removed: [RemovedStroke]
    let moved: [UUID: PaperStrokeMove]
    let kept: Set<UUID>

    /// The identities of the removed strokes, in drawing order.
    public var removedStrokeIDs: [UUID] { removed.map(\.stroke.id) }

    /// Puts the page back into `drawing`, a paper of `pageCount` pages: strokes that moved up
    /// move down again, to their exact former transforms where nothing has moved them since; the
    /// removed strokes return at their former places in the drawing order; and strokes made since
    /// move down with the page holding their midpoint if it is the removed page's or a later one.
    ///
    /// The paper gains the page back. At `maximumPageCount` it can do so only by dropping a last
    /// page that holds no ink; if the last page holds ink, nil, as ink is never pushed off the
    /// paper.
    public func reinsertion(
        into drawing: PKDrawing, pageCount: Int, maximumPageCount: Int
    ) -> PaperPageReinsertion? {
        guard pageCount > 0, page <= pageCount else { return nil }
        let returning = pageCount + 1
        let restoredCount: Int
        if returning <= maximumPageCount {
            restoredCount = returning
        } else {
            guard pageCount == maximumPageCount,
                  !Self.holdsInk(drawing, onPage: pageCount - 1, of: pageCount, geometry: geometry) else {
                return nil
            }
            restoredCount = maximumPageCount
        }
        let shift = CGAffineTransform(translationX: 0, y: CGFloat(geometry.pageHeight))
        var strokes: [PKStroke] = []
        var moved: [UUID: PaperStrokeMove] = [:]
        var kept = Set<UUID>()
        strokes.reserveCapacity(drawing.strokes.count + removed.count)
        for var stroke in drawing.strokes {
            let move: Bool
            if let earlier = self.moved[stroke.id] {
                let before = stroke.transform
                stroke.transform = earlier.reversed(stroke, by: shift)
                moved[stroke.id] = PaperStrokeMove(before: before, after: stroke.transform)
                strokes.append(stroke)
                continue
            } else if self.kept.contains(stroke.id) {
                move = false
            } else {
                let bounds = stroke.renderBounds
                let midpoint = (Double(bounds.minY) + Double(bounds.maxY)) / 2
                move = midpoint.isFinite && geometry.page(holding: midpoint, pageCount: pageCount) >= page
                    && page < pageCount
            }
            if move {
                let before = stroke.transform
                stroke.transform = before.concatenating(shift)
                moved[stroke.id] = PaperStrokeMove(before: before, after: stroke.transform)
            } else {
                kept.insert(stroke.id)
            }
            strokes.append(stroke)
        }
        var present = Set(strokes.map(\.id))
        var restored = Set<UUID>()
        for entry in removed {
            guard present.insert(entry.stroke.id).inserted else { continue }
            strokes.insert(entry.stroke, at: min(entry.index, strokes.count))
            restored.insert(entry.stroke.id)
        }
        return PaperPageReinsertion(
            drawing: PKDrawing(strokes: strokes), page: page, pageCount: restoredCount,
            droppedBlankPage: restoredCount == pageCount, geometry: geometry,
            restored: restored, moved: moved, kept: kept
        )
    }

    /// Whether any stroke of `drawing` belongs to `page` of `pageCount` pages by its midpoint.
    static func holdsInk(_ drawing: PKDrawing, onPage page: Int, of pageCount: Int, geometry: PaperGeometry) -> Bool {
        drawing.strokes.contains { stroke in
            let bounds = stroke.renderBounds
            let midpoint = (Double(bounds.minY) + Double(bounds.maxY)) / 2
            return midpoint.isFinite && geometry.page(holding: midpoint, pageCount: pageCount) == page
        }
    }
}

/// A page put back by undoing its deletion, with the record that redoing the deletion uses.
@available(iOS 27.0, macOS 27.0, *)
public struct PaperPageReinsertion {
    /// The paper with the page back.
    public let drawing: PKDrawing
    /// The page put back, counted from zero.
    public let page: Int
    /// The pages the paper then has.
    public let pageCount: Int
    /// The page came back in place of a blank last page, at the page limit; deleting it again
    /// gives that page back.
    let droppedBlankPage: Bool
    let geometry: PaperGeometry
    let restored: Set<UUID>
    let moved: [UUID: PaperStrokeMove]
    let kept: Set<UUID>

    /// Deletes the page again from `drawing`, a paper of `pageCount` pages: the strokes the undo
    /// put back go, the strokes it moved down move up again, and strokes made since go with the
    /// page holding their midpoint, as a new deletion would take them. A blank last page the undo
    /// dropped to make room comes back. Nil unless the page is one of `pageCount` pages and
    /// another would remain.
    public func removal(from drawing: PKDrawing, pageCount: Int) -> PaperPageRemoval? {
        guard let deletion = PaperPageDeletion(page: page, pageCount: pageCount, geometry: geometry) else {
            return nil
        }
        return deletion.removal(from: drawing, keepingPageCount: droppedBlankPage) { id in
            if self.restored.contains(id) { return .init(fate: .removed, move: nil) }
            if let move = self.moved[id] { return .init(fate: .movedUp, move: move) }
            if self.kept.contains(id) { return .init(fate: .kept, move: nil) }
            return nil
        }
    }
}
