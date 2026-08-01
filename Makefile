PROJECT := Markdraw.xcodeproj
SCHEME := Markdraw
SIMULATOR := platform=iOS Simulator,name=iPad Pro 13-inch (M5),OS=26.5
DERIVED_DATA := DerivedData

.PHONY: generate check check-device build test open clean

generate:
	xcodegen generate

check:
	./scripts/check-environment.sh

check-device:
	./scripts/check-environment.sh --require-device

build: generate
	xcodebuild -project "$(PROJECT)" -scheme "$(SCHEME)" -destination "$(SIMULATOR)" -derivedDataPath "$(DERIVED_DATA)" build

test: generate
	xcodebuild -project "$(PROJECT)" -scheme "$(SCHEME)" -destination "$(SIMULATOR)" -derivedDataPath "$(DERIVED_DATA)" test

open: generate
	open "$(PROJECT)"

clean:
	xcodebuild -project "$(PROJECT)" -scheme "$(SCHEME)" -derivedDataPath "$(DERIVED_DATA)" clean
