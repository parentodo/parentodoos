# First-Party Audience Segment Activation From an iOS-Only App for Global Programmatic Demand

## Executive summary

Activating first-party audience segments **inside a mediation platform** does **not automatically** translate into broad “global DSP coverage,” because (a) many mediation “segment” features primarily optimize **waterfalls and in-app bidding routing** rather than exposing standardized segments to all programmatic buyers, and (b) DSP reach is ultimately determined by **which exchanges/SSPs and demand pipes** you connect to—not by the existence of segments alone. citeturn6view0turn13view0turn28view0

On iOS, the biggest gating factor for identity-based activation is Apple’s definition of “tracking.” Apple explicitly states that you must obtain App Tracking Transparency (ATT) permission to track users or access IDFA, and that tracking includes sharing identifiers—**including email lists**—with third-party ad networks for retargeting or similar use cases. Apple also explicitly says you **cannot** use a hashed email address or hashed phone number as an “IDFA replacement” to track users if ATT permission is not granted. citeturn10view0

That said, global programmatic demand **can still be improved materially without user identifiers** by transmitting privacy-safer **cohort/context signals**. Two widely cited, standards-aligned paths are:  
• **Google Ad Manager / Google Mobile Ads SDK: Publisher Provided Signals (PPS)** to send standardized audience/context signals “without the need to share user identifiers,” and PPS can be shared across Google demand channels, Authorized Buyers, Open Bidding, and SDK bidding when configured. citeturn11view0turn25view0  
• **IAB Tech Lab Curated Audiences (formerly Seller Defined Audiences, SDA):** an OpenRTB-centered approach that signals anonymized taxonomy nodes (e.g., IAB Audience/Content taxonomies) rather than relying on cookies/mobile IDs, designed to limit publisher data leakage and work across browsers, apps, and CTV. citeturn17view0turn19view0turn9view3

For deterministic, addressable activation, you have two mainstream options relevant to your “email + parental event” data:  
• **PPID (Publisher Provided Identifier) in Google Ad Manager 360**: must be hashed/encrypted and not raw PII; can be derived from signed-in data like email; and when enabled for programmatic, Ad Manager may share PPID directly with third-party buyers such as Authorized Buyers/Open Bidders. This can increase monetization but becomes much more likely to trigger ATT “tracking” requirements because it is an identifier shared to other companies. citeturn26view1turn10view0  
• **UID2 (Unified ID 2.0)**: designed for deterministic identity using encrypted email/phone, with user consent requirements; UID2 provides mobile integration approaches where tokens are generated server-side and passed into the app to be passed onward for bidstream use. AppLovin MAX documentation explicitly supports passing UID2 tokens in the bidstream and states buyers use these tokens to target and bid on app inventory; AppLovin also announced integration of AppLovin Exchange (ALX) into The Trade Desk and support for UID2 signals. citeturn6view0turn27view0turn7search6turn7search15turn22search10

The most robust “global reach” posture is therefore an architecture that (1) **always** sends context/cohort signals via standardized taxonomies (PPS / Curated Audiences-style signaling), and (2) **optionally** sends deterministic identifiers (UID2, PPID, IDFA) only when ATT + regional privacy permissions are satisfied—while (3) multi-homing into multiple demand pipes (Google Authorized Buyers/Open Bidding, major in-app exchanges, and/or additional SSPs) to avoid a single mediation walled garden. citeturn25view0turn28view0turn29view0turn17view0

## How iOS supply reaches DSPs and what “segment activation” really means

In mobile in-app monetization, a “mediation platform” usually sits between your app and multiple demand sources (SDK networks, in-app bidders, and sometimes an embedded exchange). It can improve yield by selecting which network (or bidder) wins each impression. However, “segments” can be used in two very different ways:

First, **yield-routing segments**: these change *how your mediation stack behaves* (e.g., which waterfall or settings apply), but may not be transmitted as standardized audience signals to the buy side. Both AppLovin MAX and Unity LevelPlay describe segmentation as a tool to tailor serving and dynamically affect the waterfall / next loaded ad. citeturn6view0turn13view0turn13view1

Second, **bidstream signals**: these are audience/context attributes attached to an ad request so that buyers can value the impression. In OpenRTB, additional user data can be expressed through `user.data` with `Data` and `Segment` objects (key-value style), and identity can be expressed via Extended IDs (`eids`) for multiple identity providers. citeturn9view3turn9view4turn9view1

