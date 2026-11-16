LSREGISTER := /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

.PHONY: generate build test run install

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
