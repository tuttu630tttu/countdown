import Foundation

/// How the label and the remaining time share a timer window's height (`timer.labelRatio`).
public enum LabelLayout {
    /// Height of the label row: `ratio` of `available`, never below `minimum` (the usual small label), and leaving
    /// at least `timeMinimum` for the time. Ratio 0 gives `minimum`, the look from before the setting.
    public static func labelHeight(available: Double, ratio: Double, minimum: Double, timeMinimum: Double) -> Double {
        let wanted = max(minimum, available * ratio)
        return max(minimum, min(wanted, available - timeMinimum))
    }

    /// The label's font grows with its row, from `baseSize` at the `minimum` height.
    public static func fontSize(baseSize: Double, height: Double, minimum: Double) -> Double {
        guard minimum > 0 else { return baseSize }
        return baseSize * max(1, height / minimum)
    }

    /// For `LongLabelStyle.shrink`: the font size at which text measuring `textWidth` at `size` fits `available`,
    /// never larger than `size` nor smaller than `smallest` (past that the end is cut with "…").
    public static func fittingFontSize(size: Double, textWidth: Double, available: Double, smallest: Double) -> Double {
        guard textWidth > available, textWidth > 0 else { return size }
        return max(min(smallest, size), (size * available / textWidth).rounded(.down))
    }
}