Your practical ability to “reach global DSPs” with segments depends on whether your stack (ad server/exchange/SSP) can:  
• accept your first-party-derived audience/context mapping,  
• encode it in the bid request in a way buyers recognize (standard taxonomies or pre-agreed segment dictionaries), and  
• actually route to buyers that can consume it (e.g., Authorized Buyers, Open Bidding partners, DSPs integrated to a given in-app exchange). citeturn25view0turn9view3turn28view0

## iOS privacy constraints and their impact on first-party activation

### App Tracking Transparency and identifiers like hashed email
Apple’s ATT guidance is unusually explicit for your situation. Apple defines tracking as linking user/device data from your app with data from other companies’ apps/websites for targeted advertising or measurement, and includes sharing email lists or other identifiers with a third-party ad network for retargeting or lookalikes. Apple further clarifies that if you have not received ATT permission, you **cannot** use an identifier other than IDFA—explicitly including hashed email/phone—to track that user. citeturn10view0

Implication: if you intend to use **email-derived identifiers** (directly, hashed, PPID derived from email, UID2) in a way that enables third parties to recognize or retarget users across other apps/properties, you should treat this as ATT-gated “tracking” and architect a non-tracking fallback path. citeturn10view0turn26view1

Apple also forbids fingerprinting/deriving device signals to uniquely identify users. citeturn10view0

### SKAdNetwork and demand viability without IDFA
SKAdNetwork is primarily about privacy-preserving attribution for app install ads, but it affects *how much UA demand is willing to bid on your iOS inventory* when IDFA is absent. Apple states that apps do not need to use ATT before calling SKAdNetwork APIs and can call them regardless of tracking authorization status. citeturn22search4

Result: even with low ATT opt-in, you can still preserve value from UA advertisers who rely on SKAdNetwork/Apple attribution flows (and on ad networks that support them). citeturn22search4turn21search10

### Private Relay and IP-derived signals
Apple’s iCloud Private Relay is designed to separate IP identity from browsing destination via a dual-hop architecture. Apple notes that relay IP addresses rotate over time and between sessions, helping prevent their use as a stable identifier. citeturn4view1turn3view0

Implication: IP-based identity and some location inference can be weakened (especially in Safari and contexts protected by Private Relay), so you should not build monetization assumptions on IP stability; treat geo as potentially coarse/noisy in some traffic. citeturn4view1turn3view0

### Mail Privacy Protection and “Hide My Email” effects on your email graph
Mail Privacy Protection routes remote email content through relays so that no single entity sees both the user’s IP and the remote content, limiting IP-based analytics and open-tracking fidelity. citeturn0search3turn0search7  
Separately, Apple notes that iCloud+ “Hide My Email” can generate unique, random email addresses that forward to the user’s personal email, reducing the stability/interpretability of “email as identity” unless you treat it as just another login identifier. citeturn0search15

Implication: email remains your strongest deterministic signal in-app, but portions of your user base may present masked addresses, and email marketing telemetry is less reliable for optimization loops. citeturn0search3turn0search15

## Mediation platforms and DSP coverage for first-party activation

The table below focuses on what is *documented* as supported for first-party audiences and signal passing, and what that implies for DSP reach.

