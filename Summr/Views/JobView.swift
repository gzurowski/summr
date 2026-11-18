import SummrCore
import SwiftUI

/// The latest job: a summary header above one row per file.
/// Accepts dropped files at any time.
struct JobView: View {
    @Bindable var model: AppModel
    @State private var isDropTargeted = false
    @State private var isScrollingToProgress = false

    var body: some View {
        content
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(.tint, lineWidth: 3)
                        .padding(4)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                model.handle(urls)
                return true
            } isTargeted: {
                isDropTargeted = $0
            }
            .fileImporter(
                isPresented: $model.isChoosingFiles, allowedContentTypes: [.data, .folder],
                allowsMultipleSelection: true
            ) { result in
                guard case .success(let urls) = result else {
                    return
                }
                model.handle(urls)
            }
            .navigationTitle(model.title)
            .toolbar {
                ToolbarItem {
                    AlgorithmPicker(model: model)
                }
            }
            .confirmationDialog(
                "Stop the current job and start a new one?",
                isPresented: Binding(
                    get: { model.pendingURLs != nil },
                    set: { if !$0 { model.pendingURLs = nil } })
            ) {
                Button("Stop and Start New", role: .destructive, action: model.replaceRunningJob)
            }
    }

    @ViewBuilder
    private var content: some View {
        let isRunning = model.phase == .running
        switch model.job {
        case nil:
            DropZoneView(algorithm: model.algorithm, isTargeted: isDropTargeted) {
                model.isChoosingFiles = true
            }
        case .verify(_, let state):
            let items = state.preparation?.items ?? []
            let summary = Summary.verify(state, phase: model.phase, remainingTime: model.remainingTime)
            rows(summary, count: items.count, lastStarted: state.lastStartedIndex) { index in
                JobRow(item: items[index], status: state.statuses[index], isRunning: isRunning)
            }
        case .create(_, let state):
            let files = state.preparation ?? []
            VStack(spacing: 0) {
                let summary = Summary.create(state, phase: model.phase, remainingTime: model.remainingTime)
                rows(summary, count: files.count, lastStarted: state.lastStartedIndex) { index in
                    JobRow(file: files[index], status: state.statuses[index], isRunning: isRunning)
                }
                .copyable(model.selectedChecksumLines.map { [$0] } ?? [])
                Divider()
                HStack {
                    Spacer()
                    Button("Save .\(model.algorithm.fileExtension)…") {
                        Task { await model.save() }
                    }
                    .disabled(!model.canSave)
                }
                .padding()
            }
        }
    }

    private func rows(
        _ summary: Summary, count: Int, lastStarted: Int?, row: @escaping (Int) -> JobRow
    ) -> some View {
        VStack(spacing: 0) {
            SummaryHeader(summary: summary, stop: model.stop)
            Divider()
            ScrollViewReader { proxy in
                List(0..<count, id: \.self, selection: $model.selectedRows, rowContent: row)
                    .listStyle(.plain)
                    .alternatingRowBackgrounds()
                    .contextMenu(forSelectionType: Int.self) { indices in
                        JobRow.menu(for: indices.sorted().map(row))
                    }
                    // The list's scroll phase stays idle on macOS, so the user scrolling is told by the
                    // offset moving without following having asked for it.
                    .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { old, new in
                        // Shrinking content, as when the next job starts, or resizing the window can move
                        // the offset by itself.
                        guard new.contentOffset.y != old.contentOffset.y,
                            new.contentSize.height >= old.contentSize.height,
                            new.containerSize == old.containerSize
                        else {
                            return
                        }
                        // Following only ever scrolls down.
                        if isScrollingToProgress, new.contentOffset.y > old.contentOffset.y {
                            isScrollingToProgress = false
                            return
                        }
                        model.followsProgress = false
                    }
                    // Keeps the furthest started row at the bottom, below the rows that just finished.
                    .onChange(of: lastStarted, initial: true) { _, index in
                        // Selected rows stay put, to be copied or shown in Finder.
                        guard model.followsProgress, model.selectedRows.isEmpty, let index else {
                            return
                        }
                        isScrollingToProgress = true
                        proxy.scrollTo(index, anchor: .bottom)
                    }
            }
        }
    }
}
