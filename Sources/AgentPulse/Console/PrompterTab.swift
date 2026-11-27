import AgentPulseCore
import AppKit
import SwiftUI

private let tabFont = ConsoleStyle.font(13, .medium)

// MARK: - Суфлёр

/// Вкладка «Докладчик»: слева текст, справа управление. Тексты хранятся только на этом Mac.
struct PrompterTab: View {
    @Bindable var model: ConsoleModel

    var body: some View {
        HStack(spacing: ConsoleStyle.cardGap) {
            if model.prompter.isActive {
                running
            } else if model.prompterRecentOpen {
                recent
            } else {
                editor
            }
            controls.frame(width: 176)
        }
    }

    private var hasText: Bool {
        !model.prompterDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var editor: some View {
        // Счётчик и «Очистить» под текстом, а не поверх него: длинный текст иначе на них наезжает.
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                PrompterEditor(text: $model.prompterDraft, selectionActions: { source, range in
                    guard let fragment = TextFragment(source: source, range: range) else { return [] }
                    return [("Репетировать фрагмент", { model.rehearsePrompter(fragment) })]
                })
                    .promoTarget("prompter-editor")
                if model.prompterDraft.isEmpty {
                    Text("Вставь текст или перетащи .txt и .md")
                        .font(ConsoleStyle.font(BoxTokens.FontSize.v14, .medium))
                        .foregroundStyle(ConsoleStyle.caption)
                        .allowsHitTesting(false)
                }
            }
            .consoleScrollFade()
            if hasText {
                HStack(alignment: .bottom) {
                    ConsoleActionButton(title: "Очистить", color: ConsoleStyle.red) { model.prompterDraft = "" }
                        .promoTarget("prompter-clear")
                    Spacer(minLength: 8)
                    if let estimate = model.prompterEstimate {
                        Text(estimate).font(ConsoleStyle.noteFont).foregroundStyle(ConsoleStyle.caption).frame(height: 16)
                    }
                }
                .frame(height: 26)
                .padding(.top, BoxTokens.Spacing.v4)
            }
        }
        .padding(ConsoleStyle.cardPadding)
        .background(ConsoleStyle.card, in: RoundedRectangle(cornerRadius: ConsoleStyle.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: ConsoleStyle.cardRadius, style: .continuous)
                .strokeBorder(ConsoleStyle.red, lineWidth: 1)
                .opacity(model.prompterInputInvalid ? 1 : 0)
                .animation(.easeOut(duration: 0.45), value: model.prompterInputInvalid)
                .allowsHitTesting(false)
        }
    }

    private var recent: some View {
        ConsoleCard {
            ScrollView {
                VStack(alignment: .leading, spacing: BoxTokens.Spacing.v10) {
                    ForEach(model.prompterLibrary.texts, id: \.self) { text in
                        HStack(spacing: BoxTokens.Spacing.v8) {
                            Button {
                                model.prompterDraft = text
                                model.prompterRecentOpen = false
                            } label: {
                                Text(text.replacingOccurrences(of: "\n", with: " "))
                                    .font(tabFont)
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(ConsolePressStyle())
                            Button {
                                model.forgetPrompterText(text)
                                if model.prompterLibrary.texts.isEmpty { model.prompterRecentOpen = false }
                            } label: { ConsoleStyle.symbol("close-circle", 16).opacity(ConsoleStyle.iconOpacity) }
                            .buttonStyle(ConsolePressStyle())
                            .accessibilityLabel("Удалить")
                        }
                    }
                }
            }
        }
    }

    private var running: some View {
        ConsoleCard {
            VStack(alignment: .leading, spacing: BoxTokens.Spacing.v8) {
                Text(model.prompter.mode == .paused ? "Пауза" : model.prompterRehearsing ? "Репетиция фрагмента" : model.prompter.followsVoice ? "Идёт за голосом" : "Идёт текст")
                    .font(ConsoleStyle.font(BoxTokens.FontSize.v12, .semibold))
                    .foregroundStyle(model.prompter.mode == .paused ? ConsoleStyle.yellow : ConsoleStyle.green)
                // Что сейчас и что дальше: панель у камеры видна не всегда.
                VStack(alignment: .leading, spacing: BoxTokens.Spacing.v4) {
                    ForEach(0..<3, id: \.self) { row in
                        let index = model.prompterLine + row
                        Text(model.prompterLines.indices.contains(index) ? model.prompterLines[index].text : " ")
                            .font(ConsoleStyle.font(BoxTokens.FontSize.v14, .medium))
                            .foregroundStyle(.white)
                            .opacity(PrompterLayout.lineOpacity(row: row))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                VStack(spacing: BoxTokens.Spacing.v4) {
                ThinSlider(
                    value: model.prompter.position / Double(max(1, model.prompter.script.words.count)), range: 0...1, label: "Перемотка",
                    commitsOnEnd: true
                ) { model.seekPrompter(toFraction: $0) }
                HStack {
                    Text(PrompterModule.clock(model.prompter.elapsed))
                    Spacer()
                    Text(PrompterModule.clock(model.prompter.total))
                }
                .frame(height: 16)
                .font(ConsoleStyle.noteFont)
                .foregroundStyle(ConsoleStyle.caption)
                }
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: BoxTokens.Spacing.v8) {
            HStack(spacing: BoxTokens.Spacing.v4) {
                PrompterSmallButton(title: "−") { model.changePrompterSpeed(faster: false) }
                Text(model.prompter.multiplierText)
                    .font(ConsoleStyle.font(BoxTokens.FontSize.v12, .medium).monospacedDigit())
                    .foregroundStyle(ConsoleStyle.caption)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                PrompterSmallButton(title: "+") { model.changePrompterSpeed(faster: true) }
            }
            HStack(spacing: BoxTokens.Spacing.v6) {
                Text("За голосом").font(ConsoleStyle.font(BoxTokens.FontSize.v12, .medium)).foregroundStyle(ConsoleStyle.caption).lineLimit(1)
                Spacer(minLength: 0)
                Button { model.onPrompterVoiceToggle?(!model.prompter.followsVoice) } label: {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(model.prompter.followsVoice ? ConsoleStyle.voiceFollow : ConsoleStyle.button)
                        .frame(width: 36, height: 18)
                        .overlay(alignment: model.prompter.followsVoice ? .trailing : .leading) {
                            RoundedRectangle(cornerRadius: 7).fill(.white).frame(width: 20, height: 14).padding(BoxTokens.Spacing.v2)
                        }
                }.buttonStyle(ConsolePressStyle()).accessibilityLabel("За голосом")
            }
            if let problem = model.prompterVoiceProblem {
                Text(problem).font(ConsoleStyle.font(11)).foregroundStyle(ConsoleStyle.orange).lineLimit(2)
            }
            Spacer(minLength: 0)
            actions
        }
    }

    @ViewBuilder
    private var actions: some View {
        if model.prompter.isActive {
            HStack(spacing: BoxTokens.Spacing.v4) {
                PrompterSmallButton(title: model.prompter.mode == .paused ? "Дальше" : "Пауза", strong: true, wide: true) { model.togglePrompterPause() }
                PrompterSmallButton(title: "Стоп", wide: true) { model.stopPrompter() }
                    .contextMenu { Button("К началу предложения · ⌃⌥⌫") { model.restartPrompterSentence() } }
            }
        } else if model.prompterRecentOpen {
            PrompterSmallButton(title: "Назад", wide: true) { model.prompterRecentOpen = false }
        } else {
            VStack(spacing: BoxTokens.Spacing.v8) {
                // Кнопки стоят на своих местах всегда: недоступная гаснет, а не исчезает.
                HStack(spacing: BoxTokens.Spacing.v4) {
                    PrompterSmallButton(title: "Вставить", wide: true) { model.pastePrompterText() }
                    PrompterSmallButton(title: "Недавние", wide: true) { model.prompterRecentOpen = true }
                        .disabled(model.prompterLibrary.texts.isEmpty)
                        .opacity(model.prompterLibrary.texts.isEmpty ? 0.4 : 1)
                }
                PrompterSmallButton(title: model.prompterStartTitle, strong: true, wide: true) { model.startPrompterDraft() }
                    .disabled(model.dictation.phase != .idle || model.dictationReplaying)
                    .contextMenu {
                        Button("Длительность выступления…") { model.askPrompterDuration() }.disabled(!hasText || model.prompter.followsVoice)
                        Toggle("Паузы по разметке", isOn: $model.prompterMarkup)
                        if model.canResumePrompter { Button("Начать сначала") { model.restartPrompterFromBeginning() } }
                    }
            }
        }
    }
}
