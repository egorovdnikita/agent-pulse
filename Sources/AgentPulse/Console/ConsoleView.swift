import AgentPulseCore
import AppKit
import SwiftUI

private extension ConsoleModuleID {
    /// Значок модуля в капсуле.
    var icon: String {
        switch self {
        case .limits: "tuning-2"
        case .prompter, .dictation: "document-text"
        case .translate: "chat-round-dots"
        case .shelf: "folder-with-files"
        }
    }
}

/// Значок и недельный процент без отдельной точки статуса.
private struct LimitSide: View {
    @Environment(\.promoGaugeReveal) private var reveal
    let ring: CapsuleRing

    var body: some View {
        let p = ring.service == reveal?.service ? (reveal?.progress ?? 1) : 1
        let figure = ring.fraction.map { "\(Int(($0 * 100 * p).rounded()))%" } ?? "—"
        HStack(spacing: ConsoleLook.sideGap) {
            ServiceMark(service: ring.service, size: ConsoleLook.mark)
            ZStack(alignment: .trailing) {
                Text(ring.figure).hidden().accessibilityHidden(true)
                Text(figure)
                    .opacity(min(1, p * 4))
                    .offset(y: 3 * (1 - p))
            }
                .font(ConsoleStyle.font(BoxTokens.FontSize.v14, .medium))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
        }
        .opacity(ring.stale ? 0.45 : 1)
    }
}

/// Стекло компонуется с маскотом внутри одного окна, включая движение и смену облика.
struct MascotBadge: View {
    let model: ConsoleModel

    static let height: CGFloat = 28
    static let logoSize: CGFloat = 15
    static let inset = (height - logoSize) / 2

    // Сохраняем верхний край на 6 pt выше нижней точки тела. Высота растёт вниз.
    static func offset(_ diameter: CGFloat) -> CGFloat { diameter / 2 - 6 + height / 2 }

    func contains(_ point: CGPoint, center: CGPoint, diameter: CGFloat) -> Bool {
        abs(point.x - center.x) <= model.badgeWidth / 2 &&
        abs(point.y - center.y + Self.offset(diameter)) <= Self.height / 2 && model.showsBadge
    }

    var body: some View {
        HStack(spacing: 4) {
            if let ring = model.weeklyRing {
                ServiceMark(service: .codex, size: Self.logoSize)
                Text(ring.figure).font(ConsoleStyle.font(14, .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.94).frame(maxWidth: .infinity)
                    .opacity(ring.stale ? 0.7 : 1)
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.38), radius: 1, y: 1)
        .padding(.horizontal, Self.inset)
        .frame(width: model.badgeWidth, height: Self.height)
        .background {
            if #available(macOS 26, *) {
                Capsule().fill(.black.opacity(0.18))
                    .glassEffect(.clear.tint(.black.opacity(0.24)), in: Capsule())
            } else {
                Capsule().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
            }
        }
        .overlay(Capsule().strokeBorder(.white.opacity(0.36), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
        .contentShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.weeklyRing.map { "Недельный лимит Codex, осталось " + $0.figure } ?? "Codex")
        .promoTarget("capsule")
    }
}

private struct DictationWave: View {
    let levels: [Float]
    let listening: Bool

    var body: some View {
        HStack(spacing: DictationLook.barGap) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule()
                    .fill(.white.opacity(listening ? 0.9 : 0.4))
                    .frame(width: DictationLook.barWidth, height: max(DictationLook.barWidth, DictationLook.height * Double(levels[index])))
            }
        }
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityHidden(true)
    }
}

private struct CapsuleBody: View {
    let model: ConsoleModel

    var body: some View {
        let accent = model.dropTargeted ? ConsoleStyle.dropAccent : model.alert.map { Color(hex: $0.color) }
        HStack(spacing: ConsoleLook.labelGap) {
            if model.showsDot {
                Image(nsImage: SolarIcons.image("tuning-2") ?? NSImage())
                    .resizable()
                    .frame(width: 14, height: 14)
                    .foregroundStyle(.white)
                    .opacity(ConsoleStyle.iconOpacity)
            } else if model.capsule?.wave == true {
                DictationWave(levels: model.dictationLevels, listening: model.dictation.phase == .recording)
            } else if let capsule = model.capsule {
                if !capsule.rings.isEmpty {
                    HStack(spacing: ConsoleLook.ringGap) {
                        ForEach(model.visibleRings) { LimitSide(ring: $0) }
                    }
                } else if let image = model.leaderImage {
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: ConsoleLook.ring, height: ConsoleLook.ring)
                        .clipShape(RoundedRectangle(cornerRadius: BoxTokens.Radius.v6, style: .continuous))
                } else if let icon = capsule.icon {
                    Image(nsImage: SolarIcons.image(icon) ?? NSImage()).resizable()
                        .frame(width: 16, height: 16).foregroundStyle(.white)
                }
                if let text = model.capsuleText {
                    HStack(spacing: BoxTokens.Spacing.v4) {
                        Text(text)
                            .font(Font(ConsoleLook.labelFont))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if let tail = capsule.tail {
                            Text(tail)
                                .font(Font(ConsoleLook.labelFont))
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
                }
                if !model.indicators.isEmpty {
                    // Значки, а не цветные точки: точка рядом с числом уже значит зону лимита.
                    HStack(spacing: BoxTokens.Spacing.v6) {
                        ForEach(model.indicators, id: \.self) { module in
                            Image(nsImage: SolarIcons.image(module.icon) ?? NSImage())
                                .resizable()
                                .frame(width: ConsoleLook.indicator, height: ConsoleLook.indicator)
                                .foregroundStyle(.white)
                                .opacity(ConsoleStyle.iconOpacity)
                                .accessibilityLabel(model.moduleTitle(module))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, model.showsDot ? 0 : ConsoleLook.padding)
        .frame(width: model.capsuleWidth, height: model.capsuleHeight)
        .background(ConsoleStyle.surface)
        .clipShape(Capsule())
        // Края нет, как у меню: форму отделяет тень. Обводка — только сигнал.
        .overlay { if let accent { Capsule().strokeBorder(accent, lineWidth: 1.5) } }
        .contentShape(Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.capsule?.label ?? "Пульт")
        .onTapGesture { model.toggle() }
        .contextMenu {
            if model.dictationEnabled {
                Button("Повторить последнюю диктовку · ⌃⌥V") { model.onReplayDictation?() }.disabled(!model.canReplayDictation)
                if model.canReplayDictation { Button("Забыть последнюю диктовку") { model.onForgetRecentDictation?() } }
            }
        }
        .promoTarget("capsule")
    }
}

private struct ExpandedBody: View {
    let model: ConsoleModel

    var body: some View {
        ShelfTab(model: model)
            .frame(width: model.libraryWidth, height: model.libraryHeight)
            .allowsHitTesting(model.expanded && model.contentShown)
    }
}

/// Для `--console-sheet`.
struct CapsulePreview: View {
    let model: ConsoleModel

    var body: some View { MascotBadge(model: model) }
}

struct PrompterPreview: View {
    let model: ConsoleModel

    var body: some View { PrompterView(model: model) }
}

struct PanelPreview: View {
    let model: ConsoleModel

    var body: some View { ExpandedBody(model: model) }
}

struct ConsoleRootView: View {
    let model: ConsoleModel

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if model.presentsShelf {
                // В том числе прозрачный запас окна за дугой, если клик попал в Пульт.
                Color.clear.contentShape(Rectangle()).onTapGesture { model.setExpanded(false) }
                ExpandedBody(model: model)
            } else if model.showsOverFullScreen {
                CapsuleBody(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }
}
