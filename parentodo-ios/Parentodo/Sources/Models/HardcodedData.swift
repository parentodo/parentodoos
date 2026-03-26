import Foundation

// MARK: - Child Model

struct Child: Identifiable {
    let id = UUID()
    var name: String
    var birthday: String
    var gender: Gender
    var avatarStyle: AvatarStyle

    enum Gender: String, CaseIterable {
        case male = "男の子"
        case unknown = "不明"
        case female = "女の子"
    }

    enum AvatarStyle: String, Equatable {
        case baby       // 赤ちゃん (white hood)
        case toddlerBoy // 男の子 (blue outfit, brown hair)
        case toddlerGirl // 女の子 (yellow hat)
    }
}

// MARK: - Todo Item

struct TodoItem: Identifiable {
    let id = UUID()
    var title: String
    var timeCategory: TimeCategory
    var label: String?
    var assignee: String?
    var isCompleted: Bool = false
    var repeatOption: String?
    var reminder: String?
    var dateString: String?   // e.g. "10/16 水"
    var timeString: String?   // e.g. "8:30"
    var hasCalendarSync: Bool = false
}

// MARK: - Time Category

enum TimeCategory: String, CaseIterable, Identifiable {
    case reschedule = "リスケ"
    case today = "今日"
    case tomorrow = "明日"
    case thisWeek = "今週"
    case nextWeek = "来週"
    case thisMonth = "今月"
    case nextMonth = "来月"
    case thisYear = "今年"
    case future = "将来"

    var id: String { rawValue }

    var displayName: String { rawValue }

    var dateLabel: String? {
        switch self {
        case .today: return "10/16 水"
        case .tomorrow: return "10/17 木"
        default: return nil
        }
    }
}

// MARK: - Todo Set (Plan Container)

struct TodoSet: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var subtitle: String
    var description: String
    var items: [TodoSetItem]
    var icon: String
    var imageAssetName: String?

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct TodoSetItem: Identifiable {
    let id = UUID()
    var title: String
    var period: String
}

// MARK: - Family Member

struct FamilyMember: Identifiable {
    let id = UUID()
    var name: String
    var role: FamilyRole
    var avatarStyle: FamilyAvatarStyle

    enum FamilyRole: String {
        case mama = "ママ"
        case papa = "パパ"
        case child = "子供"
    }

    enum FamilyAvatarStyle: Equatable {
        case mama   // 엄마 - warm brown hair, gentle face
        case papa   // 아빠 - short dark hair
        case baby   // 아기 - white hood
        case toddlerBoy  // 남아 - blue outfit
        case toddlerGirl // 여아 - yellow hat
    }
}

// MARK: - Statistics Models

struct MemberStat {
    let name: String
    let completed: Int
    let total: Int
}

// MARK: - Hardcoded Data

enum HardcodedData {

    // MARK: - Children

    static let children: [Child] = [
        Child(name: "ゆう", birthday: "2024/03/15", gender: .male, avatarStyle: .toddlerBoy),
        Child(name: "あき", birthday: "2025/08/20", gender: .female, avatarStyle: .baby)
    ]

    // MARK: - Family Members

    static let adultFamilyMembers: [FamilyMember] = familyMembers.filter { $0.role != .child }

    static let familyMembers: [FamilyMember] = [
        // Figma order: children first, then parents
        FamilyMember(name: "ゆう", role: .child, avatarStyle: .toddlerBoy),
        FamilyMember(name: "あき", role: .child, avatarStyle: .baby),
        FamilyMember(name: "こうたろう", role: .child, avatarStyle: .toddlerGirl),
        FamilyMember(name: "ママ", role: .mama, avatarStyle: .mama),
        FamilyMember(name: "パパ", role: .papa, avatarStyle: .papa)
    ]

    // MARK: - Todo Sets

