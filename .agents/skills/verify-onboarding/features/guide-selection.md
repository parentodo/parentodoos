# Select Guides during onboarding (removed in v1)

The onboarding Guide selection step is gone. A parent confirms the last child profile and onboarding finishes there. Home starts empty and a parent creates Todos from Home.

- Do not drive or assert `onboarding-guide-*` identifiers; the screen and its cards no longer exist.
- Guide compatibility stays in the engine for legacy Guide Todos, but v1 has no Guide entry point.
- The previous selection flow lived in the deleted onboarding Guide screen; this file is kept so the skill's feature index still resolves, and the UI-test round rewrites it.
