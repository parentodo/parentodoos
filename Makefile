.PHONY: setup doctor doctor-fix doctor-check

## Pre-build health check (auto-safe fixes): see /skill preflight-doctor
doctor: doctor-fix

doctor-fix:
	@./scripts/preflight-doctor.sh

## Pre-build health check (report-only, no remediation)
doctor-check:
	@./scripts/preflight-doctor.sh --no-fix

## Run once after cloning: activates git hooks and installs build dependencies
setup:
	@echo "→ Activating git hooks (.githooks/pre-commit, commit-msg)"
	git config core.hooksPath .githooks
	chmod +x .githooks/pre-commit
	chmod +x .githooks/commit-msg

	@echo "→ Making manual TestFlight deploy script executable"
	chmod +x scripts/release/tf-deploy.sh

	@echo "→ Installing Fastlane Ruby dependencies"
	cd parentodo-ios && bundle install

	@echo "→ Installing xcode-build-server (VSCode SourceKit-LSP for SPM imports)"
	brew install xcode-build-server

	@echo ""
	@echo "✓ Setup complete."
	@echo "  Local build : ./scripts/local-build.sh"
	@echo "  Dev deploy : ./scripts/release/tf-deploy.sh"
	@echo "  Prod release: cd parentodo-ios && bundle exec fastlane release"
	@echo ""
	@echo "  VSCode hint   : Run Cmd+Shift+B once to populate the index store,"
	@echo "                  then reload the window — SPM import errors will clear."
