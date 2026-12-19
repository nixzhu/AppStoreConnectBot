# Release-build AppStoreConnectBot and install the binary onto PATH.
# Default install location is ~/.local/bin. Override with PREFIX or BINDIR.

PREFIX ?= $(HOME)/.local
BINDIR ?= $(PREFIX)/bin
PRODUCT := AppStoreConnectBot
CONFIGURATION := release

.PHONY: release install uninstall clean format outdated

release:
	swift build -c $(CONFIGURATION) --product $(PRODUCT)

install: release
	bin_path="$$(swift build -c $(CONFIGURATION) --product $(PRODUCT) --show-bin-path)/$(PRODUCT)"; \
	install -d "$(BINDIR)"; \
	install -m 755 "$$bin_path" "$(BINDIR)/$(PRODUCT)"

uninstall:
	rm -f "$(BINDIR)/$(PRODUCT)"

clean:
	swift package clean

format:
	swiftformat .

outdated:
	swift-outdated --ignore-prerelease
