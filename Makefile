REPO_DIR := $(shell pwd)
HOME_DIR := $(HOME)

.PHONY: setup uninstall-poller doctor doctor-fix doctor-check

## Pre-build health check (auto-safe fixes): see /skill preflight-doctor
doctor: doctor-fix

doctor-fix:
	@./scripts/preflight-doctor.sh

## Pre-build health check (report-only, no remediation)
doctor-check:
	@./scripts/preflight-doctor.sh --no-fix

## Run once after cloning: activates git hook + launchd poller + installs Fastlane deps
setup:
	@echo "→ Activating git hooks (.githooks/pre-commit, post-merge, commit-msg)"
	git config core.hooksPath .githooks
	chmod +x .githooks/pre-commit
	chmod +x .githooks/post-merge
	chmod +x .githooks/commit-msg

	@echo "→ Making poll script executable"
	chmod +x scripts/poll-dev-build.sh

	@echo "→ Installing launchd poller (polls dev/build every 1 min)"
	sed -e "s|REPO_PATH|$(REPO_DIR)|g" \
	    -e "s|HOME_PATH|$(HOME_DIR)|g" \
	    scripts/com.parentodo.dev-build-poller.plist \
	    > $(HOME_DIR)/Library/LaunchAgents/com.parentodo.dev-build-poller.plist
	launchctl load $(HOME_DIR)/Library/LaunchAgents/com.parentodo.dev-build-poller.plist

	@echo "→ Installing Fastlane Ruby dependencies"
	cd parentodo-ios && bundle install

	@echo "→ Installing xcode-build-server (VSCode SourceKit-LSP for SPM imports)"
	brew install xcode-build-server

	@echo ""
	@echo "✓ Setup complete."
	@echo "  Poller status : launchctl list | grep parentodo"
	@echo "  Poller logs   : tail -f /tmp/parentodo-dev-build-poller.log"
	@echo "  Manual dev    : cd parentodo-ios && bundle exec fastlane dev"
	@echo "  Manual release: cd parentodo-ios && bundle exec fastlane release"
	@echo ""
	@echo "  VSCode hint   : Run Cmd+Shift+B once to populate the index store,"
	@echo "                  then reload the window — SPM import errors will clear."

## Remove the launchd poller daemon
uninstall-poller:
	@echo "→ Unloading launchd poller"
	launchctl unload $(HOME_DIR)/Library/LaunchAgents/com.parentodo.dev-build-poller.plist || true
	rm -f $(HOME_DIR)/Library/LaunchAgents/com.parentodo.dev-build-poller.plist
	@echo "✓ Poller removed."
