import SwiftUI

/// The files of a job, in job order until the user sorts them by a column.
struct JobTable: View {
    /// In job order, so a row's ID is its index.
    let rows: [JobRow]
    /// The title of the column that shows each file's progress, digest or problem.
    let resultTitle: String
    @Binding var selection: Set<Int>
    @Binding var sortOrder: [KeyPathComparator<JobRow>]

    @State private var nameOrder = NameOrder()

    var body: some View {
        Table(sortedRows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { row in
                JobRow.NameCell(row: row)
            }
            TableColumn(resultTitle, value: \.statusRank) { row in
                JobRow.ResultCell(row: row)
            }
        }
        .alternatingRowBackgrounds()
        .scrollIndicatorsFlash(trigger: rows.isEmpty)
        .contextMenu(forSelectionType: Int.self) { ids in
            JobRow.menu(for: ids.sorted().map { rows[$0] })
        }
    }

    /// Sorts by the column clicked last, with ties in job order. The sort order's own comparators
    /// would be too slow to run on every update of a job with thousands of files.
    private var sortedRows: [JobRow] {
        guard let comparator = sortOrder.first else {
            return rows
        }
        let ascending =
            if comparator.keyPath == \JobRow.name {
                nameOrder.indices(of: rows)
            } else {
                rows.indices.sorted { (rows[$0].statusRank, $0) < (rows[$1].statusRank, $1) }
            }
        let indices = comparator.order == .forward ? ascending : ascending.reversed()
        return indices.map { rows[$0] }
    }
}

/// The row indices in name order, worked out once per job: comparing names as Finder does is slow,
/// and they don't change while the job runs. Each job gets a new table, and its rows only ever go
/// from none to all.
@MainActor
private final class NameOrder {
    private var indices: [Int] = []

    func indices(of rows: [JobRow]) -> [Int] {
        guard indices.count != rows.count else {
            return indices
        }
        indices = rows.indices.sorted { a, b in
            let order = rows[a].name.localizedStandardCompare(rows[b].name)
            return order == .orderedSame ? a < b : order == .orderedAscending
        }
        return indices
    }
}
