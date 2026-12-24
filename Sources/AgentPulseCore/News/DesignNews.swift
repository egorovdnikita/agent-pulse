import Foundation

/// Тема новости. Дизайн — главная: большая часть рассказанного **[решение]**; остальное — для разнообразия.
public enum NewsTopic: String, Sendable, Codable, CaseIterable {
    case design, it, economy, science, art, games, space

    /// Рабочие темы — в выходные молчат.
    public static let workTopics: Set<NewsTopic> = [.it, .economy]

    public var title: String {
        switch self {
        case .design: "Новости дизайна"
        case .it: "Новости ИТ"
        case .economy: "Экономика"
        case .science: "Наука"
        case .art: "Искусство"
        case .games: "Игры"
        case .space: "Космос"
        }
    }

    /// Заход перед сутью — от себя и без рода.
    public var leadIns: [String] {
        switch self {
        case .design: ["Смотри, что нашлось", "Я тут читаю новости", "О, свежее из дизайна", "Интересное попалось"]
        case .it: ["Что нового в технологиях", "Из мира ИТ", "Технологии не стоят на месте"]
        case .economy: ["Про деньги и рынки", "Новости экономики", "Из мира экономики"]
        case .science: ["Новость из науки", "Учёные снова удивляют", "Наука, смотри"]
        case .art: ["Из мира искусства", "Про архитектуру и искусство", "Красивое попалось"]
        case .games: ["Из мира игр", "Игровые новости"]
        case .space: ["Новости космоса", "Смотри, что в космосе"]
        }
    }
}

/// Новость из публичной ленты или открытого Telegram-канала.
public struct NewsItem: Sendable, Equatable, Codable {
    public var title: String
    public var link: String
    public var source: String
    public var date: Date?
    /// Суть новости простыми словами — показывается в облачке вместо заголовка.
    public var gist: String
    public var topic: NewsTopic

    public init(title: String, link: String, source: String, date: Date?, gist: String? = nil, topic: NewsTopic = .design) {
        self.title = title
        self.link = link
        self.source = source
        self.date = date
        self.gist = gist ?? NewsGist.clip(title)
        self.topic = topic
    }

    enum CodingKeys: String, CodingKey { case title, link, source, date, gist, topic }

    /// Старый `news.json` без темы — это дизайн.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        link = try c.decode(String.self, forKey: .link)
        source = try c.decode(String.self, forKey: .source)
        date = try c.decodeIfPresent(Date.self, forKey: .date)
        gist = try c.decode(String.self, forKey: .gist)
        topic = try c.decodeIfPresent(NewsTopic.self, forKey: .topic) ?? .design
    }

    /// Облачко: суть новости, а не заголовок.
    public var teaser: String { gist }

    /// Рассказывать стоит: есть внятная суть, это не реклама, курс или вакансия.
    /// Короткое имя источника для облачка: «Хабр · Интерфейсы» → «Хабр».
    public var shortSource: String {
        source.components(separatedBy: " · ").first ?? source
    }

    public var isTellable: Bool {
        NewsGist.fits(gist) && !NewsGist.isWeak(gist) && !NewsFeeds.isPromo(self) && !NewsFeeds.isGrim(self)
    }
}

/// Как маскот подводит к новости — своими словами, от первого лица и без рода («нашлось», а не «нашёл»).
public enum NewsVoice {
    public static let leadIns = NewsTopic.design.leadIns
    public static var allLeadIns: [String] { NewsTopic.allCases.flatMap(\.leadIns) }
}

/// Выбираем законченную мысль из источника, не склеивая факты из разных фраз.
public enum NewsGist {
    public static let maxWords = 11
    static let minWords = 3
    public static let maxChars = 76

    static let introMarkers = ["привет", "всем привет", "меня зовут", "на связи", "tl;dr", "hello", "добрый день", "в этой статье"]

