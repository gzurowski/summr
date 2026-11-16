.PHONY: generate build test run

generate:
	xcodegen generate

build: generate
	xcodebuild -scheme Summr -configuration Debug -derivedDataPath build build

test:
	swift test --package-path Packages/SummrCore

run: build
	# Kill any running instance of Summr before launching the new build.
	@pkill -x Summr || true
	open -n build/Build/Products/Debug/Summr.app
