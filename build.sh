#!/bin/bash
set -eu
cd "$(dirname "$0")"
APP="build/口述中译英.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" work/voice
cp Info.plist "$APP/Contents/Info.plist"
cp FieldCheck.html "$APP/Contents/Resources/"
swift icon.swift
iconutil -c icns work/voice/VoiceEN.iconset -o "$APP/Contents/Resources/VoiceEN.icns"
compiler=(xcrun swiftc -swift-version 5 -target arm64-apple-macos26.0 -parse-as-library)
ai_sources=(TranslationPlan.swift APIKeyStore.swift AIClient.swift)
speech_sources=(Engine.swift SpeechService.swift)
"${compiler[@]}" "${speech_sources[@]}" SpeechWorker.swift -o build/VoiceENSpeech
codesign --force -s - --identifier local.qk.SpeakMandarinToEnglish.speech build/VoiceENSpeech
cp build/VoiceENSpeech "$APP/Contents/MacOS/"
"${compiler[@]}" "${speech_sources[@]}" SpeechServiceTests.swift -o build/testSpeech
build/testSpeech
"${compiler[@]}" "${speech_sources[@]}" ProgressBanner.swift Preview.swift ProgressTests.swift -o build/testProgress
build/testProgress
"${compiler[@]}" CtrlTap.swift CtrlTapTests.swift -o build/testKeys
build/testKeys
"${compiler[@]}" TemporaryPaste.swift PasteTests.swift -o build/testPaste
build/testPaste
"${compiler[@]}" AIClient.swift AIClientTests.swift -o build/testAIClient
build/testAIClient
"${compiler[@]}" "${ai_sources[@]}" PlanTests.swift -o build/testPlan
build/testPlan
# The keychain test creates a temporary login keychain item. Run it only by hand.
"${compiler[@]}" APIKeyStore.swift KeychainTests.swift -o build/testKeychain
"${compiler[@]}" "${speech_sources[@]}" Target.swift TemporaryPaste.swift Preview.swift Integration.swift -o build/testDisplay
"${compiler[@]}" "${speech_sources[@]}" Verify.swift -o build/verify
"${compiler[@]}" Target.swift TemporaryPaste.swift Preview.swift EditorTests.swift -o build/testEditor
"${compiler[@]}" "${speech_sources[@]}" Target.swift TemporaryPaste.swift Preview.swift CtrlTap.swift InputCheck.swift Setup.swift \
    "${ai_sources[@]}" AISettings.swift ProgressBanner.swift App.swift -o "$APP/Contents/MacOS/VoiceEN"
codesign --force -s - --identifier local.qk.SpeakMandarinToEnglish "$APP"
codesign --verify --deep --strict "$APP"
echo "$APP"
