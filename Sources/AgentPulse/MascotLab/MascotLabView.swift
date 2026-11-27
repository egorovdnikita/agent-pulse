import AgentPulseCore
import AppKit
import SwiftUI

/// Вкладка «Лаборатория» в настройках: ручной запуск состояний и реакций, SignalSimulator, слайдеры `MascotTuning` вживую.
struct MascotLabView: View {
    @Bindable var model: PulseModel
    /// `@State` без Xcode недоступен (нет плагина макроса) — локальное состояние в наблюдаемом классе.
    @Bindable private var inputs = SimulatorInputs()
    /// Редкие настройки над ручным запуском.
    private let extras: AnyView

    init(model: PulseModel, extras: AnyView) {
        _model = Bindable(model)
        self.extras = extras
    }

    private static let states: [(String, MascotState?)] = [
        ("Живое — по событиям", nil),
        ("Спит", .sleep),
        ("Покой", .idle),
        ("Думает", .think),
        ("Читает", .work(.read)),
        ("Пишет", .work(.edit)),
        ("Запускает", .work(.run)),
        ("Ищет", .work(.search)),
        ("Работает", .work(.general)),
        ("Ждёт разрешения", .waitYou(.permission)),
        ("Ждёт ответа", .waitYou(.input)),
    ]

    var body: some View {
        VStack(spacing: 0) {
            // Превью на светлом и тёмном фоне — маскот должен читаться на любых обоях.
            HStack(spacing: BoxTokens.Spacing.v12) {
                MascotView(animator: model.animator, diameter: 48)
                    .frame(width: 120, height: 104)
                    .background(Color(white: 0.93), in: RoundedRectangle(cornerRadius: BoxTokens.Radius.v14, style: .continuous))
                MascotView(animator: model.animator, diameter: 48)
                    .frame(width: 120, height: 104)
                    .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: BoxTokens.Radius.v14, style: .continuous))
                Group {
                    if let message = model.visibleMessage {
                        BubbleView(message: message, tailOnRight: false)
                    } else {
                        Text("Облачко появится здесь").font(SettingsStyle.caption).foregroundStyle(SettingsStyle.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, BoxTokens.Spacing.v20)
            .padding(.top, BoxTokens.Spacing.v16)
            .frame(maxWidth: .infinity)

            SettingsPage {
                extras
                SettingsBlock("Состояние") {
                    SettingsPicker("Состояние", selection: $model.labOverride) {
                        ForEach(Self.states, id: \.0) { title, state in
                            Text(title).tag(state)
                        }
                    }
                    Toggle("Reduce Motion", isOn: $model.labReduceMotion)
                }
                SettingsBlock("SignalSimulator") {
                    SettingsPicker("Сигнал", selection: $inputs.kind) {
                        ForEach(SignalKind.allCases, id: \.self) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    TextField("Значение (необязательно)", text: $inputs.value)
                    HStack {
                        Button("Отправить") { model.simulate(inputs.kind, value: Double(inputs.value)) }
                        Text(model.lastLine ?? model.lastReaction ?? "")
                            .foregroundStyle(SettingsStyle.muted)
                    }
                    Text("Батарея 5% — batteryCritical; пятница 23:00 — сдвиньте часы системы. Бюджеты и кулдауны действуют.")
                        .font(SettingsStyle.caption).foregroundStyle(SettingsStyle.muted)
                }
                SettingsBlock("Реакции вручную") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: BoxTokens.Spacing.v8)], spacing: BoxTokens.Spacing.v8) {
                        ForEach(MascotReaction.allCases, id: \.self) { reaction in
                            Button(reaction.rawValue) { model.playReaction(reaction) }
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                SettingsBlock("Взгляд") {
                    slider("Жёсткость саккады ω", $model.tuning.saccadeOmega, 8...80)
                    slider("Радиус hover, pt", $model.tuning.hoverRadius, 40...300)
                    range("Фиксация idle, s", $model.tuning.idleFixation, 0.5...8)
                    range("Фиксация think, s", $model.tuning.thinkFixation, 0.5...6)
                    range("Фиксация work, s", $model.tuning.workFixation, 0.1...3)
                    slider("Строка чтения, s", $model.tuning.readLineDuration, 0.4...4)
                }
                SettingsBlock("Моргание") {
                    slider("Закрытие, s", $model.tuning.blinkClose, 0.02...0.3)
                    slider("Открытие, s", $model.tuning.blinkOpen, 0.02...0.4)
                    range("Интервал, s", $model.tuning.blinkInterval, 0.5...12)
                    slider("Двойное, доля", $model.tuning.doubleBlinkChance, 0...1)
                }
                SettingsBlock("Тело и свечение") {
                    slider("Подпрыгивание, pt", $model.tuning.hopHeight, 0...8)
                    slider("Радиус свечения", $model.tuning.glowRadius, 0...30)
                    slider("Яркость свечения", $model.tuning.glowOpacity, 0...1)
                }
                SettingsBlock("Живость") {
                    slider("Растяжение в прыжке", $model.tuning.stretchPerSpeed, 0...0.006)
                    slider("Сплющивание при приземлении", $model.tuning.landingSquash, 0...0.2)
                    slider("Приседание перед прыжком, pt", $model.tuning.anticipation, 0...4)
                    slider("Дыхание тела", $model.tuning.breathAmount, 0...0.05)
                    slider("Микродвижения глаз", $model.tuning.microSaccade, 0...0.12)
                    slider("Наклон, когда думает", $model.tuning.thinkTilt, 0...0.4)
                }
                SettingsBlock("Облачко") {
                    slider("Фон не чаще, s", $model.tuning.bubble.ambientInterval, 2...30)
                    slider("Модус держится, s", $model.tuning.bubble.ambientMinHold, 0...6)
                    slider("Мин. показ, s", $model.tuning.bubble.minShow, 0.2...3)
                }
                SettingsBlock {
                    HStack {
                        Button("Сбросить") { model.tuning = MascotTuning() }
                        Button("Скопировать JSON") { copyTuning() }
                    }
                }
            }
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ bounds: ClosedRange<Double>) -> some View {
        LabeledContent {
            Slider(value: value, in: bounds)
        } label: {
            Text("\(title): \(value.wrappedValue, format: .number.precision(.fractionLength(2)))")
        }
    }

    private func range(_ title: String, _ value: Binding<ClosedRange<Double>>, _ bounds: ClosedRange<Double>) -> some View {
        let lower = Binding(
            get: { value.wrappedValue.lowerBound },
            set: { value.wrappedValue = $0...max($0, value.wrappedValue.upperBound) }
        )
        let upper = Binding(
            get: { value.wrappedValue.upperBound },
            set: { value.wrappedValue = min($0, value.wrappedValue.lowerBound)...$0 }
        )
        return VStack(alignment: .leading) {
            Text("\(title): \(lower.wrappedValue, format: .number.precision(.fractionLength(2)))…\(upper.wrappedValue, format: .number.precision(.fractionLength(2)))")
            Slider(value: lower, in: bounds)
            Slider(value: upper, in: bounds)
        }
    }

    private func copyTuning() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(model.tuning), let json = String(data: data, encoding: .utf8) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(json, forType: .string)
    }
}

@Observable
final class SimulatorInputs {
    var kind = SignalKind.batteryLow
    var value = ""
}
