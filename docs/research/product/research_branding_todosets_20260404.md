# Branding Research: Naming Parentodo's "TodoSets / Templates"

> Date: 2026-04-04
> Confidence: High (multi-source competitive analysis + naming psychology + brand cohesion review)

---

## Executive Summary

Parentodo's pre-made parenting task collections are currently named inconsistently across the codebase (`TemplateSet`, `TodoSet`, `todoSets`, "할 일 세트"). This research evaluates naming candidates through four lenses: **competitor precedent**, **productivity app conventions**, **parent audience psychology**, and **Parentodo brand cohesion**. 

**Top Recommendation: "Guide" (가이드 / ガイド)** — with "Plan" and "Kit" as strong runners-up depending on brand direction.

---

## 1. Competitive Landscape: How Parenting Apps Name This

| App | Feature | Term Used | Tone |
|-----|---------|-----------|------|
| **Huckleberry** | Expert sleep schedules | **"Sleep Plan"**, "Schedule Creator" | Professional, clinical |
| **Huckleberry** | Branded prediction | **"SweetSpot®"** | Proprietary, warm |
| **Cozi** | Pre-made task lists | **"Checklists"**, "Kids' Checklist" | Utilitarian |
| **OurHome** | Suggested chores | **"Suggestions"**, "Tasks" | Neutral |
| **Moms on Call** | Curated product sets | **"Bundles"** | Gift-like, warm |
| **BabyTime (베이비타임)** | Tracking categories | **"Records" (기록)** | Factual |
| **BabyBilly (베이비빌리)** | Stage-based info | **"Guide" (가이드)** | Supportive |
| **Little Ones** | Expert sleep programs | **"Programs"** | Clinical, premium |

**Key Insight**: No dominant standard exists. The market is split between clinical terms ("Plan", "Program") and warmer terms ("Guide", "Bundle", "Kit"). This is an opportunity for Parentodo to own a distinctive term.