| Platform | What “segments” are documented to do | Documented bidstream/context signal support | Documented deterministic ID support (email-based) | Practical DSP reach implication |
|---|---|---|---|---|
| AppLovin MAX (Mediation + ALX exchange) | MAX “segment targeting” is described as a privacy-safe way to **target waterfalls** using numeric key/value pairs (i.e., yield-routing). citeturn6view0 | MAX recommends passing `content_url` in ad requests for buyer contextualization; notes some DSP buyers may require it and it is passed in the bid request. citeturn6view0 | MAX supports passing **UID2 tokens** via an extra parameter (`uid2_token`) and states buyers use these tokens to target and bid; AppLovin’s ALX was integrated as a supply source to The Trade Desk and positioned as supporting UID2. citeturn6view0turn27view0 | Stronger access to DSP-style buying when routed through ALX; at least The Trade Desk is explicitly referenced as a DSP with ALX supply access. Still not “all DSPs” by default; depends on ALX buyer integrations and your demand mix. citeturn27view0turn8search1 |
| Unity LevelPlay (ironSource) | Segments are described as tailoring how ads are served; user/device properties can be sent to LevelPlay servers; dynamic segmentation affects the next loaded ad / waterfall. citeturn13view0turn13view1 | Documentation emphasizes segmentation and custom parameters primarily for platform behavior (including waterfall), plus privacy controls (GDPR consent, do-not-sell, child-directed flags). citeturn13view2turn13view1 | No official LevelPlay documentation surfaced in this research that describes passing UID2/other universal IDs in the bidstream; user IDs are supported for callbacks and tooling, with a warning not to use IDFA. citeturn13view1turn12search10 | Typically strongest for network/bidder competition inside LevelPlay’s integrated ecosystem; less evidence of standardized “publisher first-party audience activation to external DSPs” unless paired with separate SSP/exchange methods. citeturn12search5turn13view1 |
| Google Ad Manager / Google Mobile Ads SDK (AdMob/Ad Manager) | Supports custom targeting key-values and PPID; also supports privacy flags (e.g., COPPA tagging) and personalization controls. citeturn11view0 | **Publisher Provided Signals (PPS)**: send standardized audience/context IDs (IAB Audience/Content taxonomies) in requests; Ad Manager 360 documentation says PPS can be sent to Google demand, Authorized Buyers, Open Bidding, and SDK Bidding, and requires mapping to standardized segments (sensitive categories may be unsupported). citeturn11view0turn25view0 | **PPID (Ad Manager 360)** must be hashed/encrypted (not raw PII), can be based on login info like email, can enable cross-device recognition; when sharing with Authorized Buyers/Open Bidders, Ad Manager shares PPID directly as received. citeturn26view1 | Broadest potential programmatic reach within Google’s ecosystem: Authorized Buyers provide programmatic access to “Google Partner Inventory” including Ad Manager/AdMob supply, and the AB program explicitly includes DSPs/trading desks as common buyer types. citeturn28view0turn25view0 |
| MoPub (legacy) | Not applicable (sunset). | Not applicable. | Not applicable. | MoPub was scheduled to sunset March 31, 2022 following AppLovin’s acquisition; treat as legacy only. citeturn2search3 |

Key takeaways from the comparison:  
• Mediation segmentation alone generally optimizes **how you sell**, not necessarily **what buyers know**. MAX and LevelPlay both emphasize segmentation affecting waterfalls/serving. citeturn6view0turn13view0turn13view1  
• To “cover global DSPs,” you need either (a) an exchange path that DSPs actually buy through (e.g., ALX to TTD; Google Authorized Buyers/Open Bidding paths), or (b) a multi-SSP/OpenRTB approach where segments are standardized and broadly consumable. citeturn27view0turn28view0turn9view3turn17view0  
• Deterministic identifiers (PPID/UID2) can materially raise value for addressable buyers but are more likely to be treated as ATT-gated tracking on iOS. citeturn10view0turn26view1turn6view0

## DSP and programmatic buyer support for publisher first-party signals

### What DSPs can accept in principle
OpenRTB 2.6 supports transmitting additional user data via `Data` + `Segment` objects and supports extended identifiers (`eids`) for multiple identity providers. citeturn9view3turn9view4turn9view1  
In practice, DSPs will only bid intelligently if the segment IDs/taxonomy nodes are either standardized (e.g., IAB taxonomies) or pre-negotiated and documented by the exchange/seller (OpenRTB notes segment and value options should be published by the exchange to bidders). citeturn9view4turn25view0turn19view0

### Google DV360 and the Google buying ecosystem
DV360 documentation indicates that “app mediation partners” provide advertisers more inventory, better signals, and “real-time bidding mediation,” and that DV360 can buy mobile app inventory across enabled exchanges/inventory sources. citeturn29view0turn29view1

For your purposes, the more direct supply-side implication is that **Google Ad Manager + Authorized Buyers/Open Bidding** is a canonical pipe through which many programmatic buyer archetypes (including DSPs and trading desks) access in-app inventory, and that Authorized Buyers explicitly provides programmatic access to inventory from publishers/developers using Google Ad Manager and AdMob. citeturn28view0turn25view0

