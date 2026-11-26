LSREGISTER := /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
VERSION := $(shell sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)
RELEASE := build/release

TEAM_ID ?=
NOTARY_ARGS ?= --keychain-profile notary

.PHONY: generate build test run install release version

generate:
	xcodegen generate

build: generate
	xcodebuild -scheme Summr -configuration Debug -derivedDataPath build build

test:
	swift test --package-path Packages/SummrCore

# Quits a running copy first, so open launches the new build instead of activating the old one
run: build
	@pkill -x Summr || true
	open -n build/Build/Products/Debug/Summr.app

# Installs a release build to `/Applications` as the only copy Finder opens files with
install: generate
	xcodebuild -scheme Summr -configuration Release -derivedDataPath build build
	@pkill -x Summr || true
	rm -rf /Applications/Summr.app
	ditto build/Build/Products/Release/Summr.app /Applications/Summr.app
	for app in build/Build/Products/*/Summr.app; do $(LSREGISTER) -u "$$app" 2>/dev/null || true; done
	$(LSREGISTER) -f /Applications/Summr.app
	# Refreshes the Services menu, so Finder offers "Verify with Summr" without a log out
	/System/Library/CoreServices/pbs -update

# Generate a notarized release build
release: generate
	@test -n "$(TEAM_ID)" || { echo "Set TEAM_ID to your Apple Developer team ID" >&2; exit 1; }
	rm -rf $(RELEASE)
	xcodebuild archive -scheme Summr -configuration Release -derivedDataPath build \
		-archivePath $(RELEASE)/Summr.xcarchive \
		DEVELOPMENT_TEAM=$(TEAM_ID) CODE_SIGN_IDENTITY="Developer ID Application" \
		ENABLE_HARDENED_RUNTIME=YES OTHER_CODE_SIGN_FLAGS=--timestamp
	ditto $(RELEASE)/Summr.xcarchive/Products/Applications/Summr.app $(RELEASE)/Summr.app
	ditto -c -k --keepParent $(RELEASE)/Summr.app $(RELEASE)/notarize.zip
	xcrun notarytool submit $(RELEASE)/notarize.zip --wait $(NOTARY_ARGS)
	xcrun stapler staple $(RELEASE)/Summr.app
	spctl --assess --type execute --verbose $(RELEASE)/Summr.app
	ditto -c -k --keepParent $(RELEASE)/Summr.app $(RELEASE)/Summr-$(VERSION).zip
	rm $(RELEASE)/notarize.zip
	# From the release folder, so the file names the zip without a path
	cd $(RELEASE) && shasum -a 256 Summr-$(VERSION).zip > Summr-$(VERSION).zip.sha256

version:
	@echo $(VERSION)
