.PHONY: setup setup-ios-extras doctor doctor-fix doctor-check

## Pre-build health check (auto-safe fixes): see /skill preflight-doctor
doctor: doctor-fix

doctor-fix:
	@./scripts/preflight-doctor.sh

## Pre-build health check (report-only, no remediation)
doctor-check:
	@./scripts/preflight-doctor.sh --no-fix

## Run once after cloning: checks the tools, arms the git hooks, warms the slow caches (scripts/setup.sh).
## make setup INSTALL=1 also runs brew install for each missing brew tool. Safe to run again.
## make setup FULL_GATE=1 also requires Java 17+ and the pinned tla2tools.jar (sha256 checked), for a Mac that runs the full merge gate.
setup:
	@./scripts/setup.sh $(if $(filter 1,$(INSTALL)),--install) $(if $(filter 1,$(FULL_GATE)),--full-gate)

## Optional, for release work and VSCode only: Fastlane Ruby dependencies and xcode-build-server
setup-ios-extras:
	@echo "→ Making manual TestFlight deploy script executable"
	chmod +x scripts/release/tf-deploy.sh

	@echo "→ Installing Fastlane Ruby dependencies"
	cd parentodo-ios && bundle install

	@echo "→ Installing xcode-build-server (VSCode SourceKit-LSP for SPM imports)"
	brew install xcode-build-server

	@echo ""
	@echo "✓ Extras installed."
	@echo "  Local build : ./scripts/local-build.sh"
	@echo "  Dev deploy : ./scripts/release/tf-deploy.sh"
	@echo "  Prod release: cd parentodo-ios && bundle exec fastlane release"
	@echo ""
	@echo "  VSCode hint   : Run Cmd+Shift+B once to populate the index store,"
	@echo "                  then reload the window — SPM import errors will clear."
