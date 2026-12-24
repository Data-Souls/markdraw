/// The page's measurements, in points at 100 %.
///
/// They never follow the window or the system's text size: ink is only in the right place for as long as the text is laid
/// out the same way. Zooming is there instead.
enum PageMetrics {
    static let width = 820.0
    static let titleTop = 48.0
    static let titleHeight = 48.0
    /// The top edge of the first line of text. The title is above it.
    static let textTop = 112.0
    /// The left edge of the text.
    static let textLeft = 64.0
    static let textWidth = 620.0
    /// The space to the left of the text for markers that hang there, such as a heading's.
    static let gutter = 56.0
    static let textSize = 17.0
    /// The height of a line of plain text and of a blank line.
    static let lineHeight = 26.0
    /// The blank space that is always left below the content.
    static let room = 520.0
    /// How close to the edges a drawing from somewhere else is placed.
    static let inkMargin = 24.0
}
