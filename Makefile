.PHONY: build test verify-scripts run app app-universal dmg dmg-universal clean

export CLANG_MODULE_CACHE_PATH ?= $(CURDIR)/.build/clang-cache
SWIFTPM_CACHE_PATH ?= $(CURDIR)/.build/swiftpm-cache
JSC ?= /System/Library/Frameworks/JavaScriptCore.framework/Versions/A/Helpers/jsc

build:
	mkdir -p "$(CLANG_MODULE_CACHE_PATH)"
	swift build --disable-sandbox --cache-path "$(SWIFTPM_CACHE_PATH)"

test:
	mkdir -p "$(CLANG_MODULE_CACHE_PATH)"
	swift test --disable-sandbox --cache-path "$(SWIFTPM_CACHE_PATH)"

verify-scripts:
	@"$(JSC)" -e 'for (const path of ["Sources/Phon/Resources/Scripts/media-session.js", "Sources/Phon/Resources/Scripts/playback-prebuffer.js", "Sources/Phon/Resources/Scripts/bridge-core.js", "Sources/Phon/Resources/Scripts/audio-engine.js", "Sources/Phon/Resources/Scripts/playlist-api.js"]) { new Function(readFile(path)); print("Syntax OK: " + path); }'

run:
	mkdir -p "$(CLANG_MODULE_CACHE_PATH)"
	swift run --disable-sandbox --cache-path "$(SWIFTPM_CACHE_PATH)" Phon

app:
	./scripts/bundle.sh

app-universal:
	./scripts/bundle.sh --universal

dmg: app
	./scripts/dmg.sh

dmg-universal:
	./scripts/dmg.sh --universal

clean:
	swift package clean
	rm -rf dist
