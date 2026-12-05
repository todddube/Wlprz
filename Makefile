# Wlprz for macOS
#
# The Xcode project is GENERATED from project.yml. Never hand-edit the
# .xcodeproj — regenerate it.

PROJECT := Wlprz.xcodeproj
SCHEME  := Wlprz
# DerivedData lives outside the repo: ~/Documents is iCloud-synced, and the
# FinderInfo xattrs it stamps make codesign fail with "resource fork ... not allowed".
DERIVED := $(HOME)/Library/Developer/Xcode/DerivedData/Wlprz-build
APP     := $(DERIVED)/Build/Products/Debug/Wlprz.app
# Versioning: the version is MARKETING_VERSION in project.yml (MAJOR.MINOR.PATCH); the
# build number is the commit count of HEAD. It grows with each commit on main, but a
# rebase/squash or a shallow clone lowers it, so releases refuse a dirty tree.
VERSION := $(shell sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"/\1/p' project.yml)
BUILD   := $(shell git rev-list --count HEAD 2>/dev/null || echo 1)
XCFLAGS := CURRENT_PROJECT_VERSION=$(BUILD)

.PHONY: all generate build test run icon release dist clean distclean version set-version

all: build

# iCloud can leave stale conflict copies ("Wlprz 2.xcodeproj") when XcodeGen
# rewrites the project mid-sync; they are always safe to delete.
generate:
	@rm -rf "Wlprz [0-9]*.xcodeproj" "project [0-9]*.yml"
	xcodegen generate --spec project.yml

build: generate
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-derivedDataPath $(DERIVED) $(XCFLAGS) build

test: generate
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-derivedDataPath $(DERIVED) $(XCFLAGS) test

run: build
	@pkill -x Wlprz || true
	open $(APP)

icon:
	swift Scripts/make-appicon.swift Wlprz/Resources/Assets.xcassets/AppIcon.appiconset

# Signs with the keychain's Developer ID; override with `make dist DEV_TEAM=XXXXXXXXXX`.
ifeq ($(origin DEV_TEAM),undefined)
DEV_TEAM := $(shell security find-identity -v -p codesigning | sed -n 's/.*"Developer ID Application: .*(\([A-Z0-9]\{10\}\))".*/\1/p' | head -1)
endif
DIST_APP := build/dist/Wlprz.app
# Only a notarized build gets the release name, so an unnotarized zip can't be uploaded by mistake.
ZIP      := build/Wlprz-$(VERSION)$(if $(NOTARY_PROFILE),,-unnotarized).zip

release: generate
	@git diff --quiet HEAD || (echo "release: commit your changes first (build number = HEAD commit count)" && exit 1)
	@test -n "$(DEV_TEAM)" || (echo "release: no Developer ID Application identity in the keychain" && exit 1)
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release \
		-derivedDataPath $(DERIVED) $(XCFLAGS) DEVELOPMENT_TEAM=$(DEV_TEAM) \
		archive -archivePath build/Wlprz.xcarchive

# The downloadable build. With NOTARY_PROFILE (a `xcrun notarytool store-credentials`
# profile) it is notarized and stapled: build/Wlprz-<version>.zip. Without it you get
# build/Wlprz-<version>-unnotarized.zip, which Gatekeeper blocks until the user allows it in
# System Settings > Privacy & Security (no Control-click bypass since macOS 15).
dist: release
	rm -rf build/dist && mkdir -p build/dist
	rm -f build/Wlprz-*.zip
	ditto build/Wlprz.xcarchive/Products/Applications/Wlprz.app $(DIST_APP)
	codesign --verify --strict --deep $(DIST_APP)
	@# Notarization rejects get-task-allow, and a lost sandbox entitlement would ship silently.
	@ents=$$(codesign -d --entitlements - --xml $(DIST_APP) 2>/dev/null); \
		echo "$$ents" | grep -q 'com.apple.security.app-sandbox' || { echo "dist: app sandbox entitlement missing"; exit 1; }; \
		if echo "$$ents" | grep -q 'get-task-allow'; then echo "dist: get-task-allow is set"; exit 1; fi
	ditto -c -k --keepParent $(DIST_APP) $(ZIP)
	@if [ -n "$(NOTARY_PROFILE)" ]; then \
		out=$$(xcrun notarytool submit $(ZIP) --keychain-profile "$(NOTARY_PROFILE)" --wait --output-format plist); \
		id=$$(echo "$$out" | plutil -extract id raw - 2>/dev/null); \
		status=$$(echo "$$out" | plutil -extract status raw - 2>/dev/null); \
		if [ "$$status" != "Accepted" ]; then \
			echo "dist: notarization $${status:-failed}"; \
			if [ -n "$$id" ]; then xcrun notarytool log "$$id" --keychain-profile "$(NOTARY_PROFILE)"; fi; \
			rm -f $(ZIP); exit 1; \
		fi; \
		xcrun stapler staple $(DIST_APP) && xcrun stapler validate $(DIST_APP) && \
			spctl -a -t exec -vv $(DIST_APP) && \
			ditto -c -k --keepParent $(DIST_APP) $(ZIP) || { rm -f $(ZIP); exit 1; }; \
	else echo "dist: NOT notarized (set NOTARY_PROFILE to notarize); don't publish this zip"; fi
	@shasum -a 256 $(ZIP)

version:
	@echo "Wlprz $(VERSION) ($(BUILD))"

# make set-version V=0.5.1  (semantic version: MAJOR.MINOR.PATCH)
set-version:
	@echo "$(V)" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$$' || \
		(echo "usage: make set-version V=MAJOR.MINOR.PATCH, e.g. V=0.5.1" && exit 1)
	sed -i '' 's/^\( *MARKETING_VERSION: *\)".*"/\1"$(V)"/' project.yml
	@grep -q 'MARKETING_VERSION: "$(V)"' project.yml || (echo "set-version: project.yml not updated" && exit 1)
	@$(MAKE) --no-print-directory version

clean:
	rm -rf build $(DERIVED)

distclean: clean
	rm -rf $(PROJECT)