    static let todoSets: [TodoSet] = [
        TodoSet(
            title: "妊婦健診",
            subtitle: "妊娠中の健診スケジュール",
            description: "妊娠初期から出産までの健診スケジュールをまとめました。時期ごとの検査内容を確認できます。",
            items: [
                TodoSetItem(title: "初回健診", period: "妊娠8週"),
                TodoSetItem(title: "血液検査", period: "妊娠10週"),
                TodoSetItem(title: "超音波検査", period: "妊娠12週"),
                TodoSetItem(title: "妊婦健診（2回目）", period: "妊娠16週"),
                TodoSetItem(title: "性別確認", period: "妊娠20週")
            ],
            icon: "stethoscope",
            imageAssetName: "todoset_prenatal"
        ),
        TodoSet(
            title: "出産準備",
            subtitle: "出産前の準備チェックリスト",
            description: "赤ちゃんを迎える準備は万全ですか？ベビー用品の購入から入院準備まで、やることを一覧にしました。",
            items: [
                TodoSetItem(title: "ベビーベッド購入", period: "妊娠28週まで"),
                TodoSetItem(title: "入院バッグ準備", period: "妊娠36週まで"),
                TodoSetItem(title: "チャイルドシート設置", period: "妊娠37週まで"),
                TodoSetItem(title: "産院への道確認", period: "妊娠38週まで")
            ],
            icon: "bag.fill",
            imageAssetName: "todoset_birth_prep"
        ),
        TodoSet(
            title: "出産後のうつ管理",
            subtitle: "産後のメンタルケア",
            description: "産後うつは誰にでも起こりえます。毎日の気分チェックや相談窓口の確認など、ケアのポイントをまとめました。",
            items: [
                TodoSetItem(title: "気分チェック", period: "毎日"),
                TodoSetItem(title: "睡眠記録", period: "毎日"),
                TodoSetItem(title: "相談窓口確認", period: "出産後1週"),
                TodoSetItem(title: "産後健診", period: "出産後1ヶ月")
            ],
            icon: "heart.fill",
            imageAssetName: "todoset_postpartum"
        ),
        TodoSet(
            title: "予防接種",
            subtitle: "お子さまの予防接種スケジュール",
            description: "生後2ヶ月から始まる予防接種のスケジュールです。接種時期を逃さないようチェックしましょう。",
            items: [
                TodoSetItem(title: "B型肝炎（1回目）", period: "生後2ヶ月"),
                TodoSetItem(title: "ロタウイルス（1回目）", period: "生後2ヶ月"),
                TodoSetItem(title: "ヒブ（1回目）", period: "生後2ヶ月"),
                TodoSetItem(title: "小児用肺炎球菌（1回目）", period: "生後2ヶ月"),
                TodoSetItem(title: "四種混合（1回目）", period: "生後3ヶ月"),
                TodoSetItem(title: "BCG", period: "生後5ヶ月")
            ],
            icon: "syringe",
            imageAssetName: "todoset_vaccination"
        ),
        TodoSet(
            title: "出産後の行政手続き",
            subtitle: "届出・申請の期限管理",
            description: "出生届、健康保険、児童手当など、出産後に必要な行政手続きをまとめました。",
            items: [
                TodoSetItem(title: "出生届", period: "出産後14日以内"),
                TodoSetItem(title: "健康保険加入", period: "出産後すぐ"),
                TodoSetItem(title: "児童手当申請", period: "出産後15日以内")
            ],
            icon: "doc.text.fill",
            imageAssetName: nil
        ),
        TodoSet(
            title: "出産後のダイエット",
            subtitle: "産後の体調回復プラン",
            description: "産後の体調回復と健康的なダイエットのスケジュールです。",
            items: [
                TodoSetItem(title: "産後体操開始", period: "産後1ヶ月"),
                TodoSetItem(title: "骨盤ベルト使用", period: "産後すぐ")
            ],
            icon: "figure.walk",
            imageAssetName: nil
        ),
        TodoSet(
            title: "子供の記念日",
            subtitle: "大切な記念日リスト",
            description: "お食い初め、初節句、誕生日など、子供の成長に合わせた記念日をまとめました。",
            items: [
                TodoSetItem(title: "お食い初め", period: "生後100日"),
                TodoSetItem(title: "初節句", period: "生後初の節句"),
                TodoSetItem(title: "1歳誕生日", period: "1歳")
            ],
            icon: "gift.fill",
            imageAssetName: nil
        ),
        TodoSet(
            title: "離乳食",
            subtitle: "月齢別の離乳食ガイド",
            description: "生後5ヶ月からの離乳食スケジュール。初期・中期・後期の進め方をガイドします。",
            items: [
                TodoSetItem(title: "離乳食開始（10倍粥）", period: "生後5ヶ月"),
                TodoSetItem(title: "野菜ペースト開始", period: "生後6ヶ月"),
                TodoSetItem(title: "タンパク質開始", period: "生後7ヶ月")
            ],
            icon: "fork.knife",
            imageAssetName: nil
        ),
        TodoSet(
            title: "育児用品",
            subtitle: "必要なベビー用品リスト",
            description: "新生児期から必要になる育児用品のチェックリストです。",
            items: [
                TodoSetItem(title: "ベビーカー", period: "出産前"),
                TodoSetItem(title: "抱っこ紐", period: "生後1ヶ月"),
                TodoSetItem(title: "ベビーバス", period: "出産前")
            ],
            icon: "cart.fill",
            imageAssetName: nil
        ),
        TodoSet(
            title: "通園準備",
            subtitle: "保育園・幼稚園の準備",
            description: "入園に必要な持ち物や手続きのチェックリストです。",
            items: [
                TodoSetItem(title: "入園申し込み", period: "入園前年の秋"),
                TodoSetItem(title: "制服購入", period: "入園2ヶ月前"),
                TodoSetItem(title: "名前つけ", period: "入園1ヶ月前")
            ],
            icon: "building.2.fill",
            imageAssetName: nil
        ),
        TodoSet(
            title: "小学校の入学準備",
            subtitle: "入学前の準備リスト",
            description: "ランドセル購入から学用品の準備まで、小学校入学に必要なことをまとめました。",
            items: [
                TodoSetItem(title: "ランドセル購入", period: "年長の夏"),
                TodoSetItem(title: "学用品購入", period: "入学2ヶ月前"),
                TodoSetItem(title: "通学路確認", period: "入学1ヶ月前")
            ],
            icon: "backpack.fill",
            imageAssetName: nil
        ),
        TodoSet(
            title: "七五三の準備",
            subtitle: "七五三のお祝い準備",
            description: "着物の手配から写真撮影の予約まで、七五三の準備をまとめました。",
            items: [
                TodoSetItem(title: "着物レンタル予約", period: "3ヶ月前"),
                TodoSetItem(title: "写真スタジオ予約", period: "2ヶ月前"),
                TodoSetItem(title: "神社予約", period: "1ヶ月前")
            ],
            icon: "sparkles",
            imageAssetName: nil
        )
    ]

