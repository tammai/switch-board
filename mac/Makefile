# The project's commands (recorded in .sdlc/config.json). Run from mac/.
# Uses the full Xcode even when xcode-select points at the Command Line Tools.
XCODE_DEV := /Applications/Xcode.app/Contents/Developer
ifneq ($(wildcard $(XCODE_DEV)),)
export DEVELOPER_DIR ?= $(XCODE_DEV)
endif
XCB := xcodebuild -project Switchboard.xcodeproj -scheme Switchboard -destination 'platform=macOS' -derivedDataPath .build/DerivedData $(XCB_EXTRA)

.PHONY: install lint build test
install:
	xcodegen generate
	xcodebuild -resolvePackageDependencies -project Switchboard.xcodeproj -scheme Switchboard -derivedDataPath .build/DerivedData
lint:
	swiftlint lint --strict --quiet
build: Switchboard.xcodeproj
	$(XCB) build
test: Switchboard.xcodeproj
	$(XCB) test
Switchboard.xcodeproj: project.yml
	xcodegen generate
