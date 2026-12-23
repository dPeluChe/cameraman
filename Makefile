.PHONY: help release check build build-arm verify dmg notarize install ffmpeg clean clean-build open-dist

XCODE_PROJECT := CameramanApp/CameramanApp.xcodeproj
DERIVED       := CameramanApp/build

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

# Sub-makes keep the order under `make -j`. Nothing is published: no tag, no GitHub release.
release: ## Everything: check, build, verify, DMG, notarize, clean up, install in /Applications
	@$(MAKE) check
	@$(MAKE) build
	@$(MAKE) verify
	@$(MAKE) dmg
	@$(MAKE) notarize
	@$(MAKE) clean-build
	@$(MAKE) install

check: ## Check certificate, notary profile, tools and a clean tree
	./scripts/release-check.sh

build: ffmpeg ## Universal Release build signed with Developer ID
	./scripts/build-release.sh

build-arm: ffmpeg ## Native arm64 Release build with the development certificate (local use)
	xcodebuild -project $(XCODE_PROJECT) -scheme CameramanApp -configuration Release -destination 'platform=macOS' -derivedDataPath $(DERIVED) clean build

verify: ## Check that the build would pass notarization
	./scripts/verify-release.sh

dmg: ## Package the existing build into a signed DMG in dist/
	./scripts/build-dmg.sh

notarize: ## Send the newest DMG to Apple and staple the ticket
	./scripts/notarize-dmg.sh

install: ## Install the newest notarized DMG in /Applications
	./scripts/install-app.sh

ffmpeg: ## Build the bundled LGPL ffmpeg (Vendor/ffmpeg/ffmpeg) if it is missing
	@test -x Vendor/ffmpeg/ffmpeg || ./scripts/build-ffmpeg.sh

clean-build: ## Remove release build leftovers; keeps the DMGs
	./scripts/clean-release.sh

clean: ## Remove every build output: release, Debug (build/) and DMGs
	./scripts/clean-release.sh --all

open-dist: ## Open the dist/ folder in Finder
	open dist
