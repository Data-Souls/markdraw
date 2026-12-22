PROJECT := Markdraw.xcodeproj
SCHEME := Markdraw
SIMULATOR := platform=iOS Simulator,name=iPad Pro 13-inch (M5),OS=26.5
DERIVED_DATA := DerivedData
TEST_RESULTS := $(DERIVED_DATA)/TestResults
LOG_SUBSYSTEM := com.gustavoalmeida.markdraw
LOG_HISTORY ?= 1h

.PHONY: generate check check-verbose check-device build test logs logs-history open clean

generate:
	xcodegen generate

check:
	./scripts/check-environment.sh

check-verbose:
	./scripts/check-environment.sh --verbose

check-device:
	./scripts/check-environment.sh --require-device

build: generate
	xcodebuild -project "$(PROJECT)" -scheme "$(SCHEME)" -destination "$(SIMULATOR)" -derivedDataPath "$(DERIVED_DATA)" build

test: generate
	@mkdir -p "$(TEST_RESULTS)"
	@result_bundle="$(TEST_RESULTS)/Markdraw-$$(date +%Y%m%d-%H%M%S).xcresult"; \
	printf "Test result bundle: %s\n" "$$result_bundle"; \
	xcodebuild -project "$(PROJECT)" -scheme "$(SCHEME)" -destination "$(SIMULATOR)" -derivedDataPath "$(DERIVED_DATA)" -resultBundlePath "$$result_bundle" -collect-test-diagnostics on-failure test

logs:
	xcrun simctl spawn booted log stream --style compact --level debug --predicate 'subsystem == "$(LOG_SUBSYSTEM)"'

logs-history:
	xcrun simctl spawn booted log show --style compact --debug --info --last "$(LOG_HISTORY)" --predicate 'subsystem == "$(LOG_SUBSYSTEM)"'

open: generate
	open "$(PROJECT)"

clean:
	xcodebuild -project "$(PROJECT)" -scheme "$(SCHEME)" -derivedDataPath "$(DERIVED_DATA)" clean
