import Foundation
import Testing
@testable import AgentPulseCore

@Suite struct DesignNewsTests {
    let rss = Data("""
        <?xml version="1.0"?><rss version="2.0"><channel><title>Smashing</title>
        <item><title><![CDATA[Designing Better Error Messages]]></title><link>https://example.com/errors</link>
        <pubDate>Tue, 13 Oct 2026 10:00:00 +0000</pubDate></item>
        <item><title>Old news</title><link>https://example.com/old</link><pubDate>Mon, 01 Jun 2026 10:00:00 +0000</pubDate></item>
        </channel></rss>
        """.utf8)

    let atom = Data("""
        <?xml version="1.0" encoding="utf-8"?><feed xmlns="http://www.w3.org/2005/Atom"><title>Figma</title>
        <entry><title>Introducing Something New in Dev Mode for Teams That Ship Every Single Day</title>
        <link rel="alternate" href="https://example.com/figma-new"/><updated>2026-10-14T08:30:00Z</updated></entry>
        </feed>
        """.utf8)

    let now = ISO8601DateFormatter().date(from: "2026-10-15T09:00:00Z")!

    @Test func parsesRSSAndAtom() throws {
        let rssItems = FeedParser.parse(rss, source: "Smashing")
        #expect(rssItems.count == 2)
        #expect(rssItems[0].title == "Designing Better Error Messages")
        #expect(rssItems[0].link == "https://example.com/errors")
        #expect(rssItems[0].date != nil)

        let atomItems = FeedParser.parse(atom, source: "Figma")
        #expect(atomItems.count == 1)
        #expect(atomItems[0].link == "https://example.com/figma-new")
        #expect(atomItems[0].date == ISO8601DateFormatter().date(from: "2026-10-14T08:30:00Z"))
    }

    @Test func teaserIsGistWithinLimit() {
        let item = FeedParser.parse(atom, source: "Figma")[0]
        #expect(item.teaser.split(separator: " ").count <= NewsGist.maxWords)
        let short = NewsItem(title: "Error messages", link: "https://x", source: "NN/g", date: nil)
        #expect(short.teaser == "Error messages")
    }

    @Test func deskShowsFreshUnseenAndAlternatesSources() {
        var desk = NewsDesk()
        desk.update(FeedParser.parse(rss, source: "Smashing") + FeedParser.parse(atom, source: "Figma"))
        // Старое (июнь) не показываем.
        #expect(desk.available(now: now).map(\.source) == ["Figma", "Smashing"])
        // Последней была Figma — следующая из другого источника.
        #expect(desk.take(now: now, lastSource: "Figma")?.source == "Smashing")
        #expect(desk.take(now: now)?.source == "Figma")
        #expect(desk.take(now: now) == nil)
    }

    @Test func directorTellsNewsOnlyWhenNothingInterferes() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
        let noon = calendar.date(from: DateComponents(year: 2026, month: 10, day: 14, hour: 12))!
        var rng = ZeroRNG()

        var d = Director(calendar: calendar)
        _ = d.handle(Signal(.presence, .userBack), now: noon, rng: &rng)
        // Новостей нет — молчит.
        #expect(d.handle(Signal(.clock, .minute), now: noon.addingTimeInterval(60), rng: &rng)?.special != .news)
        _ = d.handle(Signal(.news, .newsFresh, value: 4), now: noon.addingTimeInterval(61), rng: &rng)
        #expect(d.handle(Signal(.clock, .minute), now: noon.addingTimeInterval(120), rng: &rng)?.special == .news)
        // Не чаще раза в 15 минут — и ровно через 15 снова.
        #expect(d.handle(Signal(.clock, .minute), now: noon.addingTimeInterval(120 + 10 * 60), rng: &rng)?.special != .news)
        #expect(d.handle(Signal(.clock, .minute), now: noon.addingTimeInterval(120 + 15 * 60), rng: &rng)?.special == .news)

        var busy = Director(calendar: calendar)
        busy.agentBusy = true
        _ = busy.handle(Signal(.presence, .userBack), now: noon, rng: &rng)
        _ = busy.handle(Signal(.news, .newsFresh, value: 4), now: noon, rng: &rng)
        #expect(busy.handle(Signal(.clock, .minute), now: noon.addingTimeInterval(120), rng: &rng)?.special != .news)

        var quiet = Director(calendar: calendar)
        _ = quiet.handle(Signal(.presence, .userBack), now: noon, rng: &rng)
        _ = quiet.handle(Signal(.quiet, .quietOn), now: noon, rng: &rng)
        _ = quiet.handle(Signal(.news, .newsFresh, value: 4), now: noon, rng: &rng)
        #expect(quiet.handle(Signal(.clock, .minute), now: noon.addingTimeInterval(120), rng: &rng)?.special != .news)
    }
}

@Suite struct NewsGistTests {
    @Test func prefersMeasuredResultOverSetupEvenLateInArticle() {
        let text = NewsGist.make(
            title: "Как мы изменили форму оплаты",
            description: """
            Форма оплаты появилась пять лет назад. Меня зовут Анна.
            Мы обсудили варианты. Сначала проверили гипотезу.
            Новая форма оплаты сократила число ошибок на 32%.
            """
        )
        #expect(text == "Новая форма оплаты сократила число ошибок на 32%")
    }

