import SwiftUI

/// A rise or fall as an arrow and a percentage, in green or red. Nothing when there's no comparison.
struct ChangeText: View {
    let change: Double?
    /// Whether a rise is good news, so it shows green. A bounce rate going up is not.
    var risingIsGood = true

    var body: some View {
        if let change {
            let flat = abs(change) < 0.005
            HStack(spacing: 2) {
                if !flat { Image(systemName: change > 0 ? "arrow.up" : "arrow.down").imageScale(.small) }
                Text(flat ? "Same" : NumberText.percent(change))
            }
            .foregroundStyle(flat ? AnyShapeStyle(.secondary) : AnyShapeStyle((change > 0) == risingIsGood ? Palette.up : Palette.down))
            .monospacedDigit()
        }
    }
}