    /// При равной информативности для новостной ленты предпочитаем заголовок.
    public static func make(title: String, description: String, preferTitle: Bool = false) -> String {
        let original = clean(title)
        // Уточнение может относиться ко всей публикации. Отдельная фраза
        // из анонса без него способна передать прямо противоположный смысл.
        let summary = clean(description)
        if hasQualification(summary) { return "" }
        if needsContext(original) { return intactHeadline(original) }
        let head = headline(original)
        let keywords = stems(head)
        var best = ""
        var bestScore = Int.min
        func consider(_ raw: String, fromTitle: Bool) {
            let sentence = dropFiller(raw)
            guard !isIntro(sentence), !sentence.contains("?"), !sentence.contains("…"),
                  !sentence.contains("..."), sentence.count <= maxChars + 32 else { return }
            let text = humanize(sentence)
            guard fits(text), !isWeak(text) else { return }
            let lower = text.lowercased()
            let result = results.contains { lower.contains($0) }
            let measure = lower.range(of: #"\d[\d., ]*\s*(%|₽|руб|раз|млн|млрд|секунд|минут|час)"#, options: .regularExpression) != nil
            let action = lower.range(of: #"\b[а-яё]{2,}(?:ила|или|ило|ала|али|ало|ела|ели|ело|ил|ал|ел|ит|ат|ят|ют|ут|ет|ёт|лся|лась|лись|ется|ются|ится|ятся)\b"#, options: .regularExpression) != nil
            let definition = text.range(of: " — ").map { words(String(text[$0.upperBound...])).count >= 2 } ?? false
            guard result || action || definition || (measure && text.contains(": ")) else { return }
            let overlap = stems(text).intersection(keywords).count
            // Фраза из середины анонса должна называть предмет новости.
            let namedProduct = text.range(of: #"\b[A-Z][a-zA-Z0-9]{2,}\b"#, options: .regularExpression) != nil
            if !fromTitle && !keywords.isEmpty && overlap == 0 && !(result && (measure || namedProduct)) { return }
            var score = result ? 5 : 0
            if measure { score += 4 }
            if !fromTitle && overlap > 0 { score += min(2, overlap) }
            if fromTitle == preferTitle { score += 2 }
            if words(text).count <= 8 { score += 1 }
            if score > bestScore { bestScore = score; best = text }
        }
        for line in sentences(head).prefix(4) { consider(line, fromTitle: true) }
        for line in sentences(summary).prefix(12) { consider(line, fromTitle: false) }
        return best
    }

    private static let contextPattern = #"\b(?:опроверг\p{L}*|опровержени\p{L}*|фейк\p{L}*|фактчек\p{L}*|неправда|ложь|слух(?:и|ам|ов|ах)?|якобы|возможно|предположительно|неподтвержд[её]н\p{L}*|не\s+(?:подтверд\p{L}*|соответствует|будет|планиру\p{L}*)|по\s+(?:предварительным|неофициальным)\s+данным)\b"#

    static func needsContext(_ text: String) -> Bool {
        hasQualification(text) || text.range(of: #"\b(?:не|нет|нельзя|без)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func hasQualification(_ text: String) -> Bool {
        text.range(of: contextPattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func intactHeadline(_ text: String) -> String {
        let full = text.trimmingCharacters(in: CharacterSet(charactersIn: ".! "))
        guard !text.contains("..."), fits(full), !isWeak(full), sentences(full).count == 1 else { return "" }
        return full
    }

    private static let results = ["выпустил", "запустил", "добавил", "открыл", "вышел", "вышла",
        "появил", "получил", "научил", "отменил", "обновил", "изменил", "заменил", "ввел", "ввёл",
        "выяснил", "обнаружил", "нашли", "доказал", "снизил", "сократил", "вырос", "упал",
        "ускорил", "увеличил", "подешевел", "подорожал", "быстрее", "медленнее", "доступен", "доступна"]

    private static func stems(_ text: String) -> Set<Substring> {
        Set(text.lowercased().split { !$0.isLetter }.filter { $0.count >= 4 }.map { $0.prefix(4) }).subtracting(commonStems)
    }

    private static let commonStems: Set<Substring> = [
        "кото", "поче", "заче", "тако", "этот", "этом", "свой", "свои", "новы", "нова", "ново",
        "стал", "было", "буде", "можн", "сего", "пока"
    ]

    /// Заголовок без газетных приёмов: «Котяков: МРОТ вырастет» → «МРОТ вырастет»; без «[Перевод]» и «(видео)».
    static func headline(_ title: String) -> String {
        var value = title.replacingOccurrences(of: #"^\[Перевод\]\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
        // После газетной рубрики обычно идёт само событие.
        if let slashes = value.range(of: " // ") { value = String(value[slashes.upperBound...]) }
        value = value.replacingOccurrences(of: "\\s*\\((видео|фото|опрос|обновлено)\\)", with: "", options: [.regularExpression, .caseInsensitive])
        // Цитата-заголовок: до двух слов с большой буквы и двоеточие — кто сказал, а не что случилось.
        if let colon = value.range(of: ": "),
           value[..<colon.lowerBound].range(of: #"^[А-ЯЁ][а-яё]+(?:ов|ев|ин|ова|ева|ина|ский|ская)$"#, options: .regularExpression) != nil {
            let rest = String(value[colon.upperBound...])
            if words(rest).count >= minWords { value = rest.prefix(1).uppercased() + rest.dropFirst() }
        }
        return value.trimmingCharacters(in: .whitespaces)
    }

    static func fits(_ text: String) -> Bool {
        (minWords...maxWords).contains(words(text).count) && text.count <= maxChars
    }

    /// Канцелярит → разговорный: «является» → «это», «в настоящее время» → «сейчас». Без точки в конце — это реплика.
    static let plainWords: [(String, String)] = [
        ("в настоящее время", "сейчас"), ("на сегодняшний день", "сейчас"), ("представляет собой", "это"),
        ("является", "это"), ("являются", "это"), ("с целью", "чтобы"), ("в рамках", "в"), ("данный", "этот"),
        ("данная", "эта"), ("данное", "это"), ("осуществляет", "делает"), ("осуществлять", "делать"),
        ("необходимо", "нужно"), ("в случае если", "если"), ("на основе", "по"),
    ]

    static func humanize(_ text: String) -> String {
        let text = text.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: #"^\[Перевод\]\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: " ,", with: ",")
        var value = text.trimmingCharacters(in: CharacterSet(charactersIn: ".! "))
        for (formal, plain) in plainWords {
            value = value.replacingOccurrences(of: " \(formal) ", with: " \(plain) ")
        }
        value = value.replacingOccurrences(of: "\u{FE0F}", with: "").trimmingCharacters(in: .whitespaces)
        if value.hasSuffix("."), !value.hasSuffix("..") { value.removeLast() }
        return value
    }

    static let weakStarts = ["когда ", "если ", "чтобы ", "хотя ", "пока ", "после того", "в этой ", "в сегодняшнем ", "сегодня ", "недавно ", "я ", "мы ", "хотелось", "хочется ",
        // Разговорные заходы и куски истории — не суть.
        "ну ", "итак", "так ли", "представ", "давайте", "часть ", "в первой", "в прошлой", "в предыдущей",
        "сначала ", "заодно ", "меня ", "я,", "мы,", "хотел ", "хотела ", "в новом ", "в старом ", "всё ради ", "существует ", "так ", "настало время ", "в блоке ",
        "всё это", "все это", "изначально ", "раньше ", "разбор ", "история о ", "вышла новая версия", "с чего ", "обзор ",
        "как ", "почему ", "зачем ", "что ", "кто ", "где ", "сколько ", "какие ", "тут ", "всё началось", "все началось", "в материале", "разбираем", "рассказываем", "смотрите", "читайте",
        "решил", "«", "\"", "вот ", "и вот",
        // Ссылки на соседний текст: без него непонятно, о ком и о чём.
        "его ", "ее ", "её ", "их ", "им ", "это ", "этот ", "эта ", "эти ", "об этом", "такая ", "такой ", "такие ", "там ",
        "тогда ", "при этом", "однако", "но ", "и ", "а ", "также", "кроме того", "в той", "в таком", "в этом", "мера ",
        "источник", "фото", "—", "–", "- ", "в посте", "даты ", "он ", "она ", "они ", "на это", "за это время", "ждём ", "ждем ", "как тебе", "из них", "или ", "завершим", "продолжаем",
    ]
    /// Рассказ автора о себе и обещания «расскажу» — тоже не суть.
    static let personalWords = ["расскажу", "покажу", "разберу", "давайте", "моих", "мой ", "моя ", "моё ", "мне ", "мою ", "моей ", "моём ", "моем "]
    static let fillers = ["Итак, ", "Короче, ", "Как известно, ", "Теперь ", "В итоге "]

    private static let teasers = [
        "написала о ", "написал о ", "рассказали о ", "рассказал о ", "рассказала о ", "стал известен",
        "вы узнаете", "в этой статье", ": как ", ": почему ", ": зачем ", ": что ", " — как ", " — почему ",
        " — зачем ", " — что ", " — всё", " — видеть,", "подробности в ", "по ссылке"
    ]

    static func isWeak(_ sentence: String) -> Bool {
        let lowered = sentence.lowercased()
        if weakStarts.contains(where: { lowered.hasPrefix($0) }) { return true }
        if lowered.first?.isNumber == true || lowered.contains("…") || lowered.contains("...") || lowered.contains("?") { return true }
        let tokens = lowered.split { !$0.isLetter }
        if !references.isDisjoint(with: tokens) { return true }
        if teasers.contains(where: lowered.contains) { return true }
        if let last = words(lowered).last, ["и", "или", "с", "в", "на", "для", "из", "что", "как", "к", "по", "но"].contains(last) { return true }
        // Строчная буква в начале — кусок, вырванный из середины фразы.
        if sentence.first?.isLowercase == true { return true }
        // Оборванная мысль: «Вновь копаем в самое интересное:», «Поговорим про цвета,».
        if let last = lowered.last, ":,;—".contains(last) { return true }
        if personalWords.contains(where: { lowered.contains($0) }) { return true }
        // Рассказ о себе: «я работаю», «мы сделали» в первой половине предложения.
        let head = lowered.prefix(max(20, lowered.count / 2))
        return [" я ", " мы ", " меня ", " нас "].contains { head.contains($0) }
    }

    private static let references: Set<Substring> = [
        "него", "неё", "нее", "ним", "ними", "них", "ему", "ей", "они", "эти", "этим", "этого", "этом",
        "этой", "эту", "таких", "нашего", "наши", "наш", "нам", "нами", "свой", "своём", "своем"
    ]

    static func dropFiller(_ sentence: String) -> String {
        for filler in fillers where sentence.hasPrefix(filler) {
            let rest = sentence.dropFirst(filler.count)
            return rest.prefix(1).uppercased() + rest.dropFirst()
        }
        return sentence
    }

    static func clean(_ text: String) -> String {
        var value = text.replacingOccurrences(of: #"(?i)(?<![.!?…])(?:<br\s*/?>|</p>)+"#, with: ". ", options: .regularExpression)
        value = value.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        // Telegram и новостные ленты: ссылки, хэштеги, упоминания, эмодзи, служебные хвосты.
        value = value.replacingOccurrences(of: "https?://\\S+", with: " ", options: .regularExpression)
        value = value.replacingOccurrences(of: "[#@][\\w_]+", with: " ", options: .regularExpression)
        value = String(value.unicodeScalars.filter { !($0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x2000)) || $0.value == 0x2014 }.map(Character.init))
        for tail in ["Подробнее:", "Подробнее", "Регистрация по ссылке:", "Читать полностью", "Источник:", "Подписаться"] {
            value = value.replacingOccurrences(of: tail, with: " ")
        }
        value = value.replacingOccurrences(of: "^(Срочно|Молния|Главное|Важно)\\s*[:.!—-]+\\s*", with: "", options: .regularExpression)
        for (entity, char) in ["&nbsp;": " ", "&amp;": "&", "&quot;": "\"", "&laquo;": "«", "&raquo;": "»", "&mdash;": "—", "&#39;": "'", "&lt;": "<", "&gt;": ">"] {
            value = value.replacingOccurrences(of: entity, with: char)
        }
        for tail in ["Читать далее", "Читать дальше", "Read more"] {
            value = value.replacingOccurrences(of: tail, with: "")
        }
        value = value.replacingOccurrences(of: "TL;DR.", with: "")
        value = value.replacingOccurrences(of: "[\u{FE0F}\u{200D}\u{200B}]", with: "", options: .regularExpression)
        value = value.replacingOccurrences(of: "« ", with: "«").replacingOccurrences(of: " »", with: "»")
        // «ё» там, где без неё слово одно и то же («еще» → «ещё»); спорные пары вроде «все/всё» не трогаем.
        value = value.replacingOccurrences(of: "(?<![\\p{L}])еще(?![\\p{L}])", with: "ещё", options: .regularExpression)
        value = value.replacingOccurrences(of: "(?<![\\p{L}])Еще(?![\\p{L}])", with: "Ещё", options: .regularExpression)
        return value.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    static func sentences(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        let chars = Array(text)
        for (index, char) in chars.enumerated() {
            current.append(char)
            let end = ".!?…".contains(char)
            let next = index + 1 < chars.count ? chars[index + 1] : " "
            if end, next == " " || next == "\n" {
                let sentence = current.trimmingCharacters(in: .whitespaces)
                if !sentence.isEmpty { result.append(sentence) }
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { result.append(rest) }
        return result
    }

    static func isIntro(_ sentence: String) -> Bool {
        let lowered = sentence.lowercased()
        return introMarkers.contains { lowered.hasPrefix($0) || lowered.contains("меня зовут") }
            || words(sentence).count < 3
    }

    public static func words(_ text: String) -> [Substring] {
        text.split(whereSeparator: \.isWhitespace)
    }

    public static func clip(_ text: String) -> String {
        let all = words(text)
        return all.count <= maxWords ? all.joined(separator: " ") : all.prefix(maxWords).joined(separator: " ") + "…"
    }
}

/// Источники новостей — только русскоязычные **[решение]**: публичные RSS и открытые Telegram-каналы
/// (веб-версия `t.me/s/…`, без аккаунта и ключей). Запросы не несут никаких данных пользователя.
public enum NewsFeeds {
    public enum Format: Sendable { case rss, telegram }

    public struct Feed: Sendable {
        public let name: String
        public let url: URL
        public let topic: NewsTopic
        public let format: Format
        /// Лента шире темы — берём только статьи по теме.
        public let needsTopicFilter: Bool
        /// Новостная лента: заголовок и есть суть. У статей — суть из анонса.
        public let headlines: Bool

        static func rss(_ name: String, _ url: String, _ topic: NewsTopic, filter: Bool = false, headlines: Bool = false) -> Feed {
            Feed(name: name, url: URL(string: url)!, topic: topic, format: .rss, needsTopicFilter: filter, headlines: headlines)
        }

        /// В Telegram первая строка поста — почти всегда заголовок.
        static func telegram(_ name: String, _ channel: String, _ topic: NewsTopic, filter: Bool = false) -> Feed {
            Feed(name: name, url: URL(string: "https://t.me/s/\(channel)")!, topic: topic, format: .telegram, needsTopicFilter: filter, headlines: true)
        }
    }

    public static let all: [Feed] = [
        // Дизайн — большая часть источников и рассказанного.
        .rss("Хабр · Интерфейсы", "https://habr.com/ru/rss/hubs/ui/articles/", .design),
        .rss("Хабр · Дизайн", "https://habr.com/ru/rss/hubs/design/articles/", .design, filter: true),
        .rss("Хабр · Веб-дизайн", "https://habr.com/ru/rss/hubs/web_design/articles/", .design),
        .rss("Хабр · Юзабилити", "https://habr.com/ru/rss/hubs/usability/articles/", .design),
        .rss("Хабр · Типографика", "https://habr.com/ru/rss/hubs/typography/articles/", .design),
        .rss("Хабр · Доступность", "https://habr.com/ru/rss/hubs/accessibility/articles/", .design),
        .rss("Дизайн-кабак", "https://designpub.ru/feed", .design),
        .rss("Sostav", "https://www.sostav.ru/rss", .design, filter: true, headlines: true),
        .rss("Cossa", "https://www.cossa.ru/rss/", .design, filter: true, headlines: true),
        .telegram("UX Notes", "uxnotes", .design),
        .telegram("Figma", "figma_ru", .design),
        .telegram("Ozon Design", "ozondesign", .design, filter: true),
        // ИТ.
        .rss("Хабр · Новости", "https://habr.com/ru/rss/news/", .it, headlines: true),
        .rss("3DNews", "https://3dnews.ru/news/rss/", .it, headlines: true),
        .rss("iXBT", "https://www.ixbt.com/export/news.rss", .it, headlines: true),
        .telegram("Техномедиа", "techmedia", .it),
        // Экономика.
        .rss("Ведомости · Экономика", "https://www.vedomosti.ru/rss/rubric/economics", .economy, headlines: true),
        .rss("Коммерсантъ · Экономика", "https://www.kommersant.ru/RSS/section-economics.xml", .economy, headlines: true),
        .telegram("The Bell", "thebell_io", .economy),
        // Наука.
        .rss("N + 1", "https://nplus1.ru/rss", .science, headlines: true),
        .rss("Naked Science", "https://naked-science.ru/feed", .science, headlines: true),
        .rss("Популярная механика", "https://www.popmech.ru/out/public-all.xml", .science, headlines: true),
        // Искусство и архитектура — ближе всего к дизайну.
        .rss("The Art Newspaper", "https://www.theartnewspaper.ru/rss/", .art, headlines: true),
        .telegram("Archi.ru", "archi_ru", .art),
        .telegram("Эрмитаж", "hermitage_museum", .art),
        .telegram("Музей «Гараж»", "garagemca", .art),
        // Игры.
        .rss("StopGame", "https://stopgame.ru/rss/rss_news.xml", .games, headlines: true),
        .rss("Игромания", "https://www.igromania.ru/rss/news.rss", .games, headlines: true),
        .telegram("DTF", "dtfru", .games),
        // Космос.
        .rss("Хабр · Астрономия", "https://habr.com/ru/rss/hubs/astronomy/articles/", .space),
        .telegram("Роскосмос", "roscosmos_gk", .space),
        .telegram("astronomy.ru", "astronomy_ru", .space),
    ]

    static let topicWords = [
        "дизайн", "интерфейс", "ux", "ui", "макет", "figma", "фигм", "типограф", "шрифт", "логотип", "бренд",
        "иконк", "экран", "прототип", "пользовател", "верстк", "анимац", "визуал", "цвет", "кнопк", "айдентик",
        "иллюстрац", "упаковк", "редизайн",
    ]

    public static func isOnTopic(_ item: NewsItem) -> Bool {
        let text = (item.title + " " + item.gist).lowercased()
        return topicWords.contains { text.contains($0) }
    }

    /// Реклама, курсы, вакансии и подборки — не новость.
    static let promoWords = [
        "вебинар", "курс ", "курсы", "скидк", "промокод", "ваканси", "розыгрыш", "реклам", "партнёрск", "партнерск",
        "дайджест", "регистрац", "интенсив", "марафон", "мы ищем", "в команду", "erid", "повышение цены",
        // Викторины и тесты на внимательность.
        "сможете ли", "ответ раскроет", "головоломк", "проверьте себя", "только гений", "найдите ", "тест:", "тест на",
        "попробуйте найти", "отличия между", "челлендж", "тест-",
    ]

    public static func isPromo(_ item: NewsItem) -> Bool {
        let text = (item.title + " " + item.gist).lowercased()
        return promoWords.contains { text.contains($0) }
    }

    /// Тяжёлые темы маскот не пересказывает: он для настроения, а не для тревоги.
    static let grimWords = [
        "погиб", "убит", "убий", "смерт", "умер", "теракт", "взрыв", "атак", "обстрел", "ракет", "беспилотник", "дрон",
        "войн", "сво ", "всу", "мобилиз", "катастроф", "крушени", "пострадав", "жертв", "заложник", "насили", "задержан",
        "арест", "приговор", "санкци", "суд ", "суда ", "судом", "взыскан", "иск ", "иску ", "удар", "путин", "кремл", "допрос", "уголовн", "обыск", "силовик",
        // 18+ — не для облачка поверх рабочего стола.
        "секс", "эрот", "порн",
    ]

    public static func isGrim(_ item: NewsItem) -> Bool {
        let text = " " + (item.title + " " + item.gist).lowercased() + " "
        return grimWords.contains { text.contains($0) }
    }

    public static func filter(_ items: [NewsItem], feed: Feed) -> [NewsItem] {
        (feed.needsTopicFilter ? items.filter(isOnTopic) : items).filter(\.isTellable)
    }

    public static func parse(_ data: Data, feed: Feed) -> [NewsItem] {
        switch feed.format {
        case .rss: FeedParser.parse(data, source: feed.name, topic: feed.topic, headlines: feed.headlines)
        case .telegram: TelegramParser.parse(data, source: feed.name, topic: feed.topic)
        }
    }
}

/// Открытый Telegram-канал (`t.me/s/канал`) → новости. Заголовок — первая строка поста, суть — из всего текста.
public enum TelegramParser {
    public static func parse(_ data: Data, source: String, topic: NewsTopic) -> [NewsItem] {
        guard let html = String(data: data, encoding: .utf8) else { return [] }
        var items: [NewsItem] = []
        // Каждый пост — блок `tgme_widget_message` с `data-post="канал/123"`.
        for block in html.components(separatedBy: "tgme_widget_message_wrap").dropFirst() {
            guard
                let post = capture(block, #"data-post="([^"]+)""#),
                let raw = capture(block, #"tgme_widget_message_text[^>]*>([\s\S]*?)</div>"#)
            else { continue }
            let text = NewsGist.clean(raw)
            let firstLine = raw.components(separatedBy: "<br").first.map(NewsGist.clean) ?? text
            guard NewsGist.words(text).count >= NewsGist.minWords else { continue }
            let title = firstLine.isEmpty ? (NewsGist.sentences(text).first ?? text) : firstLine
            let rest = text.hasPrefix(firstLine) ? String(text.dropFirst(firstLine.count)) : text
            let date = capture(block, #"datetime="([^"]+)""#).flatMap(FeedParser.date)
            items.append(NewsItem(
                title: NewsGist.clip(title), link: "https://t.me/\(post)", source: source, date: date,
                gist: NewsGist.make(title: title, description: rest, preferTitle: true), topic: topic
            ))
        }
        return Array(items.suffix(FeedParser.maxItems))
    }

    static func capture(_ text: String, _ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}

/// RSS 2.0 и Atom → новости. Берём только заголовок, ссылку и дату.
public final class FeedParser: NSObject, XMLParserDelegate {
    public static let maxItems = 30

    private let source: String
    private let topic: NewsTopic
    private let headlines: Bool
    private var items: [NewsItem] = []
    private var inItem = false
    private var element = ""
    private var title = ""
    private var link = ""
    private var dateText = ""
    private var summary = ""

    private init(source: String, topic: NewsTopic, headlines: Bool) {
        self.source = source
        self.topic = topic
        self.headlines = headlines
    }

    public static func parse(_ data: Data, source: String, topic: NewsTopic = .design, headlines: Bool = false) -> [NewsItem] {
        let delegate = FeedParser(source: source, topic: topic, headlines: headlines)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.items
    }

    public func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "item" || name == "entry" {
            inItem = true
            title = ""
            link = ""
            dateText = ""
            summary = ""
        }
        element = name
        // Atom: <link href="…" rel="alternate"/>.
        if inItem, name == "link", let href = attributes["href"], link.isEmpty, (attributes["rel"] ?? "alternate") == "alternate" {
            link = href
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inItem else { return }
        switch element {
        case "title": title += string
        case "link": link += string
        case "pubDate", "published", "updated", "dc:date": if dateText.isEmpty || element == "pubDate" { dateText += string }
        case "description", "summary", "content:encoded", "content": if summary.count < 4000 { summary += string }
        default: break
        }
    }

    public func parser(_ parser: XMLParser, foundCDATA block: Data) {
        guard inItem, let text = String(data: block, encoding: .utf8) else { return }
        switch element {
        case "title": title += text
        case "description", "summary", "content:encoded", "content": if summary.count < 4000 { summary += text }
        default: break
        }
    }

    public func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "item" || name == "entry" {
            inItem = false
            let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            let cleanLink = link.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanTitle.isEmpty, cleanLink.hasPrefix("http") {
                items.append(NewsItem(
                    title: cleanTitle, link: cleanLink, source: source, date: Self.date(dateText),
                    gist: NewsGist.make(title: cleanTitle, description: summary, preferTitle: headlines), topic: topic
                ))
            }
            if items.count >= Self.maxItems { parser.abortParsing() }
        }
        element = ""
    }

    static func date(_ text: String) -> Date? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if let iso = ISO8601DateFormatter().date(from: value) { return iso }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let iso = fractional.date(from: value) { return iso }
        let rfc = DateFormatter()
        rfc.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, d MMM yyyy HH:mm:ss Z"] {
            rfc.dateFormat = format
            if let date = rfc.date(from: value) { return date }
        }
        return nil
    }
}

/// Какие новости уже показаны (локально) и какую рассказать следующей.
public struct NewsDesk: Sendable, Codable {
    public static let maxAge: TimeInterval = 3 * 86_400
    public static let seenLimit = 500

    public private(set) var seen: [String] = []
    public private(set) var items: [NewsItem] = []
    // Старый кеш хранит заголовок без анонса: повторить проверку можно только после загрузки ленты.
    private var summariesChecked: Bool?
    /// Вкус **[решение]**: что ты открываешь и что бесит — очки тем («topic:it») и источников («source:Хабр»).
    /// Опционально: старый `news.json` без вкуса читается как есть.
    private var tasteScores: [String: Double]?

    public init() {}

    // MARK: - Вкус

    public enum Verdict: Sendable {
        /// Открыл статью кликом.
        case opened
        case liked
        case disliked

        var delta: Double {
            switch self {
            case .opened, .liked: 1
            case .disliked: -2
            }
        }
    }

    public static let tasteRange: ClosedRange<Double> = -6...10

    public mutating func record(_ verdict: Verdict, for item: NewsItem) {
        var scores = tasteScores ?? [:]
        for key in Self.tasteKeys(item) {
            scores[key] = min(Self.tasteRange.upperBound, max(Self.tasteRange.lowerBound, scores[key, default: 0] + verdict.delta))
        }
        tasteScores = scores
    }

    public func score(topic: NewsTopic) -> Double {
        tasteScores?["topic:\(topic.rawValue)"] ?? 0
    }

    public func score(source: String) -> Double {
        tasteScores?["source:\(source)"] ?? 0
    }

    /// Насколько чаще звучит тема: 5 открытых статей — в 2.5 раза, два «бесит» — в 5 раз реже, но не никогда.
    public static func weight(_ score: Double) -> Double {
        min(4, max(0.2, 1 + 0.3 * score))
    }

    /// Источник, набравший два «бесит» сверх открытого, — молчит, пока есть другие.
    public static let mutedSourceScore = -4.0

    static func tasteKeys(_ item: NewsItem) -> [String] {
        ["topic:\(item.topic.rawValue)", "source:\(item.source)"]
    }

    /// Одна статья из двух лент — одна новость; одна история из двух изданий («МРОТ вырастет…») — тоже.
    public mutating func update(_ fresh: [NewsItem]) {
        summariesChecked = true
        var links: Set<String> = []
        var kept: [NewsItem] = []
        for item in fresh where links.insert(item.link).inserted {
            if !kept.contains(where: { Self.sameStory($0, item) }) { kept.append(item) }
        }
        items = kept
    }

    /// Похожие сути: больше половины значимых слов (по основе, без окончаний) совпадает.
    public static func sameStory(_ a: NewsItem, _ b: NewsItem) -> Bool {
        func stems(_ item: NewsItem) -> Set<Substring> {
            Set(NewsGist.words(item.gist.lowercased()).map { $0.filter { $0.isLetter || $0.isNumber } }
                .filter { $0.count > 3 }.map { $0.prefix(5) })
        }
        let x = stems(a), y = stems(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return Double(x.intersection(y).count) / Double(min(x.count, y.count)) > 0.5
    }

    /// Свежие (до трёх дней) и ещё не показанные; новые сначала.
    public func available(now: Date) -> [NewsItem] {
        let seenSet = Set(seen)
        return items
            .filter { !seenSet.contains($0.link) && ($0.date.map { now.timeIntervalSince($0) < Self.maxAge } ?? false) }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    /// Доля дизайна среди рассказанного **[решение]**: остальное — ИТ, экономика, наука по очереди.
    public static let designShare = 0.65

    /// Взять следующую новость и запомнить как показанную. Тема: дизайн с вероятностью `designShare`
    /// (`roll` — случайное 0…1), иначе другая тема — не та, что была последней, по вкусу: чем чаще
    /// открываешь тему, тем вероятнее она (`pick` — случайное 0…1). Источники чередуются; надоевший молчит.
    /// `resting` — выходной: рабочие темы (ИТ, экономика) молчат, пока есть другие.
    public mutating func take(
        now: Date, lastSource: String? = nil, lastTopic: NewsTopic? = nil, resting: Bool = false,
        roll: Double = .random(in: 0..<1), pick: Double = .random(in: 0..<1)
    ) -> NewsItem? {
        let everything = available(now: now)
        let light = everything.filter { !NewsTopic.workTopics.contains($0.topic) }
        let all = resting && !light.isEmpty ? light : everything
        let liked = all.filter { score(source: $0.source) > Self.mutedSourceScore }
        let fresh = liked.isEmpty ? all : liked
        let design = fresh.filter { $0.topic == .design }
        let others = fresh.filter { $0.topic != .design }
        let preferred = others.filter { $0.topic != lastTopic }
        let pool: [NewsItem] = if roll < Self.designShare, !design.isEmpty {
            design
        } else if !preferred.isEmpty {
            byTaste(preferred, pick: pick)
        } else if !others.isEmpty {
            others
        } else {
            design
        }
        guard let item = pool.first(where: { $0.source != lastSource }) ?? pool.first else { return nil }
        seen.append(item.link)
        if seen.count > Self.seenLimit { seen.removeFirst(seen.count - Self.seenLimit) }
        return item
    }

    /// Новости одной темы, выбранной по весам вкуса; порядок внутри темы сохраняется (новые сначала).
    func byTaste(_ items: [NewsItem], pick: Double) -> [NewsItem] {
        var topics: [NewsTopic] = []
        for item in items where !topics.contains(item.topic) { topics.append(item.topic) }
        let weights = topics.map { Self.weight(score(topic: $0)) }
        var target = pick * weights.reduce(0, +)
        for (topic, weight) in zip(topics, weights) {
            target -= weight
            if target < 0 { return items.filter { $0.topic == topic } }
        }
        return items.filter { $0.topic == topics.last }
    }

    public static var defaultURL: URL {
        PulsePaths.supportDirectory.appending(path: "news.json")
    }

    public static func load(from url: URL = defaultURL) -> NewsDesk {
        guard let data = try? Data(contentsOf: url), var desk = try? JSONDecoder().decode(NewsDesk.self, from: data) else {
            return NewsDesk()
        }
        let checked = desk.summariesChecked == true
        desk.items.removeAll {
            !$0.isTellable || (NewsGist.needsContext($0.title) &&
                (!checked || $0.gist != NewsGist.intactHeadline(NewsGist.clean($0.title))))
        }
        return desk
    }

    public func save(to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
