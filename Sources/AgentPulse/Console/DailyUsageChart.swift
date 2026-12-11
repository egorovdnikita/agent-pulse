import AgentPulseCore
import SwiftUI

struct DailyUsageChart: View {
    let history: CodexDailyUsage
    let now: Date

    var body: some View {
        let days = history.days(ending: now)
        let peak = days.compactMap(\.used).max() ?? 0
        VStack(alignment: .leading, spacing: BoxTokens.Spacing.v4) {
            HStack {
                Text("Расход по дням").font(ConsoleStyle.font(BoxTokens.FontSize.v14, .semibold))
                Spacer(minLength: 0)
                if days.allSatisfy({ $0.used == nil }) {
                    Text("Собираем данные").foregroundStyle(ConsoleStyle.caption)
                }
            }
            GeometryReader { plot in
                HStack(alignment: .bottom, spacing: BoxTokens.Spacing.v4) {
                    ForEach(days, id: \.date) { day in
                        let value = day.used.map {
                            $0.formatted(.number.locale(Locale(identifier: "ru_RU")).precision(.fractionLength(0...1))) + "%"
                        }
                        let highest = peak > 0 && day.used == peak
                        VStack(spacing: 1) {
                            Spacer(minLength: 0)
                            Text(value ?? "—")
                                .foregroundStyle(highest ? ConsoleStyle.green : ConsoleStyle.caption)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(highest ? ConsoleStyle.green : ConsoleStyle.caption)
                                .frame(width: BoxTokens.Size.v20, height: peak > 0 ? max(0, plot.size.height - 36) * (day.used ?? 0) / peak : 0)
                            Text(day.date.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "ru_RU"))))
                                .foregroundStyle(ConsoleStyle.caption)
                        }
                        .font(ConsoleStyle.noteFont)
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(label(day.date, value: value))
                        .help(label(day.date, value: value))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("Измеренный расход в процентах недельного лимита. Прочерк — нет измерений за день.")
    }

    private func label(_ date: Date, value: String?) -> String {
        let day = date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "ru_RU")))
        return day + " · " + (value.map { $0 + " недельного лимита" } ?? "нет измерений")
    }
}
