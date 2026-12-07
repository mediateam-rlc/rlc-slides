import PresenterCore
import SwiftUI

/// RLC: ProPresenter-style thumbnail size slider. Right = bigger slides
/// (fewer per row); it drives MxU's "Slides Across" setting.
struct SlideSizeSlider: View {
    @Binding var slidesAcross: Int

    private var lower: Int { SlidesAcross.range.lowerBound }
    private var upper: Int { SlidesAcross.range.upperBound }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "square.grid.3x3")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Slider(
                value: Binding(
                    get: { Double(upper + lower - SlidesAcross.clamped(slidesAcross)) },
                    set: { raw in
                        let next = SlidesAcross.clamped(upper + lower - Int(raw.rounded()))
                        if next != slidesAcross { slidesAcross = next }
                    }
                ),
                in: Double(lower) ... Double(upper),
                step: 1
            )
            .controlSize(.mini)
            .frame(width: 110)
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .help("Slide size — drag right for bigger slides")
    }
}
