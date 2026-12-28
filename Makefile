USB ?= /opt/homebrew/opt/libusb
BUILD = .build/mimo
APP = Mimo.app/Contents
DYLIB = libusb-1.0.0.dylib
CORE = dashboard.m config.m panel.m personal.m
HEADERS = dashboard.h panel.h personal.h
FRAMEWORKS = -framework AppKit -framework EventKit -framework ScriptingBridge
OBJCFLAGS = -Wall -Wextra -O2 -fobjc-arc -I$(USB)/include
SWIFT = $(wildcard App/*.swift)
SWIFTFLAGS = -target $(shell uname -m)-apple-macosx$(MACOSX_DEPLOYMENT_TARGET) -parse-as-library -swift-version 5 -import-objc-header App/Bridge.h $(FRAMEWORKS)
export MACOSX_DEPLOYMENT_TARGET := $(shell xcrun vtool -show-build $(USB)/lib/$(DYLIB) | awk '/minos/ && $$2+0>v {v=$$2} END {print (v>=14 ? v : "14.0")}')

.DELETE_ON_ERROR:

mimo: mimo.m $(CORE) $(HEADERS) $(BUILD)/CLI.plist Makefile
	$(CC) $(OBJCFLAGS) $(FRAMEWORKS) -L$(USB)/lib -lusb-1.0 $(filter %.m,$^) -Wl,-sectcreate,__TEXT,__info_plist,$(BUILD)/CLI.plist -o $@

$(BUILD)/CLI.plist: App/Info.plist Makefile
	mkdir -p $(BUILD)
	plutil -create xml1 $@
	plutil -insert CFBundleIdentifier -string io.github.azyu.Mimo.cli $@
	plutil -insert CFBundleName -string "Mimo CLI" $@
	for key in NSAppleEventsUsageDescription NSCalendarsFullAccessUsageDescription; do \
		value=$$(plutil -extract $$key raw $<) && plutil -insert $$key -string "$$value" $@ || exit 1; \
	done

$(BUILD)/%.o: %.m $(HEADERS) Makefile
	mkdir -p $(BUILD)
	$(CC) $(OBJCFLAGS) -c $< -o $@

OBJECTS = $(CORE:%.m=$(BUILD)/%.o)

.PHONY: app test
app: $(APP)/MacOS/Mimo

$(BUILD)/Mimo.icns: App/Mimo.svg Makefile
	mkdir -p $(BUILD)/Mimo.iconset
	sips -s format png $< --out $(BUILD)/icon.png >/dev/null
	for n in 16 32 128 256 512; do \
		sips -Z $$n $(BUILD)/icon.png --out $(BUILD)/Mimo.iconset/icon_$$n"x"$$n.png >/dev/null; \
		sips -Z $$((n*2)) $(BUILD)/icon.png --out $(BUILD)/Mimo.iconset/icon_$$n"x"$$n@2x.png >/dev/null; \
	done
	iconutil -c icns $(BUILD)/Mimo.iconset -o $@

$(APP)/MacOS/Mimo: $(OBJECTS) $(SWIFT) App/Bridge.h App/Info.plist $(BUILD)/Mimo.icns $(USB)/lib/$(DYLIB) Makefile
	mkdir -p $(APP)/MacOS $(APP)/Frameworks $(APP)/Resources
	cp App/Info.plist $(APP)/
	plutil -replace LSMinimumSystemVersion -string $(MACOSX_DEPLOYMENT_TARGET) $(APP)/Info.plist
	cp $(BUILD)/Mimo.icns $(USB)/COPYING $(APP)/Resources/
	cp -fL $(USB)/lib/$(DYLIB) $(APP)/Frameworks/$(DYLIB)
	chmod u+w $(APP)/Frameworks/$(DYLIB)
	install_name_tool -id @rpath/$(DYLIB) $(APP)/Frameworks/$(DYLIB)
	codesign --force --sign - $(APP)/Frameworks/$(DYLIB)
	swiftc $(SWIFTFLAGS) -O $(SWIFT) $(OBJECTS) $(APP)/Frameworks/$(DYLIB) -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o $@
	codesign --force --sign - $(dir $(APP))

$(BUILD)/Tests: $(OBJECTS) $(SWIFT) App/Bridge.h Tests/*.swift Makefile
	swiftc $(SWIFTFLAGS) $(filter-out App/Mimo.swift,$(SWIFT)) Tests/*.swift $(OBJECTS) -L$(USB)/lib -lusb-1.0 -o $@

test: mimo $(BUILD)/Tests
	./mimo --self-test
	$(BUILD)/Tests
