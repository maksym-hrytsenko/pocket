# Vulyk hub. Everyday commands:
#   make weekly   sync all apps from GitHub, build, install and launch on the iPhone
#   make local    the same from local working copies (../vulyk-*), for development
#   make build    simulator build (no phone needed)
.PHONY: weekly local sync sync-local project build device status reminder reminder-off new-module icon clean

-include Config/Local.mk
DEVICE ?=
VULYK = python3 tools/vulyk.py
PROJECT = Vulyk.xcodeproj
DERIVED = build/DerivedData
DEVICE_APP = $(DERIVED)/Build/Products/Debug-iphoneos/Vulyk.app
SIM_DESTINATION ?= generic/platform=iOS Simulator
XCODEBUILD = xcodebuild -project $(PROJECT) -scheme Vulyk -derivedDataPath $(DERIVED) -quiet

weekly:
	$(VULYK) sync --pull-hub
	$(MAKE) device

local: sync-local
	$(MAKE) device

sync:
	$(VULYK) sync

sync-local:
	$(VULYK) sync --local

# Regenerates the module glue and Vulyk.xcodeproj from .modules/ (no network).
project:
	$(VULYK) generate
	xcodegen generate --quiet

build: project
	$(XCODEBUILD) -destination '$(SIM_DESTINATION)' build
	@echo "Simulator build OK"

# Builds for the connected iPhone (free Apple ID signing), installs, launches,
# and records when the 7-day signature expires.
device: project
	@UDID=$$($(VULYK) device "$(DEVICE)") || exit 1; \
	echo "▸ build for $$UDID"; \
	$(XCODEBUILD) -configuration Debug -destination "platform=iOS,id=$$UDID" -allowProvisioningUpdates \
		CURRENT_PROJECT_VERSION=$$(date +%Y%m%d%H%M) build || exit 1; \
	echo "▸ install"; \
	xcrun devicectl device install app --device $$UDID $(DEVICE_APP) >/dev/null || exit 1; \
	$(VULYK) signing $(DEVICE_APP) --device $$UDID; \
	echo "▸ launch"; \
	xcrun devicectl device process launch --device $$UDID \
		$$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' $(DEVICE_APP)/Info.plist) >/dev/null \
		|| echo "  (could not launch: unlock the iPhone and open Vulyk manually)"

status:
	@$(VULYK) status

# Daily Mac notification when the installed build is about to expire.
reminder:
	$(VULYK) reminder install

reminder-off:
	$(VULYK) reminder uninstall

# make new-module ID=habits NAME="Звички" [GITHUB=1]
new-module:
	@test -n "$(ID)" || (echo 'Usage: make new-module ID=<id> NAME="<Назва>" [GITHUB=1]' && exit 1)
	$(VULYK) new-module --id "$(ID)" $(if $(NAME),--name "$(NAME)") $(if $(GITHUB),--github)

icon:
	swift tools/make-icon.swift App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png

clean:
	rm -rf build $(PROJECT) Generated App/Generated
