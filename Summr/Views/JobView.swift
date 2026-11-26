import SummrCore
import SwiftUI

/// The latest job: a summary header above one row per file.
/// Accepts dropped files at any time.
struct JobView: View {
    @Bindable var model: AppModel
    @State private var isDropTargeted = false
    /// Kept across jobs, so a column the user sorted by stays sorted.
    @State private var sortOrder: [KeyPathComparator<JobRow>] = []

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
            let rows = items.indices.map { index in
                JobRow(index: index, item: items[index], status: state.statuses[index], isRunning: isRunning)
            }
            table(summary, rows: rows, resultTitle: "Result")
        case .par2(let par2File, let state):
            let items = state.preparation?.items ?? []
            let summary = Summary.par2(
                state, par2File: par2File, phase: model.phase, remainingTime: model.remainingTime)
            let rows = items.indices.map { index in
                JobRow(index: index, item: items[index], status: state.statuses[index], isRunning: isRunning)
            }
            table(summary, rows: rows, resultTitle: "Result")
        case .create(_, let state):
            let files = state.preparation ?? []
            VStack(spacing: 0) {
                let summary = Summary.create(state, phase: model.phase, remainingTime: model.remainingTime)
                let rows = files.indices.map { index in
                    JobRow(index: index, file: files[index], status: state.statuses[index], isRunning: isRunning)
                }
                table(summary, rows: rows, resultTitle: "Hash")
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

    private func table(_ summary: Summary, rows: [JobRow], resultTitle: String) -> some View {
        VStack(spacing: 0) {
            SummaryHeader(summary: summary, stop: model.stop)
            Divider()
            JobTable(
                rows: rows, resultTitle: resultTitle, selection: $model.selectedRows,
                sortOrder: $sortOrder
            )
            .id(model.generation)
        }
    }
}
