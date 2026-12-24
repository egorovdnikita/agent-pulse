import AgentPulseCore
import SwiftUI

/// Компактный режим: маскот и облачко-реплика рядом. Облачко — со стороны, противоположной краю экрана.
struct PillView: View {
    let model: PulseModel
    let app: AppDelegate

    static let mirrorSlot = MirrorView.maxSize.height + 12

    /// Облачко заходит на поле холста маскота: хвостик в 8 pt от тела, а не у края холста.
    static func bubbleOverlap(diameter: Double) -> Double {
        max(0, (MascotView.boxSize(diameter) - diameter) / 2 - 8)
    }

    static func rowHeight(diameter: Double) -> Double {
        max(MascotView.boxSize(diameter), 64)
    }

    /// Над рядом (под ним, если маскот сверху) — место под зеркало Figma. Пустое место пропускает клики.
    static func size(diameter: Double) -> CGSize {
        let box = MascotView.boxSize(diameter)
        return CGSize(
            width: BubbleView.maxWidth + box - bubbleOverlap(diameter: diameter),
            height: rowHeight(diameter: diameter) + mirrorSlot
        )
    }

    var body: some View {
        let diameter = model.config.display.mascotSize
        let anchor = model.config.display.anchor
        let size = Self.size(diameter: diameter)
        VStack(spacing: 0) {
            if anchor.isTop {
                row(diameter, anchorRight: anchor.isRight)
                mirrorSlot(anchor)
            } else {
                mirrorSlot(anchor)
                row(diameter, anchorRight: anchor.isRight)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func row(_ diameter: Double, anchorRight: Bool) -> some View {
        HStack(spacing: -Self.bubbleOverlap(diameter: diameter)) {
            if anchorRight {
                bubbleSlot(tailOnRight: true)
                mascot(diameter)
            } else {
                mascot(diameter)
                bubbleSlot(tailOnRight: false)
            }
        }
        .frame(height: Self.rowHeight(diameter: diameter))
    }

    private func mirrorSlot(_ anchor: PulseConfig.Display.Anchor) -> some View {
        ZStack(alignment: Alignment(horizontal: anchor.isRight ? .trailing : .leading, vertical: anchor.isTop ? .top : .bottom)) {
            if model.showMirror, let frame = model.mirror {
                MirrorView(frame: frame)
                    .id(frame.id)
                    .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: anchor.isTop ? .top : .bottom)))
            }
        }
        .padding(.horizontal, BoxTokens.Spacing.v8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: anchor.isRight ? .trailing : .leading, vertical: anchor.isTop ? .top : .bottom))
        .frame(height: Self.mirrorSlot)
        .animation(.easeInOut(duration: 0.25), value: model.showMirror)
        .animation(.easeInOut(duration: 0.2), value: model.mirror?.id)
    }

    private func mascot(_ diameter: Double) -> some View {
        MascotControl(animator: model.animator, console: model.console, diameter: diameter,
                      paused: !model.overlayVisible || model.overlayOccluded, lowFrameRate: model.state == .sleep,
                      tap: model.tapMascot, drag: { app.panel?.dragChanged() }, endDrag: { app.panel?.dragEnded() })
    }

    private func bubbleSlot(tailOnRight: Bool) -> some View {
        let reduceMotion = model.animator.reduceMotion
        let insertion: AnyTransition = reduceMotion
            ? .opacity
            : .scale(scale: 0.6, anchor: tailOnRight ? .trailing : .leading).combined(with: .opacity)
        return ZStack(alignment: tailOnRight ? .trailing : .leading) {
            if let message = model.visibleMessage {
                BubbleView(message: message, tailOnRight: tailOnRight)
                    .id(model.bubbleKey)
                    .transition(.asymmetric(insertion: insertion, removal: .opacity.animation(.easeOut(duration: 0.2))))
                    .onTapGesture { model.tapBubble() }
            }
        }
        .frame(width: BubbleView.maxWidth, alignment: tailOnRight ? .trailing : .leading)
        .zIndex(1) // В пересечении с полем маскота клик принадлежит облачку.
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.18), value: model.bubbleKey)
    }
}

/// Бейдж и тело имеют один центр и общий обработчик клика и перетаскивания.
struct MascotControl: View {
    static func clickArea(center: CGPoint, diameter: Double) -> CGRect {
        let box = MascotView.boxSize(diameter)
        let top = min(box / 2, diameter / 2 + 16)
        return CGRect(x: center.x - box / 2, y: center.y - box / 2,
                      width: box, height: box / 2 + top)
    }

    let animator: MascotAnimator
    let console: ConsoleModel
    let diameter: Double
    let paused: Bool
    let lowFrameRate: Bool
    let tap: () -> Void
    let drag: () -> Void
    let endDrag: () -> Void
    private let tapTrigger = State(initialValue: false)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MascotView(animator: animator, diameter: diameter, paused: paused, lowFrameRate: lowFrameRate)
            .keyframeAnimator(initialValue: 1.0, trigger: tapTrigger.wrappedValue) { mascot, scale in
                mascot.scaleEffect(scale)
            } keyframes: { _ in
                LinearKeyframe(MascotTuning.tapScale, duration: MascotTuning.tapCompress, timingCurve: .easeOut)
                LinearKeyframe(1.0, duration: MascotTuning.tapRelease, timingCurve: .easeInOut)
            }
            .overlay {
                if console.showsBadge {
                    MascotBadge(model: console).offset(y: MascotBadge.offset(diameter))
                }
            }
            .background(alignment: .bottom) {
                // Полностью прозрачные пиксели окна macOS пропускают клик в соседнее приложение.
                Color.black.opacity(1.0 / 255)
                    .frame(height: Self.clickArea(center: .zero, diameter: diameter).height)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if !reduceMotion && !animator.reduceMotion { tapTrigger.wrappedValue.toggle() }
                tap()
            }
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { _ in drag() }
                .onEnded { _ in endDrag() })
    }
}
