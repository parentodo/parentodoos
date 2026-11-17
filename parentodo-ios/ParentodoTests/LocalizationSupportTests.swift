import Foundation
import Testing
@testable import Parentodo

@Suite("Localization support")
struct LocalizationSupportTests {
    @Test("schedule localization keys keep required format contracts")
    func scheduleLocalizationFormatContracts() {
        let missingSentinel = "__missing_localization__"
        let title = "Vaccination"
        let period = "1 week"
        let direction = "later"

        let confirmationTemplate = AppStrings.guides("schedule.shift.confirm",
            defaultValue: missingSentinel
        )
        #expect(confirmationTemplate != missingSentinel)
        let confirmationText = String(format: confirmationTemplate, title, period, direction)
        #expect(confirmationText.contains(title))
        #expect(confirmationText.contains(period))
        #expect(confirmationText.contains(direction))

        let periodKeys = [
            "schedule.period.day",
            "schedule.period.days",
            "schedule.period.week",
            "schedule.period.weeks"
        ]
        for key in periodKeys {
            let template = AppStrings.guides(key, defaultValue: missingSentinel)
            #expect(template != missingSentinel)
            #expect(String(format: template, 2).contains("2"))
        }
    }

    @Test(
        "schedule arrow labels put the step amount where each language reads it",
        arguments: [
            ("en", "1 week earlier", "1 week later"),
            ("ko", "1주 이전", "1주 이후"),
            ("ja", "1週前", "1週後")
        ]
    )
    func scheduleArrowLabelWordOrder(language: String, earlier: String, later: String) throws {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))
        func text(_ key: String) -> String {
            bundle.localizedString(forKey: key, value: "__missing__", table: "Guides")
        }
        let amount = text("schedule.step.week")
        #expect(String(format: text("schedule.accessibility.earlier"), amount) == earlier)
        #expect(String(format: text("schedule.accessibility.later"), amount) == later)
    }

    @Test("the arrow label is the localized format, not two strings joined in English order")
    @MainActor
    func scheduleArrowLabelUsesFormat() {
        let amount = "1 week"
        #expect(ScheduleStepperRow.arrowAccessibilityLabel(amount: amount, later: false) == String(
            format: AppStrings.guides("schedule.accessibility.earlier", defaultValue: "__missing__"), amount
        ))
        #expect(ScheduleStepperRow.arrowAccessibilityLabel(amount: amount, later: true) == String(
            format: AppStrings.guides("schedule.accessibility.later", defaultValue: "__missing__"), amount
        ))
    }

    @Test("resolver uses language-region, language, English, then legacy fallback")
    func resolverFallbackOrder() {
        let values = [
            "en": "English",
            "ja": "Japanese",
            "ja-JP": "Japanese Region",
            "ko": "Korean",
            "ko-KR": "Korean Region"
        ]

        #expect(
            LocalizedTextResolver.resolve(
                values,
                fallback: "Legacy",
                locale: Locale(identifier: "ko_KR")
            ) == "Korean Region"
        )
        #expect(
            LocalizedTextResolver.resolve(
                ["ko": "Korean"],
                fallback: "Legacy",
                locale: Locale(identifier: "ko_KR")
            ) == "Korean"
        )
        #expect(
            LocalizedTextResolver.resolve(
                values,
                fallback: "Legacy",
                locale: Locale(identifier: "ja_JP")
            ) == "Japanese Region"
        )
        #expect(
            LocalizedTextResolver.resolve(
                ["ja": "Japanese"],
                fallback: "Legacy",
                locale: Locale(identifier: "ja_JP")
            ) == "Japanese"
        )
        #expect(
            LocalizedTextResolver.resolve(
                ["en": "English"],
                fallback: "Legacy",
                locale: Locale(identifier: "fr_FR")
            ) == "English"
        )
        #expect(
            LocalizedTextResolver.resolve(
                ["ko": "", "en": ""],
                fallback: "Legacy",
                locale: Locale(identifier: "fr_FR")
            ) == "Legacy"
        )
        #expect(
            LocalizedTextResolver.resolve(nil, fallback: "Legacy", locale: Locale(identifier: "fr_FR")) == "Legacy"
        )
    }

    @Test("resolver uses script-specific Chinese before base language")
    func resolverUsesScriptSpecificChineseBeforeBaseLanguage() {
        let values = [
            "en": "English",
            "zh": "Simplified Chinese",
            "zh-Hant": "Traditional Chinese"
        ]

        #expect(
            LocalizedTextResolver.resolve(
                values,
                fallback: "Legacy",
                locale: Locale(identifier: "zh_Hans_CN")
            ) == "Simplified Chinese"
        )
        #expect(
            LocalizedTextResolver.resolve(
                values,
                fallback: "Legacy",
                locale: Locale(identifier: "zh_Hant_TW")
            ) == "Traditional Chinese"
        )
    }

    @Test("Guide decoding accepts optional localized display fields")
    func guideLocalizedFieldsDecodeAndDisplay() throws {
        let json = """
        {
          "id": "localized-guide",
          "anchor_type": "birth_date",
          "school_system": null,
          "title": "English Guide",
          "subtitle": "English Subtitle",
          "localized_title": { "ko": "한국어 가이드", "ja": "日本語ガイド" },
          "localized_subtitle": { "ko-KR": "한국어 지역 설명", "ja-JP": "日本語地域説明" },
          "icon": "calendar",
          "items": [
            {
              "id": "item-1",
              "title": "English Item",
              "localized_title": { "ko": "한국어 항목", "ja": "日本語項目" },
              "schedule_rule": { "calendar": "gregorian", "distance": { "day": 1 } },
              "sort_order": 1,
              "task_type": "annual_calendar_event"
            }
          ]
        }
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let guide = try decoder.decode(Guide.self, from: Data(json.utf8))

        #expect(guide.id == "localized-guide")
        #expect(guide.items[0].id == "item-1")
        #expect(guide.items[0].scheduleRule == ScheduleRule(distance: DateComponents(day: 1)))
        #expect(guide.displayTitle(locale: Locale(identifier: "ko_KR")) == "한국어 가이드")
        #expect(guide.displaySubtitle(locale: Locale(identifier: "ko_KR")) == "한국어 지역 설명")
        #expect(guide.items[0].displayTitle(locale: Locale(identifier: "ko_KR")) == "한국어 항목")
        #expect(guide.displayTitle(locale: Locale(identifier: "ja_JP")) == "日本語ガイド")
        #expect(guide.displaySubtitle(locale: Locale(identifier: "ja_JP")) == "日本語地域説明")
        #expect(guide.items[0].displayTitle(locale: Locale(identifier: "ja_JP")) == "日本語項目")
        #expect(guide.displayTitle(locale: Locale(identifier: "fr_FR")) == "English Guide")
    }

    @Test("legacy Guide decoding remains compatible with plain display strings")
    func legacyGuideDecodeAndDisplay() throws {
        let json = """
        {
          "id": "legacy-guide",
          "anchor_type": "birth_date",
          "school_system": null,
          "title": "Legacy Guide",
          "subtitle": "Legacy Subtitle",
          "icon": "calendar",
          "items": [
            {
              "id": "legacy-item",
              "title": "Legacy Item",
              "schedule_rule": { "calendar": "gregorian", "distance": { "day": 1 } },
              "sort_order": 1,
              "task_type": "annual_calendar_event"
            }
          ]
        }
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let guide = try decoder.decode(Guide.self, from: Data(json.utf8))

        #expect(guide.displayTitle(locale: Locale(identifier: "ko_KR")) == "Legacy Guide")
        #expect(guide.displaySubtitle(locale: Locale(identifier: "ko_KR")) == "Legacy Subtitle")
        #expect(guide.items[0].displayTitle(locale: Locale(identifier: "ko_KR")) == "Legacy Item")
    }

    @Test("Todo title resolver localizes only safe Guide-derived titles")
    func todoTitleResolverPreservesCustomTitles() {
        let item = GuideItem(
            id: "item-1",
            title: "English Item",
            localizedTitle: ["ko": "한국어 항목", "ja": "日本語項目"],
            scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
            sortOrder: 1,
            taskType: .annualCalendarEvent
        )
        let guide = Guide(
            id: "guide-1",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Guide",
            subtitle: "Subtitle",
            icon: "calendar",
            items: [item]
        )

        let guideTodo = makeTodo(title: "English Item", guideId: "guide-1", sourceGuideItemId: "item-1")
        let ambiguousLocalizedTodo = makeTodo(title: "한국어 항목", guideId: "guide-1", sourceGuideItemId: "item-1")
        let customTitleTodo = makeTodo(title: "Parent custom title", guideId: "guide-1", sourceGuideItemId: "item-1")
        let missingProvenanceTodo = makeTodo(title: "English Item", guideId: "guide-1", sourceGuideItemId: nil)

        #expect(
            TodoTitleResolver.displayTitle(
                for: guideTodo,
                guides: [guide],
                locale: Locale(identifier: "ko_KR")
            ) == "한국어 항목"
        )
        #expect(
            TodoTitleResolver.displayTitle(
                for: guideTodo,
                guides: [guide],
                locale: Locale(identifier: "ja_JP")
            ) == "日本語項目"
        )
        #expect(
            TodoTitleResolver.displayTitle(
                for: ambiguousLocalizedTodo,
                guides: [guide],
                locale: Locale(identifier: "en_US")
            ) == "한국어 항목"
        )
        #expect(
            TodoTitleResolver.displayTitle(
                for: customTitleTodo,
                guides: [guide],
                locale: Locale(identifier: "ko_KR")
            ) == "Parent custom title"
        )
        #expect(
            TodoTitleResolver.displayTitle(
                for: missingProvenanceTodo,
                guides: [guide],
                locale: Locale(identifier: "ko_KR")
            ) == "English Item"
        )
    }



    @Test("String Catalog includes required EN, KO, and JA surface translations")
    func stringCatalogContainsRequiredSurfaceTranslations() throws {
        let bundle = Bundle.main
        let enBundle = bundle.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)) ?? bundle
        let koPath = try #require(bundle.path(forResource: "ko", ofType: "lproj"))
        let koBundle = try #require(Bundle(path: koPath))
        let jaPath = try #require(bundle.path(forResource: "ja", ofType: "lproj"))
        let jaBundle = try #require(Bundle(path: jaPath))
        let requiredKeys = [
            ("onboarding.guides.title", "Guides", "가이드", "ガイド"),
            ("onboarding.invite.title", "How would you like to start?", "어떻게 시작할까요?", "どのように始めますか？"),
            ("onboarding.child_count.title", "How many children are you planning for?", "몇 명의 자녀를 등록할까요?", "何人のお子さまを登録しますか？"),
            ("onboarding.guides.choose_title", "Choose help for your family", "가족에게 필요한 도움을 선택하세요", "家族に必要なサポートを選んでください"),
            ("settings.title", "Settings", "설정", "設定"),
            ("settings.logout.title", "Log Out", "로그아웃", "ログアウト")
        ]

        for (key, english, korean, japanese) in requiredKeys {
            let table = catalogTable(forKey: key, in: bundle)
            #expect(enBundle.localizedString(forKey: key, value: nil, table: table) == english)
            #expect(koBundle.localizedString(forKey: key, value: nil, table: table) == korean)
            #expect(jaBundle.localizedString(forKey: key, value: nil, table: table) == japanese)
        }
    }

    private func catalogTable(forKey key: String, in bundle: Bundle) -> String {
        let tables = ["Common", "Home", "Onboarding", "Guides", "Todos", "Auth", "Family", "Settings"]
        let missing = "\u{0}"
        for table in tables where bundle.localizedString(forKey: key, value: missing, table: table) != missing {
            return table
        }
        return "Localizable"
    }

    @Test("Bundled Guides include EN, KO, and JA display maps")
    func bundledGuideDisplayMapsIncludeSupportedLocales() throws {
        let guides = GuideLoader.loadAllUnfiltered()
        #expect(!guides.isEmpty)

        for guide in guides {
            #expect(guide.localizedTitle?.keys.contains("en") == true)
            #expect(guide.localizedTitle?.keys.contains("ko") == true)
            #expect(guide.localizedTitle?.keys.contains("ja") == true)
            #expect(guide.localizedSubtitle?.keys.contains("en") == true)
            #expect(guide.localizedSubtitle?.keys.contains("ko") == true)
            #expect(guide.localizedSubtitle?.keys.contains("ja") == true)

            for item in guide.items {
                #expect(item.localizedTitle?.keys.contains("en") == true)
                #expect(item.localizedTitle?.keys.contains("ko") == true)
                #expect(item.localizedTitle?.keys.contains("ja") == true)
            }
        }
    }

    @Test("US state market guides include supported display languages")
    func usStateMarketGuidesIncludeSupportedDisplayLanguages() throws {
        let requiredGuideIds = [
            "us_ca_baby_first_year",
            "us_ca_childcare_hunt",
            "us_ca_kindergarten_launch",
            "us_ca_summer_coverage",
            "us_ca_back_to_school",
            "us_tx_baby_first_year",
            "us_tx_childcare_hunt",
            "us_tx_kindergarten_launch",
            "us_tx_summer_coverage",
            "us_tx_back_to_school",
            "us_ny_baby_first_year",
            "us_ny_childcare_hunt",
            "us_ny_kindergarten_launch",
            "us_ny_summer_coverage",
            "us_ny_back_to_school"
        ]
        let requiredLanguageKeys = ["en", "es", "zh", "zh-Hant", "vi", "ko", "tl", "ja"]
        let guidesById = Dictionary(uniqueKeysWithValues: GuideLoader.loadAllUnfiltered().map { ($0.id, $0) })

        for guideId in requiredGuideIds {
            let guide = try #require(guidesById[guideId])
            for languageKey in requiredLanguageKeys {
                #expect(guide.localizedTitle?.keys.contains(languageKey) == true)
                #expect(guide.localizedSubtitle?.keys.contains(languageKey) == true)
            }

            for item in guide.items {
                for languageKey in requiredLanguageKeys {
                    #expect(item.localizedTitle?.keys.contains(languageKey) == true)
                }
            }
        }
    }

    @Test("US region loads state market guides")
    func usRegionLoadsStateMarketGuides() {
        let ids = Set(GuideLoader.loadAll(region: "US").map(\.id))

        #expect(ids.contains("us_ca_baby_first_year"))
        #expect(ids.contains("us_ca_childcare_hunt"))
        #expect(ids.contains("us_ca_kindergarten_launch"))
        #expect(ids.contains("us_ca_summer_coverage"))
        #expect(ids.contains("us_ca_back_to_school"))
        #expect(ids.contains("us_tx_baby_first_year"))
        #expect(ids.contains("us_tx_childcare_hunt"))
        #expect(ids.contains("us_tx_kindergarten_launch"))
        #expect(ids.contains("us_tx_summer_coverage"))
        #expect(ids.contains("us_tx_back_to_school"))
        #expect(ids.contains("us_ny_baby_first_year"))
        #expect(ids.contains("us_ny_childcare_hunt"))
        #expect(ids.contains("us_ny_kindergarten_launch"))
        #expect(ids.contains("us_ny_summer_coverage"))
        #expect(ids.contains("us_ny_back_to_school"))
        #expect(ids.contains("us_ca_grade_8"))
    }


    private func makeTodo(title: String, guideId: String?, sourceGuideItemId: String?) -> Todo {
        Todo(
            id: "todo-1",
            guideId: guideId,
            sourceGuideItemId: sourceGuideItemId,
            title: title,
            subjectKindOverride: .member,
            subjectMemberIdOverride: "member-1",
            anchorRef: nil,
            anchorOffset: nil,
            scheduleRule: nil,
            sortOrder: 1,
            windowStart: "2026-01-01",
            windowEnd: "2026-01-01",
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }
}
