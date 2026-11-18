#!/bin/sh
# Xcode Cloud runs this right after the clone, before it reads the project.
# Parentodo.xcodeproj is generated from project.yml and is not in git, so generate it here.
# project.xcode-cloud.yml layers Cloud-only signing on top of project.yml; local builds and Fastlane do not use it.
set -eu

cd "${CI_PRIMARY_REPOSITORY_PATH}/parentodo-ios"

export HOMEBREW_NO_AUTO_UPDATE=1
export HOMEBREW_NO_INSTALL_CLEANUP=1
brew install xcodegen swiftlint

# The [Firebase] build phase copies the plist for the active configuration;
# pre-copy one so the resource reference exists when xcodegen runs (same as fastlane).
cp GoogleService-Info-dev.plist Parentodo/Resources/GoogleService-Info.plist

xcodegen generate --spec project.xcode-cloud.yml
