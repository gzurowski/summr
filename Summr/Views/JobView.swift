import SummrCore
import SwiftUI

/// The latest job: a summary header above one row per file.
/// Accepts dropped files at any time.
struct JobView: View {
    @Bindable var model: AppModel
    @State private var isDropTargeted = false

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
            rows(Summary.verify(state, phase: model.phase, remainingTime: model.remainingTime), count: items.count) { index in
                JobRow(item: items[index], status: state.statuses[index], isRunning: isRunning)
            }
        case .create(_, let state):
            let files = state.preparation ?? []
            VStack(spacing: 0) {
                let summary = Summary.create(state, phase: model.phase, remainingTime: model.remainingTime)
                rows(summary, count: files.count) { index in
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

    private func rows(_ summary: Summary, count: Int, row: @escaping (Int) -> JobRow) -> some View {
        VStack(spacing: 0) {
            SummaryHeader(summary: summary, stop: model.stop)
            Divider()
            List(0..<count, id: \.self, selection: $model.selectedRows, rowContent: row)
                .listStyle(.plain)
                .alternatingRowBackgrounds()
                .contextMenu(forSelectionType: Int.self) { indices in
                    JobRow.menu(for: indices.sorted().map(row))
                }
        }
    }
}
