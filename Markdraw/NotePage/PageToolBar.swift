import SwiftUI

/// The tools at the bottom of a page.
///
/// The system's tool picker comes up in the same place. The bar makes room for it, and leaves the pens and the eraser to it.
struct PageToolBar: View {
    /// What the bar covers at the bottom of the page, including the space around it.
    static let occupiedHeight: CGFloat = 88
    private static let floatingToolPickerHeight: CGFloat = 116
    /// What all of the buttons need in their usual size, with some space next to them.
    private static let fullWidth: CGFloat = 440

    @ObservedObject var controller: PageController
    @ObservedObject var tools: PageToolbox
    private let isCompact: Bool

    /// The buttons have the same size in the same window, however many there are. `ViewThatFits` would make them larger while
    /// the tool picker is open, and leaves the bar outside a narrow window in the middle of that.
    init(controller: PageController, pageWidth: CGFloat) {
        self.controller = controller
        tools = controller.tools
        isCompact = pageWidth < Self.fullWidth
    }

    var body: some View {
        bar
            .padding(.bottom, 16 + toolPickerHeight)
            .animation(.snappy, value: toolPickerHeight)
    }

    private var buttonWidth: CGFloat {
        isCompact ? 36 : 44
    }

    private var toolPickerHeight: CGFloat {
        tools.isToolPickerVisible ? tools.dockedToolPickerHeight ?? Self.floatingToolPickerHeight : 0
    }

    private var bar: some View {
        HStack(spacing: isCompact ? 0 : 6) {
            ForEach(tools.isToolPickerVisible ? [.text] : PageTool.allCases) { tool in
                PageToolButton(
                    title: tool.label,
                    systemImage: tool.systemImage,
                    width: buttonWidth,
                    isOn: tools.selectedTool == tool
                ) {
                    tools.select(tool)
                }
                .accessibilityIdentifier("tool.\(tool.rawValue)")
            }

            Divider()
                .frame(height: 26)

            PageToolButton(
                title: "More tools",
                systemImage: "paintpalette",
                width: buttonWidth,
                isOn: tools.isToolPickerVisible
            ) {
                tools.setToolPickerVisible(!tools.isToolPickerVisible)
            }
            .accessibilityHint("Shows or hides all pens, colors and the ruler.")
            .accessibilityIdentifier("tool.more")

            PageToolButton(
                title: "Draw with any input",
                systemImage: "hand.draw",
                width: buttonWidth,
                isOn: tools.allowsFingerDrawing
            ) {
                tools.setAllowsFingerDrawing(!tools.allowsFingerDrawing)
            }
            .accessibilityHint(
                tools.allowsFingerDrawing
                    ? "Finger, mouse, trackpad, and Apple Pencil can draw."
                    : "Only Apple Pencil can draw."
            )
            .accessibilityIdentifier("tool.any-input")

            Divider()
                .frame(height: 26)

            // The tool picker only has these while it floats and isn't minimized.
            PageToolButton(title: "Undo", systemImage: "arrow.uturn.backward", width: buttonWidth) {
                controller.undo()
            }
            .disabled(!controller.canUndo)
            .accessibilityIdentifier("page.undo")

            PageToolButton(title: "Redo", systemImage: "arrow.uturn.forward", width: buttonWidth) {
                controller.redo()
            }
            .disabled(!controller.canRedo)
            .accessibilityIdentifier("page.redo")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .modifier(FloatingBackground())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Page tools")
    }
}

struct PageToolButton: View {
    let title: String
    let systemImage: String
    let width: CGFloat
    var isOn = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.system(size: 19))
                .frame(width: width, height: 44)
                .foregroundStyle(foreground)
                .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12))
                .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .help(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var foreground: AnyShapeStyle {
        if isOn {
            return AnyShapeStyle(.white)
        }
        return isEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary)
    }
}

/// What is behind controls that float above a page.
struct FloatingBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: 20))
        } else {
            content
                .background(.regularMaterial, in: .rect(cornerRadius: 20))
                .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        }
    }
}
