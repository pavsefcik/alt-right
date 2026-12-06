import AppKit
import SwiftUI

/// The Copy History face of the all-in-one panel: everything copied anywhere in
/// macOS, newest first, with filter, copy and clear.
struct CopyHistoryPanelView: View {
    @ObservedObject var model: CopyHistoryPanelModel
    let onShowPaths: () -> Void
    let onShowBookmarks: () -> Void

    @FocusState private var searchFocused: Bool

    @State private var lastClickID: CopyRow.ID?
    @State private var lastClickAt = Date.distantPast
    @State private var showCopied = false
    @State private var copyToastTask: DispatchWorkItem?

    var body: some View {
        VStack(spacing: 0) {
            header
            content
            footer
        }
        .overlay(alignment: .bottom) {
            if showCopied {
                CopyConfirmationToast()
                    .padding(.bottom, 52)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .onAppear {
            // The face is reset (data reloaded, filter cleared) by
            // `QuickPanelModel` right before it is put on screen; resetting
            // again here would read the history file a second time.
            DispatchQueue.main.async {
                searchFocused = true
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            SearchField(
                placeholder: L("Filter copies"),
                text: $model.query,
                focus: $searchFocused,
                onSubmit: copySelected
            )

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    @ViewBuilder
    private var content: some View {
        if model.entries.isEmpty {
            emptyState
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.entries) { entry in
                            CopyRowView(
                                row: entry,
                                selected: entry.id == model.selectedID,
                                onClick: { handleClick(entry) },
                                onCopy: { copy(entry) },
                                onDelete: { model.remove(entry) }
                            )
                            .id(entry.id)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: model.scrollRequest) { request in
                    guard let request else { return }
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(request.id, anchor: .center)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: model.isFiltering ? "magnifyingglass" : "doc.on.doc")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)

            Text(model.isFiltering ? L("No matches") : L("No copies yet"))
                .font(.headline)

            if !model.isFiltering {
                Text(L("Copy any text and it appears here."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button(L("Copy")) {
                copySelected()
            }
            .disabled(model.selected == nil)

            Button(L("Clear All")) {
                model.clearAll()
            }
            .disabled(model.entries.isEmpty)

            Spacer(minLength: 0)

            ModeNavButtons(
                previousTitle: L("Copied Paths"),
                nextTitle: L("Bookmarks"),
                onPrevious: onShowPaths,
                onNext: onShowBookmarks
            )
        }
        .buttonStyle(PanelButtonStyle())
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func handleClick(_ entry: CopyRow) {
        let now = Date()
        if lastClickID == entry.id,
           now.timeIntervalSince(lastClickAt) < 0.4 {
            lastClickID = nil
            lastClickAt = .distantPast
            model.select(entry)
            copy(entry)
            return
        }

        lastClickID = entry.id
        lastClickAt = now
        model.select(entry)
    }

    private func copySelected() {
        model.flushPendingFilter()
        guard let entry = model.selected else {
            NSSound.beep()
            return
        }
        copy(entry)
    }

    /// Copying leaves the panel open, like a clipboard manager: the user may
    /// want to copy another entry next. A short confirmation says it worked.
    private func copy(_ entry: CopyRow) {
        ClipboardWriter.write(entry.text)
        showCopiedConfirmation()
    }

    private func showCopiedConfirmation() {
        copyToastTask?.cancel()
        withAnimation(.easeOut(duration: 0.12)) {
            showCopied = true
        }

        let task = DispatchWorkItem {
            withAnimation(.easeIn(duration: 0.18)) {
                showCopied = false
            }
        }
        copyToastTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: task)
    }
}

/// One row of the copy history.
///
/// A separate view so that moving the selection — an arrow key — rebuilds the
/// two rows whose `selected` changed, not all 200. The comparison ignores the
/// action closures and looks at the row's identity, which is exactly what the
/// row's appearance depends on.
private struct CopyRowView: View, Equatable {
    let row: CopyRow
    let selected: Bool
    let onClick: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void

    // A copy whose whole text is one colour is still copied verbatim; the
    // swatch only decides how the row is drawn.
    private var color: ColorLiteral? { row.color }
    // Display only: the stored text, and what Copy puts back on the pasteboard,
    // is always `row.text`.
    private var preview: CopyPreview { row.preview }

    var body: some View {
        HStack(spacing: 10) {
            if let color {
                ColorSwatch(color: color)
            } else {
                IconTile(symbol: "doc.on.doc")
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(preview.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)

                if let detail = preview.detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                if let color {
                    Text(color.summary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    Text(row.dateText)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    Text(row.characterText)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowHighlight(selected: selected)
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 0).onEnded { value in
                guard abs(value.translation.width) < 3,
                      abs(value.translation.height) < 3 else {
                    return
                }
                onClick()
            }
        )
        .contextMenu {
            Button(L("Copy")) { onCopy() }

            // A copy that happens to be a path can become a bookmark, exactly
            // like one picked from the path history. The headline is what
            // decides: a multi-line list of paths offers its first line, and
            // the whole text is preferred when it is one path itself.
            if let headline = Bookmark.normalizedPath(preview.title) {
                Button(L("Add Bookmark…")) {
                    BookmarkCoordinator.shared.presentNewBookmark(
                        initialPath: Bookmark.normalizedPath(row.text) ?? headline
                    )
                }
            }

            Divider()
            Button(L("Delete"), role: .destructive) { onDelete() }
        }
    }

    static func == (first: CopyRowView, second: CopyRowView) -> Bool {
        first.row === second.row && first.selected == second.selected
    }
}
