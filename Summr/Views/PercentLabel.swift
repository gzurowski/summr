import SwiftUI

/// The percentage shown next to a progress bar.
struct PercentLabel: View {
    let fraction: Double

    var body: some View {
        Text(fraction, format: .progressPercent)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .frame(width: 40, alignment: .trailing)
            // The bar next to it already announces its value.
            .accessibilityHidden(true)
    }
}

extension FormatStyle where Self == FloatingPointFormatStyle<Double>.Percent {
    /// Whole percent, rounded down so unfinished work never shows as 100 %.
    static var progressPercent: Self {
        .percent.precision(.fractionLength(0)).rounded(rule: .down)
    }
}
