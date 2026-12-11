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

/// Сторона капсулы: значок, число, точка зоны. Шесть пунктов цвета: число и так говорит, что происходит.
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
            if ring.fraction != nil {
                Circle().fill(ConsoleStyle.color(ring.zone)).frame(width: ConsoleLook.dot, height: ConsoleLook.dot)
                    .opacity(min(1, p * 3))
            }
        }
        .opacity(ring.stale ? 0.45 : 1)
    }
}

/// Живая волна диктовки: без текста, модель не даёт частичного результата. Пока идёт распознавание — застывшая и тише.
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
                                .accessibilityLabel(model.tabs.first { $0.id == module }?.title ?? "")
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

private struct LimitsTab: View {
    @Environment(\.promoGaugeReveal) private var reveal
    let model: ConsoleModel
    private let explained = State(initialValue: false)

    var body: some View {
        let week = model.limits.book.reading(.codex, .week, now: model.now)
        ConsoleCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: BoxTokens.Spacing.v8) {
                    ServiceMark(service: .codex, size: 17)
                    Text("Codex").font(ConsoleStyle.font(BoxTokens.FontSize.v16, .semibold))
                    Text("Недельный лимит").foregroundStyle(ConsoleStyle.caption)
                    Spacer()
                    if let week {
                        Text(week.stale ? "Устарело" : "Свежие данные")
                            .foregroundStyle(ConsoleStyle.caption)
                    }
                    Button { model.onRefreshLimits?() } label: {
                        ConsoleAsset(name: "refresh", width: 16, height: 16, tint: ConsoleStyle.text)
                    }
                    .buttonStyle(ConsolePressStyle())
                    .disabled(model.refreshingLimits.contains(.codex))
                    .accessibilityLabel("Обновить лимит Codex")
                    .help(model.limitRefreshProblems[.codex] ?? "Обновить лимит Codex")
                }
                .frame(height: ConsoleStyle.cardHeader)
                if let week {
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom, spacing: BoxTokens.Spacing.v16) {
                        usage(week)
                        Divider()
                        DailyUsageChart(history: model.dailyUsage, now: model.now)
                    }
                    .frame(height: 76)
                    Spacer(minLength: 0)
                    HStack(spacing: BoxTokens.Spacing.v16) {
                        metric("Осталось", "\(100 - week.usedPercent)%")
                        Divider()
                        metric("Бюджет на день", week.dailyBudget(now: model.now).map {
                            $0.formatted(.number.locale(Locale(identifier: "ru_RU")).precision(.fractionLength(0...1))) + "%"
                        })
                        .help("Остаток недельного лимита, равномерно распределённый до сброса")
                        Divider()
                        metric("До сброса", week.resetsAt.map {
                            LimitText.countdown($0, now: model.now).replacingOccurrences(of: "через ", with: "")
                        })
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: BoxTokens.Spacing.v16) {
                        VStack(alignment: .leading, spacing: BoxTokens.Spacing.v12) {
                            Text("Пока нет данных о недельном лимите")
                                .font(ConsoleStyle.font(BoxTokens.FontSize.v20, .semibold))
                            ConsoleActionButton(title: "Настроить профиль Codex", color: ConsoleStyle.green) {
                                model.onOpenSettings?("Лимиты")
                            }
                        }
                        if model.dailyUsage.days(ending: model.now).contains(where: { $0.used != nil }) {
                            DailyUsageChart(history: model.dailyUsage, now: model.now)
                                .frame(height: 76)
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                }
            }
        }
        .font(ConsoleStyle.noteFont)
        .foregroundStyle(ConsoleStyle.text)
    }

    private func usage(_ week: LimitReading) -> some View {
        let progress = reveal?.service == .codex ? (reveal?.progress ?? 1) : 1
        let used = Double(week.usedPercent) * progress
        let elapsed = week.elapsedWeekFraction(now: model.now)
        return Button { explained.wrappedValue = true } label: {
            VStack(alignment: .leading, spacing: BoxTokens.Spacing.v6) {
                HStack(alignment: .firstTextBaseline, spacing: BoxTokens.Spacing.v8) {
                    Text("\(Int(used.rounded()))%")
                        .font(ConsoleStyle.font(BoxTokens.FontSize.v32, .semibold)).monospacedDigit()
                    Text("израсходовано").foregroundStyle(ConsoleStyle.caption)
                    Spacer()

                }
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ConsoleStyle.track)
                        Capsule().fill(ConsoleStyle.color(week.zone))
                            .frame(width: proxy.size.width * used / 100)
                        if let elapsed {
                            Rectangle().fill(ConsoleStyle.text)
                                .frame(width: 2)
                                .offset(x: (proxy.size.width - 2) * elapsed)
                        }
                    }
                }
                .frame(height: BoxTokens.Size.v8)
                if let elapsed {
                    Text("Прошло \(Int((elapsed * 100).rounded()))% недели")
                        .foregroundStyle(ConsoleStyle.caption)
                }
            }
            .opacity(week.stale ? 0.6 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Сведения о недельном лимите")
        .popover(isPresented: explained.projectedValue) {
            let details = LimitExplanation.text(service: .codex, kind: .week, book: model.limits.book, now: model.now)
            VStack(alignment: .leading, spacing: BoxTokens.Spacing.v12) {
                Text(details).textSelection(.enabled)
                Button("Скопировать сведения") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(details, forType: .string)
                }
            }.padding(BoxTokens.Spacing.v16).frame(width: 320)
        }
    }

    private func metric(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: BoxTokens.Spacing.v4) {
            Text(title).foregroundStyle(ConsoleStyle.caption)
            Text(value ?? "—").font(ConsoleStyle.font(BoxTokens.FontSize.v20, .semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Страницы текстом, без подложек: в слово легко попасть мышью. Справа значок настроек.
private struct PageTabs: View {
    let model: ConsoleModel

    var body: some View {
        HStack(spacing: BoxTokens.Spacing.v12) {
            ForEach(model.tabs, id: \.id) { tab in
                Button { model.openPage(tab.id) } label: {
                    // Вес один: иначе при смене страницы соседние слова сдвигаются.
                    Text(tab.title)
                        .font(ConsoleStyle.font(BoxTokens.FontSize.v12, .medium))
                        .foregroundStyle(model.tab == tab.id ? ConsoleStyle.text : ConsoleStyle.subtle)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(height: ConsoleLook.tabs)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ConsolePressStyle())
                .accessibilityLabel(tab.title)
                .promoTarget("tab-\(tab.id.rawValue)")
            }
            Spacer(minLength: 0)
            Button {
                model.setExpanded(false)
                model.onOpenSettings?(nil)
            } label: {
                ConsoleAsset(name: "settings", width: 20, height: 20, tint: ConsoleStyle.caption)
                    .frame(width: ConsoleLook.tabs, height: ConsoleLook.tabs, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(ConsolePressStyle())
            // У значка своё поле 2 pt: иначе он не встаёт по правому краю карточек.
            .accessibilityLabel("Настройки")
        }
    }
}

private struct ExpandedBody: View {
    let model: ConsoleModel

    var body: some View {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        VStack(alignment: .leading, spacing: 0) {
            PageTabs(model: model)
                .padding(.horizontal, ConsoleStyle.inset + 8)
                .padding(.top, BoxTokens.Spacing.v8)
            ZStack(alignment: .topLeading) {
                // Страница едет целиком: анимация не проваливается внутрь, иначе текст и подложка двигаются порознь.
                page
                    .transaction { $0.animation = nil }
                    .compositingGroup()
                    .id(model.tab)
                    .transition(pageTransition(reduced: reduce))
            }
            .frame(height: ConsoleLayout.pageHeight, alignment: .topLeading)
            .padding(.top, BoxTokens.Spacing.v4)
            .clipped()
        }
        .opacity(model.contentShown ? 1 : 0)
        .animation(ConsoleStyle.contentMotion(appearing: model.contentShown, reduced: reduce), value: model.contentShown)
        .animation(ConsoleStyle.pageMotion(reduced: reduce), value: model.tab)
        .frame(width: ConsoleLayout.expandedWidth, height: ConsoleLayout.expandedHeight, alignment: .topLeading)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch model.tab {
            case .prompter: PrompterTab(model: model)
            case .shelf: ShelfTab(model: model)
            case .translate: TranslateTab(model: model)
            default: LimitsTab(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, ConsoleStyle.inset)
    }

    /// Следующая страница чуть выходит справа, предыдущая слева; старая просто гаснет: движется только одна.
    private func pageTransition(reduced: Bool) -> AnyTransition {
        guard !reduced else { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: Double(model.pageTravel) * ConsoleLook.pageShift)),
            removal: .opacity.animation(.easeOut(duration: 0.08))
        )
    }
}

/// Чёрная форма панели. Как в шторке референса: содержимое стоит на месте, а форма вырастает из капсулы
/// и обрезает его по себе. Ничего не масштабируется, поэтому текст не плывёт и не сжимается.
private struct PanelSurface<Content: View>: View {
    let model: ConsoleModel
    @ViewBuilder let content: Content

    var body: some View {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let open = model.panelOpen
        let alignment: Alignment = model.onLeft ? .bottomLeading : .bottomTrailing
        let width = open ? ConsoleLayout.expandedWidth : model.capsuleWidth
        let height = open ? ConsoleLayout.expandedHeight : model.capsuleHeight
        let radius = open ? ConsoleStyle.surfaceRadius : model.capsuleHeight / 2
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack(alignment: alignment) {
            shape.fill(ConsoleStyle.surface).frame(width: width, height: height)
            content.mask(alignment: alignment) { shape.frame(width: width, height: height) }
        }
        .frame(width: ConsoleLayout.expandedWidth, height: ConsoleLayout.expandedHeight, alignment: alignment)
        .offset(y: open ? 0 : model.expandedGap + model.capsuleHeight)
        .animation(model.director.quietChange ? nil : ConsoleStyle.panelMotion(opening: open, reduced: reduce), value: open)
    }
}

/// Для `--console-sheet`.
struct CapsulePreview: View {
    let model: ConsoleModel

    var body: some View { CapsuleBody(model: model) }
}

struct PrompterPreview: View {
    let model: ConsoleModel

    var body: some View { PrompterView(model: model) }
}

struct PanelPreview: View {
    let model: ConsoleModel

    var body: some View { PanelSurface(model: model) { ExpandedBody(model: model) } }
}

struct ConsoleRootView: View {
    let model: ConsoleModel

    var body: some View {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        VStack(alignment: model.onLeft ? .leading : .trailing, spacing: model.expandedGap) {
            if model.panelMounted { PanelSurface(model: model) { ExpandedBody(model: model) } }
            CapsuleBody(model: model)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: model.onLeft ? .bottomLeading : .bottomTrailing)
        .animation(model.director.quietChange ? nil : ConsoleStyle.motion(opening: true, reduced: reduce), value: model.capsuleWidth)
    }
}
