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
ai_sources=(TranslationPlan.swift Vocabulary.swift APIKeyStore.swift AIClient.swift)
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
"${compiler[@]}" Vocabulary.swift VocabularyTests.swift -o build/testVocabulary
build/testVocabulary
"${compiler[@]}" TemporaryPaste.swift PasteTests.swift -o build/testPaste
build/testPaste
"${compiler[@]}" AIClient.swift AIClientTests.swift -o build/testAIClient
build/testAIClient
"${compiler[@]}" "${ai_sources[@]}" PlanTests.swift -o build/testPlan
build/testPlan
# Optional test with the installed system translation packs.
"${compiler[@]}" "${speech_sources[@]}" "${ai_sources[@]}" VocabularyIntegration.swift -o build/testVocabularyLocal
# The keychain test creates a temporary login keychain item. Run it only by hand.
"${compiler[@]}" APIKeyStore.swift KeychainTests.swift -o build/testKeychain
"${compiler[@]}" "${speech_sources[@]}" Target.swift TemporaryPaste.swift Preview.swift Integration.swift -o build/testDisplay
"${compiler[@]}" "${speech_sources[@]}" Verify.swift -o build/verify
"${compiler[@]}" Target.swift TemporaryPaste.swift Preview.swift EditorTests.swift -o build/testEditor
"${compiler[@]}" "${speech_sources[@]}" Target.swift TemporaryPaste.swift Preview.swift CtrlTap.swift InputCheck.swift Setup.swift \
    "${ai_sources[@]}" AISettings.swift EditMenu.swift VocabularyEditor.swift ProgressBanner.swift App.swift -o "$APP/Contents/MacOS/VoiceEN"
codesign --force -s - --identifier local.qk.SpeakMandarinToEnglish "$APP"
codesign --verify --deep --strict "$APP"
echo "$APP"

# An opt-in playground with a separate identity. No dictation, hotkeys or stored settings.
if [[ "${1:-}" == "--vocabulary-lab" ]]; then
    LAB="build/词库试用.app"
    mkdir -p "$LAB/Contents/MacOS" "$LAB/Contents/Resources"
    cp "$APP/Contents/Resources/VoiceEN.icns" "$LAB/Contents/Resources/"
    INFO="$LAB/Contents/Info.plist"
    cp Info.plist "$INFO"
    for key in NSAccessibilityUsageDescription NSMicrophoneUsageDescription NSSpeechRecognitionUsageDescription; do
        plutil -remove "$key" "$INFO"
    done
    for key in CFBundleName CFBundleDisplayName; do plutil -replace "$key" -string 词库试用 "$INFO"; done
    plutil -replace CFBundleIdentifier -string local.qk.VoiceENVocabularyLab "$INFO"
    plutil -replace CFBundleExecutable -string VocabularyLab "$INFO"
    "${compiler[@]}" EditMenu.swift Vocabulary.swift VocabularyEditor.swift VocabularyLab.swift -o "$LAB/Contents/MacOS/VocabularyLab"
    codesign --force -s - --identifier local.qk.VoiceENVocabularyLab "$LAB"
    codesign --verify --deep --strict "$LAB"
    echo "$LAB"
fi