Sources:
- [Huckleberry App Store](https://apps.apple.com/us/app/huckleberry-baby-child/id1169136078)
- [Cozi Feature Overview](https://www.cozi.com/feature-overview/)
- [OurHome](http://ourhomeapp.com/)
- [Moms on Call Bundles](https://momsoncall.com/collections/bundles)

---

## 2. Productivity App Conventions

| App | Term | Context |
|-----|------|---------|
| **Notion** | "Templates" | User-created & marketplace |
| **Todoist** | "Templates" | Pre-made project starters |
| **Asana** | "Templates" / "Blueprints" | Project scaffolding |
| **Trello** | "Templates" | Board starters |
| **IFTTT** | "Recipes" / "Applets" | Automation flows |
| **Headspace** | "Programs" / "Courses" | Curated meditation series |
| **Calm** | "Programs" | Guided meditation series |

**Key Insight**: "Template" is the industry default but feels **cold and technical** — it implies a blank form to fill in, not a curated expert collection. Wellness apps favor "Program" for curated content, which signals expert curation.

Sources:
- [Asana Project Templates](https://asana.com/resources/project-plan-templates)
- [Trello Templates](https://trello.com/templates)
- [Headspace App](https://www.headspace.com/app)

---

## 3. Naming Psychology & Parent Audience

### What Research Says

- **Emotional anchoring**: Names that anchor to specific emotions create stronger bonds — "Comfort" fabric softener directly appeals to warmth and nurturing ([Branding Strategy Insider](https://brandingstrategyinsider.com/naming-psychology/))
- **Simplicity wins**: Simple, approachable names have the most significant emotional impact ([FasterCapital](https://fastercapital.com/content/Brand-Naming--The-Psychology-of-Brand-Naming--How-Words-Influence-Consumer-Behavior.html))
- **Microcopy tone**: Friendly doesn't mean unprofessional; if your product sounds stiff or cold, it creates distance ([Pippit](https://www.pippit.ai/resource/microcopy-best-practices-2025-guide-to-ux-writing))
- **Verb + object CTAs**: "Add Guide" is clearer than "Add Template Set" ([UX Microcopy Design](https://inkbotdesign.com/ux-microcopy-design/))

### Connotation Map for Parents

| Term | Warmth | Expertise | Action | Clarity | Global* |
|------|--------|-----------|--------|---------|---------|
| **Guide** | ★★★★★ | ★★★★★ | ★★★☆☆ | ★★★★★ | ★★★★★ |
| **Plan** | ★★★☆☆ | ★★★★☆ | ★★★★★ | ★★★★★ | ★★★★★ |
| **Kit** | ★★★★☆ | ★★★☆☆ | ★★★★☆ | ★★★★☆ | ★★★★☆ |
| **Pack** | ★★★★☆ | ★★☆☆☆ | ★★★★☆ | ★★★★☆ | ★★★☆☆ |
| **Routine** | ★★★☆☆ | ★★★☆☆ | ★★★★☆ | ★★★☆☆ | ★★★★☆ |
| **Checklist** | ★★☆☆☆ | ★★★☆☆ | ★★★★★ | ★★★★★ | ★★★★☆ |
| **Program** | ★★☆☆☆ | ★★★★★ | ★★★★☆ | ★★★★☆ | ★★★★☆ |
| **Template** | ★☆☆☆☆ | ★★☆☆☆ | ★★★☆☆ | ★★★★☆ | ★★★★☆ |
| **Bundle** | ★★★★☆ | ★★☆☆☆ | ★★★☆☆ | ★★★☆☆ | ★★☆☆☆ |

*Global = works as loanword across Korean (가이드), Japanese (ガイド), English

### Parent-Specific Insights

Parents respond to language that is:
1. **Supportive, not commanding** — "Guide" > "Program" > "Plan"
2. **Expert-backed but not clinical** — "Guide" > "Checklist" > "Template"
3. **Action-oriented but not overwhelming** — "Kit" > "Bundle" > "Pack"
4. **Implying completeness** — "Kit" and "Guide" suggest everything you need is included

---

## 4. Parentodo Brand Cohesion Analysis

### Brand Identity
- **Name**: Parentodo = Parent + Todo
- **Tone**: Warm, supportive, slightly playful (父/母 kanji in splash)
- **Audience**: Global parents (KR → JP → US expansion)
- **Core promise**: "We've prepared the parenting todos for you"

### What the Feature Actually Is
- **Curated** expert-made collections (not user-created templates)
- **Time-anchored** to milestones (due date, birth date, school entry)
- **Grouped** tasks that parents activate as a bundle
- **Locale-aware** (different content per country)
- Examples: Birth Preparation (🍼), Vaccinations (💉), School Events (🎒)

### Current Naming (inconsistent)

| Context | Current Name |
|---------|--------------|
| Code model | `TemplateSet`, `TodoSet` |
| Firestore path | `families/{id}/todoSets/{setId}` |
| Korean docs | "할 일 세트" |
| Japanese UI (Figma) | implied "Plan Container" |
| Onboarding screen | "TodoSetSelectionView" |

---

## 5. Candidate Evaluation

### Tier 1 — Recommended

#### 1. **Guide** (가이드 / ガイド)
> "Birth Preparation Guide" / "출산 준비 가이드" / "出産準備ガイド"

| Dimension | Score | Why |
|-----------|-------|-----|
| Warmth | ★★★★★ | "Guide" implies a helpful companion walking alongside you |
| Expertise | ★★★★★ | Implies expert curation — someone knowledgeable made this |
| Brand fit | ★★★★★ | "Parentodo Guides" — the app guides parents through milestones |
| Global | ★★★★★ | 가이드 (KR), ガイド (JP), Guide (EN) — universally understood |
| UX clarity | ★★★★★ | "Add Guide" / "가이드 추가" — immediately understood |
| Differentiation | ★★★★☆ | BabyBilly uses it loosely; Parentodo can own "parenting guides" |

**Best for**: If Parentodo wants to position as **a trusted companion** that walks parents through milestones.

**Brand phrase**: *"Your parenting guide, one todo at a time"*

---

#### 2. **Plan** (플랜 / プラン)
> "Birth Preparation Plan" / "출산 준비 플랜" / "出産準備プラン"

| Dimension | Score | Why |
|-----------|-------|-----|
| Warmth | ★★★☆☆ | Slightly formal, but parents understand "I need a plan" |
| Expertise | ★★★★☆ | Implies structured, thought-out approach |
| Brand fit | ★★★★☆ | Already used in service-overview ("Plan Container") |
| Global | ★★★★★ | 플랜 (KR), プラン (JP), Plan (EN) — universal |
| UX clarity | ★★★★★ | "Add Plan" / "플랜 추가" — crystal clear |
| Differentiation | ★★★☆☆ | Huckleberry's "Sleep Plan" — common in the space |

**Best for**: If Parentodo wants to position as **an organized action system** — "I have a plan for that."

**Risk**: May imply paid/premium tiers (many apps gate "Plans" behind paywalls).

---

#### 3. **Kit** (키트 / キット)
> "Birth Preparation Kit" / "출산 준비 키트" / "出産準備キット"

| Dimension | Score | Why |
|-----------|-------|-----|
| Warmth | ★★★★☆ | Feels like receiving a care package, gift-like |
| Expertise | ★★★☆☆ | "Kit" is practical, suggests tools are included |
| Brand fit | ★★★★☆ | "Parentodo Kits" — parenting toolkit concept |
| Global | ★★★★☆ | 키트 (KR), キット (JP), Kit (EN) — well-known |
| UX clarity | ★★★★☆ | "Add Kit" / "키트 추가" — clear |
| Differentiation | ★★★★★ | No major parenting app uses "Kit" for this — ownable |

**Best for**: If Parentodo wants to feel like **a care package from an experienced parent** — "here's everything you need."

**Brand phrase**: *"Parenting kits, packed with love"*

---

### Tier 2 — Viable Alternatives

| Name | Pros | Cons | Best if... |
|------|------|------|------------|
| **Pack** (팩) | Modern, concise, gift-like | Less warm than Guide/Kit; 팩 has skincare connotation in KR | Targeting younger, app-savvy parents |
| **Routine** (루틴) | Trending in wellness space | **Mismatch** — Parentodo's sets are milestone-based, not daily recurring | The feature pivots to daily routines |
| **Program** (프로그램) | Strong expertise signal | Feels clinical, enterprise-y | Partnering with hospitals/institutions |
| **Checklist** (체크리스트) | Crystal clear UX | Cold, utilitarian, no warmth | Simplicity is #1 priority |

### Tier 3 — Not Recommended

| Name | Why Not |
|------|---------|
| **Template** (템플릿) | Technical, cold, implies blank form — the opposite of curated content |
| **Bundle** (번들) | Monetization connotation (app bundles, subscription bundles); 번들 is not natural in KR |
| **Recipe** (레시피) | Confusing — suggests cooking, not parenting tasks |
| **Path** (패스) | Too abstract; 패스 in Korean means "pass" (skip), creating confusion |
| **Set** (세트) | Generic, no emotional resonance; fine internally but not brand-worthy |

---

## 6. Recommendation Matrix

| Brand Direction | Recommended Name | Tagline Concept |
|----------------|------------------|-----------------|
| **Trusted companion** (default recommendation) | **Guide** | *"Parentodo — 부모의 든든한 가이드"* |
| **Action-oriented organizer** | **Plan** | *"Parentodo — 육아, 플랜대로"* |
| **Care package / gift feeling** | **Kit** | *"Parentodo — 필요한 건 다 담았어요"* |

### Final Recommendation: **Guide** (가이드)

"Guide" wins because it uniquely satisfies ALL criteria simultaneously:

1. **Warm + Expert** — a guide is both friendly AND knowledgeable
2. **Brand-cohesive** — Parentodo *guides* parents through milestones
3. **Globally understood** — 가이드, ガイド, Guide need zero explanation
4. **Differentiated** — no major competitor owns "Parenting Guides"
5. **Scalable** — works for curated sets AND future user-created collections
6. **UX-friendly** — "출산 준비 가이드" / "Birth Preparation Guide" reads naturally everywhere

### Implementation Naming Suggestion

| Context | Current | Proposed |
|---------|---------|----------|
| User-facing (KR) | 할 일 세트 | **가이드** |
| User-facing (JP) | (implied セット) | **ガイド** |
| User-facing (EN) | TodoSet | **Guide** |
| Code model | `TemplateSet` | `Guide` (or keep `TemplateSet` internally) |
| Firestore | `todoSets` | Consider `guides` for new collections |
| Onboarding copy | "세트를 선택하세요" | **"가이드를 선택하세요"** |
| Contents tab | "할일 세트 브라우징" | **"가이드 둘러보기"** |

---

## Sources

- [Huckleberry App](https://apps.apple.com/us/app/huckleberry-baby-child/id1169136078)
- [Cozi Features](https://www.cozi.com/feature-overview/)
- [OurHome App](http://ourhomeapp.com/)
- [Moms on Call Bundles](https://momsoncall.com/collections/bundles)
- [Asana Templates](https://asana.com/resources/project-plan-templates)
- [Trello Templates](https://trello.com/templates)
- [Headspace App](https://www.headspace.com/app)
- [Naming Psychology — Branding Strategy Insider](https://brandingstrategyinsider.com/naming-psychology/)
- [Brand Naming Psychology — FasterCapital](https://fastercapital.com/content/Brand-Naming--The-Psychology-of-Brand-Naming--How-Words-Influence-Consumer-Behavior.html)
- [Microcopy Best Practices 2025](https://www.pippit.ai/resource/microcopy-best-practices-2025-guide-to-ux-writing)
- [UX Microcopy Design](https://inkbotdesign.com/ux-microcopy-design/)
- [Findmykids — Best Parenting Apps 2025](https://findmykids.org/blog/en/the-best-apps-for-parents)
- [Korean Parenting Apps Overview](https://appbiabi.com/parenting-application/)

## Related
- [[policies/product/service-overview]]
- [[policies/domain/guide-authoring]]
