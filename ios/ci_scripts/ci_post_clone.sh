#!/bin/sh
# Xcode Cloud: runs right after the clone. The project is generated (XcodeGen, not tracked), and
# Xcode Cloud never resolves packages on its own, so the pinned versions are put where Xcode reads them.
set -eu
IOS="$CI_PRIMARY_REPOSITORY_PATH/ios"

brew install xcodegen
cd "$IOS"
xcodegen generate

# Pins kept in ci_scripts/Package.resolved: refresh them with `cp BijeKit/Package.resolved ci_scripts/`
# after updating GRDB or Nuke locally.
cp ci_scripts/Package.resolved BijeKit/Package.resolved
mkdir -p Bije.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
cp ci_scripts/Package.resolved Bije.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
