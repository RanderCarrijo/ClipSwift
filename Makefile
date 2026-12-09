SWIFTC ?= swiftc
ARCH ?= $(shell uname -m)
APP = build/ClipSwift.app
CORE = Sources/Core/SwipeRecognizer.swift
SOURCES = $(CORE) $(wildcard Sources/App/*.swift)
SIGN_IDENTITY ?= -
INSTALL_DIR ?= /Applications
NOTARY_PROFILE ?= clipswift-notary
ifeq ($(SIGN_IDENTITY),-)
SIGN_FLAGS = --force --sign -
else
SIGN_FLAGS = --force --options runtime --timestamp --sign "$(SIGN_IDENTITY)"
endif

.PHONY: app test clean install notarize
app: $(APP)/Contents/MacOS/ClipSwift

$(APP)/Contents/MacOS/ClipSwift: $(SOURCES) Resources/Info.plist Resources/AppIcon.icns LICENSE Makefile
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	$(SWIFTC) -swift-version 5 -parse-as-library -Osize -whole-module-optimization -target $(ARCH)-apple-macos13.0 $(SOURCES) -o "$@" -framework AppKit -framework ApplicationServices -framework Carbon -framework ServiceManagement
	cp Resources/Info.plist "$(APP)/Contents/Info.plist"
	cp LICENSE "$(APP)/Contents/Resources/"
	cp Resources/AppIcon.icns "$(APP)/Contents/Resources/AppIcon.icns"
	plutil -lint "$(APP)/Contents/Info.plist"
	codesign $(SIGN_FLAGS) "$(APP)"
	codesign --verify --deep --strict "$(APP)"

test:
	mkdir -p build
	$(SWIFTC) -swift-version 5 -O -parse-as-library $(CORE) Tests/SwipeTests.swift -o build/SwipeTests
	./build/SwipeTests

notarize: app
	@test "$(SIGN_IDENTITY)" != "-" || { echo "Error: pass SIGN_IDENTITY=\"Developer ID Application: ...\""; exit 1; }
	ditto -c -k --keepParent "$(APP)" build/ClipSwift-notarize.zip
	xcrun notarytool submit build/ClipSwift-notarize.zip --keychain-profile "$(NOTARY_PROFILE)" --wait
	rm -f build/ClipSwift-notarize.zip
	xcrun stapler staple "$(APP)"
	xcrun stapler validate "$(APP)"
	spctl -a -vv "$(APP)"

install: app
	pkill -x ClipSwift || true
	sleep 1
	mkdir -p "$(INSTALL_DIR)"
	rm -rf "$(INSTALL_DIR)/ClipSwift.app"
	ditto "$(APP)" "$(INSTALL_DIR)/ClipSwift.app"
	touch "$(INSTALL_DIR)/ClipSwift.app"
	/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$(INSTALL_DIR)/ClipSwift.app"
	open "$(INSTALL_DIR)/ClipSwift.app"

clean:
	rm -rf build