### The Trade Desk and UID2-enabled supply
Unified ID 2.0 (UID2) is positioned as a deterministic identity framework enabling publisher websites, mobile apps, and CTV apps to monetize via programmatic workflows, and Prebid documentation stresses that UID2 depends on user consent before it can be added to the bid stream. citeturn22search10turn7search15  
UID2’s mobile client-server integration guide explicitly targets mobile app publishers: generate UID2 tokens server-side through an operator and then pass tokens/identities into the mobile app to pass into the bidstream. citeturn7search6  
On the supply side, AppLovin MAX explicitly supports passing UID2 tokens into the bidstream and states buyers use these tokens to target and bid on inventory; AppLovin also announced ALX supply integration to The Trade Desk and “enable Unified ID 2.0 signals for participating mobile publishers.” citeturn6view0turn27view0

### Xandr (Microsoft Advertising) and server-side ID sync patterns
Xandr’s bidder documentation describes server-side integration and explains user ID synchronization mechanics (mapping between Xandr user IDs and supply partner IDs), with references to passing GDPR signals where applicable. citeturn23view1  
This matters because your segments/IDs only become “globally usable” when they can be mapped/understood on the demand side at scale—either via universal IDs (UID2, etc.) or via standardized cohort/context nodes. citeturn23view1turn9view3turn19view0

### MediaMath as a cautionary note
MediaMath filed for Chapter 11 bankruptcy in 2023, and multiple reports indicated platform access was suspended as of June 30, 2023; AdExchanger and other outlets reported later asset acquisition by Infillion. Treat MediaMath as an unreliable assumption for “global DSP coverage” unless you confirm current production footprint and integrations. citeturn16search0turn16search4turn16search7

## Recommended privacy-compliant implementation architecture for global reach

This section proposes a pragmatic architecture that maximizes DSP exposure while respecting iOS constraints and the sensitivity of your data (parental events).

### Architecture principles

Use three concentric “signal rings,” from least to most privacy-sensitive:

Context and cohort signals delivered without user identifiers. Use standardized taxonomies or Curated Audiences/SDA-style signaling so multiple buyers can interpret your segments without needing identity or data leakage. citeturn25view0turn17view0turn19view0turn9view3

Durable first-party identifiers used for frequency capping and on-platform audience targeting where permitted. For Google, PPID must be hashed/encrypted (not raw PII) and can be derived from signed-in email; Ad Manager can share PPID directly with third-party demand when enabled, raising the bar for consent/ATT gating. citeturn26view1turn10view0

Universal IDs for open-internet addressability only where user permissions allow. UID2 is designed to allow deterministic identity across the open internet, supports mobile publisher integration, and is explicitly supported by AppLovin MAX for bidstream use. citeturn22search10turn7search6turn6view0

### Data-flow diagram for a dual-mode iOS monetization stack

```mermaid
flowchart LR
  subgraph iOS_App[iOS App]
    A1[User login\nEmail captured] --> A2[Consent orchestration\nGDPR/TCF + US opt-out + ATT decision]
    A3[Parental events\n(calendar/tasks)] --> A4[On-device segmentation\nmap to taxonomies/cohorts]
    A2 -->|ATT granted?| A5[Identifier mode enabled]
    A2 -->|ATT not granted| A6[Non-identifier mode only]
  end

  subgraph Publisher_Backend[Publisher Backend]
    B1[Email normalization + hashing\n(no raw PII to ad partners)]
    B2[UID2 token service\nvia Operator/Public/Private]
    B3[Segment dictionary + QA\n(k-anon thresholds, sensitive filters)]
  end

  A1 --> B1
  A5 --> B2
  A4 --> B3

  subgraph Ad_Stack[Ad Stack]
    C1[Ad Manager / Mobile Ads SDK\nPPID + PPS]
    C2[Mediation / In-app exchange\n(MAX / ALX etc.)\ncontent_url + UID2 token]
  end

  A6 -->|PPS / cohort signals| C1
  A4 -->|PPS: IAB taxonomy IDs| C1
  A5 -->|PPID (if enabled)\n+ IDFA (if applicable)| C1
  A5 -->|uid2_token (if applicable)\n+ content_url| C2

  subgraph Buyers[Programmatic Demand]
    D1[Google Demand + Authorized Buyers\n+ Open Bidding partners]
    D2[DSPs integrated to in-app exchanges\n(e.g., TTD via ALX)]
  end

  C1 --> D1
  C2 --> D2
```

