# Shortcuts for the `sign` command, the Mac app and the iPhone app. `make` lists them.
PYTHON  := /usr/bin/python3
APPS    ?= /Applications
DERIVED := mac/build/derived
# The brackets keep pkill/pgrep from matching the shell that runs them.
RUNNING := [S]ign.app/Contents/MacOS/Sign$$

.DEFAULT_GOAL := help
.PHONY: help install run test test-sync test-store mac mac-dev mac-open mac-stop mac-restart mac-xcode mac-project ios ios-xcode

help: ## Show this list
	@awk -F ':.*## ' '/^[a-z-]+:.*## / { printf "  \033[1mmake %-12s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

install: ## Install dependencies and link `sign` into ~/.local/bin
	./install.sh

run: ## Open the terminal menu, or sign one app: make run IPA=path/to/app.ipa
	@bin/sign $${IPA:+"$$IPA"}

test: ## Run the tests of the Python core
	$(PYTHON) -m unittest discover -s tests

test-sync: ## Test the sync between Mac and iPhone, with its Worker on this Mac (needs Node.js)
	sync/test.sh

test-store: ## Test how both apps read and store the app sources
	cd ios/AltSourceKit && swift test

mac: ## Build the iPhone app and the Mac app that includes it, install the Mac app and open it (other folder: APPS=~/Applications)
	mac/build.sh $(APPS)
	@$(MAKE) --no-print-directory mac-restart

mac-dev: mac-project ## Run a debug build with the Python code of this folder, without installing it (Ctrl-C quits)
	xcodebuild -project mac/Sign.xcodeproj -scheme Sign -configuration Debug -derivedDataPath $(DERIVED) \
	  -destination 'platform=macOS,arch=arm64' -quiet build
	@$(MAKE) --no-print-directory mac-stop
	SIGN_CORE=$(CURDIR) $(DERIVED)/Build/Products/Debug/Sign.app/Contents/MacOS/Sign

mac-open: ## Open the installed Mac app
	@# Right after quitting, macOS still refuses to open the app for a moment (error -600).
	@for i in 1 2 3 4 5 6 7 8 9; do open $(APPS)/Sign.app 2>/dev/null && exit 0; sleep 0.5; done; open $(APPS)/Sign.app

mac-stop: ## Quit the Mac app
	@pkill -f '$(RUNNING)' || true
	@for i in 1 2 3 4 5 6 7 8 9 10; do pgrep -f '$(RUNNING)' >/dev/null || exit 0; sleep 0.5; done; \
	  echo "Sign.app is still running. Quit it yourself and try again." >&2; exit 1

mac-restart: ## Restart the installed Mac app
	@$(MAKE) --no-print-directory mac-stop
	@$(MAKE) --no-print-directory mac-open

mac-xcode: mac-project ## Open the project in Xcode
	@open mac/Sign.xcodeproj

# Always regenerated, so new source files are picked up.
mac-project:
	@command -v xcodegen >/dev/null || brew install xcodegen
	@mkdir -p mac/build
	cd mac && xcodegen generate --quiet

ios: ## Build the iPhone app as an unsigned IPA (then: make run IPA=ios/build/Sign.ipa)
	ios/build.sh

ios-xcode: ## Open the iPhone project in Xcode
	@open ios/Sign.xcodeproj
