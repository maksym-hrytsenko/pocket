# Pocket hub. Everyday commands:
#   make weekly   sync all apps from GitHub, build, install and launch on the iPhone
#   make local    the same from local working copies (../pocket-*), for development
#   make build    simulator build (no phone needed)
.PHONY: weekly local sync sync-local project build device status reminder reminder-off new-module icon clean

-include Config/Local.mk
DEVICE ?=
POCKET = python3 tools/pocket.py
PROJECT = Pocket.xcodeproj
DERIVED = build/DerivedData
DEVICE_APP = $(DERIVED)/Build/Products/Debug-iphoneos/Pocket.app
SIM_DESTINATION ?= generic/platform=iOS Simulator
XCODEBUILD = xcodebuild -project $(PROJECT) -scheme Pocket -derivedDataPath $(DERIVED) -quiet

weekly:
	$(POCKET) sync --pull-hub
	$(MAKE) device

local: sync-local
	$(MAKE) device

sync:
	$(POCKET) sync

sync-local:
	$(POCKET) sync --local

# Regenerates the module glue and Pocket.xcodeproj from .modules/ (no network).
project:
	$(POCKET) generate
	xcodegen generate --quiet

build: project
	$(XCODEBUILD) -destination '$(SIM_DESTINATION)' build
	@echo "Simulator build OK"

# Builds for the connected iPhone (free Apple ID signing), installs, launches,
# and records when the 7-day signature expires. Profiles with less than 6 days
# left are renewed first (Xcode would otherwise reuse them until they expire).
device: project
	@UDID=$$($(POCKET) device "$(DEVICE)") || exit 1; \
	$(POCKET) renew-profiles || exit 1; \
	echo "▸ build for $$UDID"; \
	$(XCODEBUILD) -configuration Debug -destination "platform=iOS,id=$$UDID" -allowProvisioningUpdates \
		CURRENT_PROJECT_VERSION=$$(date +%Y%m%d%H%M) build || exit 1; \
	echo "▸ install"; \
	xcrun devicectl device install app --device $$UDID $(DEVICE_APP) >/dev/null || exit 1; \
	$(POCKET) signing $(DEVICE_APP) --device $$UDID; \
	echo "▸ launch"; \
	xcrun devicectl device process launch --device $$UDID \
		$$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' $(DEVICE_APP)/Info.plist) >/dev/null \
		|| echo "  (could not launch: unlock the iPhone and open Pocket manually)"

status:
	@$(POCKET) status

# Daily Mac notification when the installed build is about to expire.
reminder:
	$(POCKET) reminder install

reminder-off:
	$(POCKET) reminder uninstall

# make new-module ID=habits NAME="Звички" [GITHUB=1]
new-module:
	@test -n "$(ID)" || (echo 'Usage: make new-module ID=<id> NAME="<Назва>" [GITHUB=1]' && exit 1)
	$(POCKET) new-module --id "$(ID)" $(if $(NAME),--name "$(NAME)") $(if $(GITHUB),--github)

# Re-renders the hub icon from the embedded modules' icons (also done by `make project`).
icon:
	$(POCKET) icon --force

clean:
	rm -rf build $(PROJECT) Generated App/Generated