This design mirrors what Google documents for PPS (standard taxonomy IDs in bid requests, configurable sharing to Authorized Buyers/Open Bidding/SDK bidding) and what AppLovin documents for MAX (content URL + UID2 token in bidstream). citeturn25view0turn11view0turn6view0turn28view0turn27view0

### Step-by-step implementation plan

Define your “tracking boundary” and consent gates. Start by classifying which activation features constitute tracking under Apple’s ATT definition (e.g., any sharing of identifiers that enable cross-app targeting/measurement). Apple’s guidance explicitly includes sharing email lists/IDs with third-party ad networks for retargeting and states you cannot use hashed email to track without ATT permission. citeturn10view0

Implement a global consent stack with region-specific strings. If you operate globally, plan for a CMP that can emit IAB strings (e.g., Europe TCF, US state strings) via frameworks like the IAB Tech Lab Global Privacy Protocol (GPP), which is designed to transmit privacy/consent/choice signals from apps to ad tech providers across markets. citeturn30view0turn23view1  
If you use Unity LevelPlay, note that it documents APIs for GDPR consent, US “do not sell/share,” and child-directed flags. citeturn13view2

Design a privacy-minimized “parenting intent” segment model. Convert raw parental event data into high-level, non-sensitive cohorts. If you use standardized taxonomies, align with “Curated Audiences/SDA” philosophy: signal anonymized taxonomy nodes rather than cookies/mobile IDs or user-provided IDs. citeturn19view0turn17view0  
Operationally, maintain a segment dictionary and enforce minimum cohort sizes and sensitive-category exclusions (these are consistent with the direction of SDA guidance and Google PPS limitations around unsupported sensitive categories). citeturn19view0turn25view0

Implement non-identifier activation everywhere via PPS or taxonomy cohort signals. If you use Google Mobile Ads SDK / Ad Manager requests, Google documents PPS as a way to communicate audience characteristics to bidders using IAB taxonomies without sharing user identifiers, and provides code patterns for passing IAB audience/content taxonomy IDs in request extras. citeturn11view0turn25view0

Add deterministic identifiers only where permitted.  
• If you use Google Ad Manager 360 and PPID: implement PPID as hashed/encrypted, not raw PII; consider deriving PPID from your internal user ID rather than raw email, but note Ad Manager explicitly allows PPIDs to be based on signed-in data such as email and shares PPID directly to third-party demand when configured. citeturn26view1turn26view0  
• Treat PPID sharing beyond Google-owned demand as likely ATT-gated because it is an identifier shared with other companies’ buying stacks and could enable tracking as Apple defines it. citeturn10view0turn26view1

Integrate UID2 for consented, logged-in users if you need open-internet addressability. Use UID2’s mobile client-server integration approach: generate tokens server-side via an operator and pass tokens into the app for bidstream use. citeturn7search6turn22search10  
If you monetize through AppLovin MAX, use its documented `uid2_token` extra parameter support; AppLovin states buyers use UID2 tokens to target/bid on app inventory. citeturn6view0turn27view0  
Only enable this path after ATT + applicable regional privacy consent, consistent with Apple’s “hashed email cannot be used to track without ATT.” citeturn10view0

Attach contextual URLs and app “content” metadata where supported. AppLovin MAX recommends passing content URLs and notes some DSP buyers may require them for contextualization/review, and they are used in bid requests. Google similarly supports content URLs and neighboring content URLs for keyword targeting/brand safety signals. citeturn6view0turn11view0

Operationalize measurement, deletion, and clean-room readiness. Google’s PPID documentation references deletion workflows and aligns with IAB deletion frameworks. citeturn26view1  
At the industry level, IAB Tech Lab emphasizes Data Clean Rooms as mechanisms for privacy-preserving data sharing and highlights interoperability protocols like PAIR (publisher-advertiser identity reconciliation using commutative cryptography) and ADMaP for privacy-centric attribution using PETs such as PSI and TEEs. citeturn24view0  
These are not “plug-and-play CTR boosters,” but they are the defensible way to do cross-party measurement/activation using email-derived join keys without handing raw PII around. citeturn24view0

## Gaps, risks, and region-specific limitations with fallback strategies

