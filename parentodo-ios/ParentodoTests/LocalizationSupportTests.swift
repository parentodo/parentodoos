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

        let confirmationTemplate = AppStrings.localized(
            "schedule.shift.confirm",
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
            let template = AppStrings.localized(key, defaultValue: missingSentinel)
            #expect(template != missingSentinel)
            #expect(String(format: template, 2).contains("2"))
        }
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

    @Test("Guide upgrade ignores translation-only localized display changes")
    @MainActor func guideUpgradeIgnoresTranslationOnlyChanges() throws {
        let repo = TodoRepository()
        let anchorDate = try #require(Date.fromISODateString("2026-01-01"))
        let currentItem = GuideItem(
            id: "item-1",
            title: "Stable Title",
            localizedTitle: ["ko": "기존 번역", "ja": "既存の翻訳"],
            scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
            sortOrder: 1,
            taskType: .annualCalendarEvent
        )
        let approvedItem = GuideItem(
            id: "item-1",
            title: "Stable Title",
            localizedTitle: ["ko": "새 번역", "ja": "新しい翻訳"],
            scheduleRule: currentItem.scheduleRule,
            sortOrder: currentItem.sortOrder,
            taskType: currentItem.taskType
        )
        let currentGuide = makeGuide(item: currentItem)
        let approvedGuide = makeGuide(item: approvedItem)
        let window = ScheduleResolver.resolve(anchor: anchorDate, rule: currentItem.scheduleRule)

        let migration = try repo.guideUpgradeTodoMigration(
            data: [
                "source_guide_item_id": currentItem.id,
                "title": currentItem.title,
                "status": TodoStatus.pending.rawValue,
                "shift_intent": repo.encodeShiftIntent(.none),
                "schedule_rule": repo.encodeScheduleRule(currentItem.scheduleRule) ?? [:],
                "sort_order": currentItem.sortOrder,
                "task_type": currentItem.taskType?.rawValue as Any,
                "window_start": window.windowStart,
                "window_end": window.windowEnd,
                "precision": window.precision.rawValue
            ],
            currentGuide: currentGuide,
            approvedGuide: approvedGuide,
            anchorDate: anchorDate,
            toVersion: 2
        )

        guard case .noChange = migration else {
            Issue.record("Translation-only localized display changes should not migrate existing todos.")
            return
        }
    }

    @Test("Guide publication comparison ignores localized metadata but detects canonical changes")
    @MainActor func guidePublicationComparisonIgnoresLocalizedMetadata() {
        let repo = TodoRepository()
        let currentItem = GuideItem(
            id: "item-1",
            title: "Stable Title",
            localizedTitle: ["ko": "기존 번역", "ja": "既存の翻訳"],
            scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
            sortOrder: 1,
            taskType: .annualCalendarEvent
        )
        let localizedOnlyItem = GuideItem(
            id: "item-1",
            title: "Stable Title",
            localizedTitle: ["ko": "새 번역", "ja": "新しい翻訳"],
            scheduleRule: currentItem.scheduleRule,
            sortOrder: currentItem.sortOrder,
            taskType: currentItem.taskType
        )
        let canonicalTitleChangedItem = GuideItem(
            id: "item-1",
            title: "Changed Title",
            localizedTitle: ["ko": "새 번역", "ja": "新しい翻訳"],
            scheduleRule: currentItem.scheduleRule,
            sortOrder: currentItem.sortOrder,
            taskType: currentItem.taskType
        )

        #expect(
            !repo.guideUpgradeHasMaterialPublicationChange(
                makeGuide(item: currentItem),
                makeGuide(item: localizedOnlyItem)
            )
        )
        #expect(
            repo.guideUpgradeHasMaterialPublicationChange(
                makeGuide(item: currentItem),
                makeGuide(item: canonicalTitleChangedItem)
            )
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
            ("activity.title", "Activity", "활동", "アクティビティ"),
            ("activity.filter.done", "Done", "완료", "完了"),
            ("onboarding.guides.title", "Guides", "가이드", "ガイド"),
            ("settings.title", "Settings", "설정", "設定"),
            ("settings.logout.title", "Log Out", "로그아웃", "ログアウト")
        ]

        for (key, english, korean, japanese) in requiredKeys {
            #expect(enBundle.localizedString(forKey: key, value: nil, table: nil) == english)
            #expect(koBundle.localizedString(forKey: key, value: nil, table: nil) == korean)
            #expect(jaBundle.localizedString(forKey: key, value: nil, table: nil) == japanese)
        }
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

    private func makeGuide(item: GuideItem) -> Guide {
        Guide(
            id: "guide-1",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Guide",
            subtitle: "Subtitle",
            icon: "calendar",
            items: [item]
        )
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
