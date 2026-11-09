import Foundation

enum FuzzyTodoVocabulary {
    static let monthOffsets: [(tokens: [String], offset: Int)] = [
        (["다음 달", "다음달", "담달", "내달",
          "来月の", "来月に", "来月", "らいげつ",
          "next month", "the following month"], 1),
        (["이번 달", "이번달", "이달",
          "今月の", "今月に", "今月", "こんげつ",
          "this month", "the current month"], 0),
        (["지난 달", "지난달", "저번 달",
          "先月の", "先月に", "先月", "せんげつ",
          "last month", "the previous month"], -1)
    ]

    static let portions: [(tokens: [String], portion: TodoDateSelection.Portion)] = [
        (["하순", "월말", "말경", "말쯤", "후반",
          "下旬に", "下旬の", "月末に", "下旬", "月末"], .late),
        (["초순", "상순", "초반",
          "上旬に", "上旬の", "月初に", "上旬", "月初", "月頭"], .early),
        (["중순", "중반",
          "中旬に", "中旬の", "中旬", "中頃"], .mid)
    ]

    static let barePortions: [(token: String, portion: TodoDateSelection.Portion)] = [
        ("초", .early),
        ("중", .mid),
        ("말", .late)
    ]

    static let englishPortions: [(tokens: [String], portion: TodoDateSelection.Portion)] = [
        (["the latter half of", "the end of", "end of", "late"], .late),
        (["the beginning of", "beginning of", "the start of", "start of",
          "the first half of", "early"], .early),
        (["the middle of", "middle of", "mid"], .mid)
    ]

    static let englishMonthPhrases: [String] = [
        "next month", "the following month", "this month", "the current month",
        "last month", "the previous month"
    ]

    static let yearOffsets: [(tokens: [String], offset: Int)] = [
        (["내년", "来年の", "来年に", "来年", "らいねん", "next year", "the coming year"], 1),
        (["올해", "今年の", "今年", "ことし", "this year", "the current year"], 0),
        (["작년", "지난해", "去年の", "去年", "きょねん", "last year", "the previous year"], -1)
    ]

    static let weeks: [(tokens: [String], kind: TodoDateSelection.Kind)] = [
        (["다음 주", "다음주", "담주",
          "来週の", "来週に", "来週", "らいしゅう",
          "next week", "the coming week"], .nextWeek),
        (["이번 주", "이번주",
          "今週の", "今週に", "今週", "こんしゅう",
          "this week", "the current week"], .thisWeek)
    ]

    static let koreanMonthNumbers: [(token: String, month: Int)] = [
        ("일월", 1), ("이월", 2), ("삼월", 3), ("사월", 4), ("오월", 5),
        ("유월", 6), ("칠월", 7), ("팔월", 8), ("구월", 9), ("시월", 10),
        ("십일월", 11), ("십이월", 12)
    ]

    static let monthNames: [(token: String, month: Int)] = [
        ("january", 1), ("february", 2), ("march", 3), ("april", 4),
        ("june", 6), ("july", 7), ("august", 8), ("september", 9),
        ("october", 10), ("november", 11), ("december", 12)
    ]

    static let commandPhrases: [String] = [
        "해 주세요", "해줘", "해 줘",
        "일정 잡아줘", "일정 등록해줘", "일정 추가해줘", "일정 만들어줘",
        "등록해줘", "추가해줘", "잡아줘", "만들어줘", "할 일 추가", "투두 추가",
        "add to my list", "add a reminder", "remind me"
    ]

    static let leadingParticles: [String] = [
        "경에는", "경에", "경", "쯤에는", "쯤에", "쯤", "무렵에는", "무렵에", "무렵",
        "에는", "에", "까지", "부터", "으로", "로",
        "in", "on", "at", "the", "of", "for"
    ]

    static let trailingParticles: [String] = ["에는", "에"]
    static let englishTrailingWords: [String] = ["in", "on", "at", "for"]
    static let trailingNoiseWords: [String] = ["일정", "스케줄", "할 일"]

    static let koreanParticleFollowers: Set<Character> = [
        "에", "는", "은", "도", "만", "까", "부", "로", "으", "의", "이", "쯤", "경", "무"
    ]
}
