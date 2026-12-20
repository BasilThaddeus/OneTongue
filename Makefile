.PHONY: project build test install clean

# Generate macOS/OneTongue.xcodeproj (needs: brew install xcodegen)
project:
	cd macOS && xcodegen generate

# Debug build of the input method
build: project
	xcodebuild -project macOS/OneTongue.xcodeproj -scheme OneTongue -configuration Debug \
		-derivedDataPath build -quiet build

# Unit tests for the shared translation logic
test:
	swift test --package-path Packages/TranslationCore

# Build a Release copy and install it into ~/Library/Input Methods
install:
	./scripts/install.sh

clean:
	rm -rf build macOS/OneTongue.xcodeproj Packages/TranslationCore/.build
