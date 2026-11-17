import SummrCore
import SwiftUI

/// The latest job: a summary header above one row per file.
struct JobView: View {
    let model: AppModel

    var body: some View {
        content
            .navigationTitle(model.title)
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
            Text("Open a .md5 file to verify it, or drop files on the Dock icon to hash them")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .verify(_, let state):
            let items = state.preparation?.items ?? []
            rows(Summary.verify(state, phase: model.phase), count: items.count) { index in
                JobRow(item: items[index], status: state.statuses[index], isRunning: isRunning)
            }
        case .create(let state):
            let files = state.preparation ?? []
            rows(Summary.create(state, phase: model.phase), count: files.count) { index in
                JobRow(file: files[index], status: state.statuses[index], isRunning: isRunning)
            }
        }
    }

    private func rows<Row: View>(
        _ summary: Summary, count: Int, @ViewBuilder row: @escaping (Int) -> Row
    ) -> some View {
        VStack(spacing: 0) {
            SummaryHeader(summary: summary, stop: model.stop)
            Divider()
            List(0..<count, id: \.self, rowContent: row)
        }
    }
}
