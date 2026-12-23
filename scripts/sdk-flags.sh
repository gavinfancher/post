#!/bin/sh
# Linker flags that record the SDK post is really built with. SwiftPM's default build system stamps the
# deployment target (15.0) as the SDK version instead, and macOS then gives the app its pre-26 look:
# small, flat window buttons for one. The minimum macOS (Package.swift) stays as it is.
# Check with: vtool -show-build build/post.app/Contents/MacOS/Post
echo "-Xlinker -platform_version -Xlinker macos -Xlinker 15.0 -Xlinker $(xcrun --sdk macosx --show-sdk-version)"