### Identity-based activation risk on iOS
ATT opt-in will limit deterministic reach. If users decline ATT, you cannot use IDFA and Apple says you also cannot use hashed email/phone as an identifier to track. Therefore, identity-based monetization will have inherently partial coverage. citeturn10view0turn29view1

Fallback: design your monetization so that the default value comes from cohort/context signals (PPS / Curated Audiences taxonomy nodes) rather than identity, and treat identity as an incremental uplift layer. citeturn25view0turn19view0

### Sensitive data and “parental events”
Google PPS explicitly notes that publishers must map first-party data to standardized segments supported by Ad Manager and that “some sensitive categories aren’t supported.” Given your parental-event data can easily drift into sensitive inferences (e.g., health appointments, child status), you should assume some taxonomy nodes will be disallowed or commercially unattractive if too sensitive/too granular. citeturn25view0

Fallback: keep segments coarse and utility-based (“life-stage,” “planning intensity,” “household organization”) and avoid health/precise child attributes; enforce k-anonymity thresholds; expose contextual signals at the event-category level rather than event text.

### EEA/UK and multi-jurisdiction privacy compliance
GPP exists specifically to streamline consent/choice signaling across apps and supports strings like IAB Europe TCF and multiple US state strings. Ad tech partners (SSPs/DSPs) increasingly expect these signals for lawful targeting and measurement. citeturn30view0turn23view1

Fallback: implement a consent-first posture where “no consent” yields contextual-only / non-personalized modes; use PPS/SDA-style taxonomy signaling that does not rely on user identifiers. citeturn25view0turn19view0turn10view0

### US state privacy and opt-out signals
Unity LevelPlay documents “do_not_sell” metadata for US state privacy compliance and distinguishes child-directed flagging. citeturn13view2  
Google’s PPID documentation also enumerates a growing list of US states with comprehensive privacy laws, reinforcing that opt-out and deletion workflows must be operationalized. citeturn26view1

Fallback: implement GPP US strings (or equivalent) and ensure SDK-level switches exist to restrict personalization and identifier sharing.

### IP-based geo and fraud signals volatility
Private Relay rotates relay IP addresses and aims to prevent stable identification via IP. citeturn3view0turn4view1  
Mail Privacy Protection similarly reduces the reliability of IP-based email signals. citeturn0search3turn0search7

Fallback: rely on first-party declared country/locale (user settings) where appropriate and permitted; avoid using IP as a durable key. For fraud/quality, prefer platform-supported anti-fraud signals and standards (e.g., OM SDK where relevant), and treat IP as one of multiple weak signals.

### Practical fallback strategies you should plan for

Contextual + taxonomy cohorts as the always-on backbone. Use PPS where available in Google Ad Manager 360 and/or Curated Audiences/SDA-aligned signaling so buyers can price your “parenting intent” inventory without identity. citeturn25view0turn11view0turn17view0turn19view0

SKAdNetwork completeness to preserve UA demand. Apple indicates SKAdNetwork is usable independent of ATT, and Google’s mobile ads privacy guidance states the Google Mobile Ads SDK supports conversion tracking using Apple’s SKAdNetwork even when IDFA is not available. Ensure your SKAdNetwork identifier lists are correctly configured so you don’t lose performance-driven demand. citeturn22search4turn21search10

Clean-room partnerships for high-value advertisers rather than bidstream leakage. IAB Tech Lab’s clean-room guidance frames DCRs as mechanisms for addressability/activation, insights, and measurement and highlights interoperability protocols like PAIR and ADMaP that support matching/measurement using cryptography/PETs without revealing cleartext join keys. This is a credible path for premium direct deals with brands (education, family services, retail) that want email-based matching without buying IDs in open auction. citeturn24view0

### Bottom-line answer to your core question

Activating first-party audience segments **inside** a mediation platform will only enable broad global DSP/programmatic coverage **if** those segments are translated into **bidstream-recognizable signals** (standard taxonomies/cohorts or universal IDs) and routed through **demand pipes that DSPs actually buy through**. Google’s PPS + Authorized Buyers/Open Bidding pathways and AppLovin’s documented UID2 support + ALX-to-The-Trade-Desk integration are two concrete examples of this translation + routing working at scale, but neither implies universal coverage across all DSPs by default. citeturn25view0turn28view0turn6view0turn27view0turn10view0