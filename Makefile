.PHONY: check-release-credentials beta release promote plan-beta test dev dev-open check-release-source

build/tools/schnaps-release: Sources/MeasurementCore/ReleaseChannel.swift Sources/MeasurementCore/ReleaseFeed.swift Scripts/Publish/Preflight.swift Scripts/Publish/Signing.swift Scripts/Publish/main.swift
	@mkdir -p build/tools
	swiftc -swift-version 6 -parse-as-library $^ -o $@

check-release-credentials: build/tools/schnaps-release
	@build/tools/schnaps-release check-release-credentials

beta: check-release-source build/tools/schnaps-release
	@build/tools/schnaps-release beta $(ARGS)

release: check-release-source build/tools/schnaps-release
	@build/tools/schnaps-release stable $(ARGS)

promote: check-release-source build/tools/schnaps-release
	@build/tools/schnaps-release promote $(ARGS)

check-release-source:
	@sh Scripts/check-release-source.sh

plan-beta: build/tools/schnaps-release
	@build/tools/schnaps-release beta --plan $(ARGS)

test:
	swift test

dev: dev-open

dev-open:
	swift Scripts/build-app.swift --install-debug
	open /Applications/SchnapsDebug.app