    // MARK: - Active Todo Sets (for Settings display)

    static let activeTodoSets: [TodoSet] = todoSets.filter {
        ["出産準備", "出産後のうつ管理", "予防接種"].contains($0.title)
    }

    // MARK: - Sample Todos

    static let sampleTodos: [TodoItem] = [
        // リスケ items
        TodoItem(title: "ミルクの在庫確認", timeCategory: .reschedule, label: "買い物", assignee: "パパ"),
        TodoItem(title: "ゆうの寝かしつけルーティン見直し", timeCategory: .reschedule, assignee: "ママ"),
        TodoItem(title: "保険の見直し", timeCategory: .reschedule, assignee: "パパ"),
        TodoItem(title: "離乳食レシピ調べ", timeCategory: .reschedule, label: "離乳食", assignee: "ママ"),
        TodoItem(title: "チャイルドシート掃除", timeCategory: .reschedule, assignee: "パパ"),
        TodoItem(title: "写真バックアップ", timeCategory: .reschedule),
        TodoItem(title: "おもちゃ片付け", timeCategory: .reschedule, assignee: "ママ"),
        TodoItem(title: "哺乳瓶消毒", timeCategory: .reschedule, assignee: "パパ"),
        TodoItem(title: "ベビー服洗濯", timeCategory: .reschedule, assignee: "ママ"),
        // 今日
        TodoItem(title: "入園説明会", timeCategory: .today, assignee: "ママ", timeString: "8:30"),
        TodoItem(title: "会議", timeCategory: .today, assignee: "パパ", timeString: "8:30"),
        TodoItem(title: "授業参観", timeCategory: .today, assignee: "ママ", hasCalendarSync: true),
        // 明日
        TodoItem(title: "会議", timeCategory: .tomorrow, assignee: "パパ", timeString: "8:30"),
        // 今週
        TodoItem(title: "授業参観", timeCategory: .thisWeek, assignee: "ママ", dateString: "10.16 水", timeString: "8:30"),
        TodoItem(title: "公園で遊ぶ", timeCategory: .thisWeek, assignee: "パパ"),
        TodoItem(title: "ベビー服の整理", timeCategory: .thisWeek, assignee: "ママ"),
        // 来週
        TodoItem(title: "あきの3ヶ月健診", timeCategory: .nextWeek, label: "健診", assignee: "ママ"),
        // 今月
        TodoItem(title: "写真整理", timeCategory: .thisMonth),
        // 来月
        TodoItem(title: "保育園見学", timeCategory: .nextMonth, assignee: "パパ"),
        // 今年
        TodoItem(title: "パスポート申請", timeCategory: .thisYear),
        // 将来
        TodoItem(title: "七五三の準備", timeCategory: .future)
    ]

    // MARK: - Statistics

    static let totalTodos = 159
    static let completedTodos = 34
    static let deletedTodos = 8
    static var completionPercentage: Int { completedTodos * 100 / totalTodos }

    static let memberStats: [MemberStat] = [
        // Figma order: children first, then parents
        MemberStat(name: "ゆう", completed: 34, total: 159),
        MemberStat(name: "あき", completed: 34, total: 159),
        MemberStat(name: "こうたろう", completed: 34, total: 159),
        MemberStat(name: "ママ", completed: 20, total: 85),
        MemberStat(name: "パパ", completed: 14, total: 74)
    ]

    // MARK: - Avatar helper

    static func avatarStyleForAssignee(_ name: String?) -> FamilyMember.FamilyAvatarStyle {
        guard let name else { return .baby }
        switch name {
        case "ママ": return .mama
        case "パパ": return .papa
        case "ゆう": return .toddlerBoy
        case "あき": return .baby
        case "こうたろう": return .toddlerGirl
        default: return .baby
        }
    }
}
