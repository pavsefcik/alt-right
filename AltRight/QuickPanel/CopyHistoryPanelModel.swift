import Combine
import Foundation

/// State for the Copy History face of the all-in-one panel. The same
/// filter/selection/scroll behaviour as the path history, over copied text
/// instead of copied paths.
@MainActor
final class CopyHistoryPanelModel: ObservableObject {
    @Published var query = "" {
        didSet { queryDidChange() }
    }

    @Published private(set) var entries: [CopyRow] = []
    @Published private(set) var selectedID: String?

    /// Requests that the list scroll a row into the middle. Only deliberate
    /// moves (arrow keys) post one: a mouse click selects the row but leaves
    /// it where it is, so the row does not slide away between the two clicks
    /// of a double click. The generation makes repeated requests for the same
    /// row observable.
    struct ScrollRequest: Equatable {
        let id: String
        let generation: Int
    }

    @Published private(set) var scrollRequest: ScrollRequest?
    private var scrollGeneration = 0

    let store: CopyHistoryStore
    private var observer: AnyCancellable?

    /// One filter pass per burst of typing instead of one per keystroke. The
    /// delay is below the threshold where the list feels like it lags behind.
    private var pendingFilter: DispatchWorkItem?
    private static let filterDelay: TimeInterval = 0.1

    /// Background fold, a slice at a time — see `warmSearchText()`.
    private var warmIndex = 0
    private var warmScheduled = false

    init(store: CopyHistoryStore) {
        self.store = store

        observer = store.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // A new copy changes the data, so any debounced filter is stale.
                self.refresh()
                self.warmSearchText()
            }
        }
    }

    var selected: CopyRow? {
        guard let selectedID else { return nil }
        return entries.first { $0.id == selectedID }
    }

    var isFiltering: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func reset() {
        store.load()
        query = ""
        warmIndex = 0
        warmScheduled = false
        pendingFilter?.cancel()
        pendingFilter = nil
        refresh()
        warmSearchText()
    }

    func refresh() {
        pendingFilter?.cancel()
        pendingFilter = nil

        let needle = CopyRow.foldToBytes(query.trimmingCharacters(in: .whitespacesAndNewlines))
        if needle.isEmpty {
            entries = store.rows
        } else {
            entries = store.rows.filter { $0.searchBytes.range(of: needle) != nil }
        }

        if let selectedID, entries.contains(where: { $0.id == selectedID }) {
            return
        }
        selectedID = entries.first?.id
    }

    /// A keystroke only schedules the work: the fold of the needle is instant,
    /// but the scan over every stored copy is not, and typing a word does not
    /// need one scan per letter. Clearing the field is immediate — that is the
    /// "show me everything again" gesture, and it has to feel instant.
    private func queryDidChange() {
        pendingFilter?.cancel()
        pendingFilter = nil

        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            refresh()
            return
        }

        let work = DispatchWorkItem { [weak self] in
            self?.refresh()
        }
        pendingFilter = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.filterDelay, execute: work)
    }

    /// Folds the search text of every row, a slice at a time, so the first
    /// keystroke in the filter field does not have to fold the whole history in
    /// one go. The budget is characters, not rows: one row can hold 20 000 of
    /// them, and one 64 000-character slice is roughly a millisecond.
    private func warmSearchText() {
        guard !warmScheduled else { return }
        warmScheduled = true

        let rows = store.rows
        if warmIndex > rows.count { warmIndex = 0 }
        pumpWarmup()
    }

    private func pumpWarmup() {
        let rows = store.rows
        var budget = 64_000

        while warmIndex < rows.count, budget > 0 {
            let row = rows[warmIndex]
            if !row.isSearchTextReady {
                _ = row.searchBytes
                budget -= row.characterCount
            }
            warmIndex += 1
        }

        guard warmIndex < rows.count else {
            warmScheduled = false
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in
            self?.pumpWarmup()
        }
    }

    /// Runs a filter that is still waiting on the debounce. Anything that acts
    /// on the selection — Return, the arrow keys — calls this first, so a fast
    /// Return never copies a row the user has already filtered out of view.
    func flushPendingFilter() {
        guard pendingFilter != nil else { return }
        refresh()
    }

    func moveSelection(_ delta: Int) {
        flushPendingFilter()
        guard !entries.isEmpty else { return }
        let current = entries.firstIndex { $0.id == selectedID } ?? 0
        let next = min(max(current + delta, 0), entries.count - 1)
        selectedID = entries[next].id
        requestScroll(to: selectedID)
    }

    func select(_ entry: CopyRow) {
        // Click selection: no scroll request, the row must stay in place.
        selectedID = entry.id
    }

    private func requestScroll(to id: String?) {
        guard let id else { return }
        scrollGeneration += 1
        scrollRequest = ScrollRequest(id: id, generation: scrollGeneration)
    }

    func remove(_ entry: CopyRow) {
        store.remove(texts: [entry.text])
        refresh()
    }

    func clearAll() {
        store.clear()
        refresh()
    }
}