    @Test func keepsSubjectAndQualificationInsteadOfShorteningAtDash() {
        let text = NewsGist.make(
            title: "У сервиса появилось важное обновление — самые интересные подробности расскажем в конце",
            description: "В итоге Figma добавила экспорт в PDF (пока только в бете).",
            preferTitle: true
        )
        #expect(text == "Figma добавила экспорт в PDF (пока только в бете)")
        let specific = NewsGist.make(
            title: "Что изменилось в Figma?",
            description: "В итоге Figma добавила экспорт в PDF (пока только в бете).",
            preferTitle: true
        )
        #expect(specific == "Figma добавила экспорт в PDF (пока только в бете)")
    }

    @Test func rejectsFragmentsAndUnrelatedNumbers() {
        for fragment in ["В новом — 52", "Существует во множестве экземпляров", "Его выпустили в среду",
                         "Редизайн сайта: как мы выбирали цвет", "Google запустил поиск для…", "Тут рассказывают, как сделать форму"] {
            #expect(NewsGist.make(title: fragment, description: "", preferTitle: true).isEmpty)
        }
        let text = NewsGist.make(title: "Figma добавила экспорт в PDF",
                                 description: "У компании работает 500 человек.", preferTitle: true)
        #expect(text == "Figma добавила экспорт в PDF")
    }

    @Test func skipsIntrosAndPersonalStories() {
        let gist = NewsGist.make(
            title: "Как мы готовили редизайн продукта с помощью исследований",
            description: "<p>Привет, Хабр! Меня зовут Илона, я продуктовый дизайнер. В Naumen я работаю больше года.</p>"
        )
        #expect(gist.isEmpty)
    }

    @Test func takesShortFactualSentence() {
        let gist = NewsGist.make(
            title: "Дизайн детских площадок: почему они стали серыми",
            description: "Цвет площадки почти никогда не выбирает дизайнер и тем более ребенок. Его решают безопасность, материалы и деньги."
        )
        #expect(gist == "Цвет площадки почти никогда не выбирает дизайнер и тем более ребенок")
    }

    @Test func dropsFillersAndReadMore() {
        let gist = NewsGist.make(title: "T", description: "Кажется, в финтехе формируется новый тренд на главные экраны. Читать далее")
        #expect(gist == "Кажется, в финтехе формируется новый тренд на главные экраны")
    }

    @Test func neverLongerThanLimit() {
        let long = Array(repeating: "слово", count: 40).joined(separator: " ")
        #expect(NewsGist.make(title: long, description: long).split(separator: " ").count <= NewsGist.maxWords)
    }

    @Test func topicFilterAndDedupe() {
        let heating = NewsItem(title: "Как я выбирал систему отопления", link: "https://a", source: "Хабр · Дизайн", date: nil, gist: "Котёл и трубы")
        let logo = NewsItem(title: "Логотип в малом размере", link: "https://b", source: "Хабр · Дизайн", date: nil)
        #expect(!NewsFeeds.isOnTopic(heating))
        #expect(NewsFeeds.isOnTopic(logo))
        var desk = NewsDesk()
        desk.update([logo, logo])
        #expect(desk.items.count == 1)
    }

    @Test func speaksPlainlyAndFitsBubble() {
        #expect(NewsGist.humanize("Сервис в настоящее время показывает тренды.") == "Сервис сейчас показывает тренды")
        #expect(NewsGist.make(title: "Почему кнопки стали круглыми?", description: "").isEmpty)
        let long = "Очень длинное предложение о дизайне интерфейсов, где каждое слово растягивается до невероятной длины"
        #expect(NewsGist.make(title: "Коротко о кнопках в интерфейсе", description: long).count <= NewsGist.maxChars)
    }

    @Test func dropsPromoAndUnclearItems() {
        let course = NewsItem(title: "Курсы UX-дизайна со скидкой", link: "https://c", source: "S", date: nil, gist: "Скидка на курсы до пятницы")
        let clipped = NewsItem(title: "T", link: "https://d", source: "S", date: nil, gist: "Очень длинная суть обрезана…")
        let good = NewsItem(title: "T", link: "https://e", source: "S", date: nil, gist: "Цвет площадки выбирает не дизайнер")
        #expect(!course.isTellable)
        #expect(!clipped.isTellable)
        #expect(good.isTellable)
    }

    @Test func voiceIsFirstPersonWithoutGender() {
        // «нашёл», «сделал», «понял» — род; маскот говорит без него.
        let gendered = ["нашёл", "нашел", "нашла", "сделал", "понял", "поняла", "устал", "устала"]
        let all = NewsVoice.leadIns + BubbleTrigger.allCases.flatMap { Phrases.pool(for: $0) }
        for line in all {
            #expect(!gendered.contains { line.lowercased().contains($0) }, "\(line)")
        }
    }

    @Test func bubbleStaysLongEnoughToRead() {
        #expect(BubbleTuning.readingTime("Готово") < 2)
        let gist = String(repeating: "а", count: 90)
        #expect(BubbleTuning.readingTime(gist) >= 6)
        #expect(BubbleTuning.readingTime(String(repeating: "а", count: 1000)) <= 12)
    }
}
