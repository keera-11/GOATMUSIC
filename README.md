# GOATMUSIC

A music player prototype featuring a built-in synth engine, playback controls, queue switching, and word-by-word lyric highlighting across **macOS (SwiftUI)** and **Android (Kotlin)**.

## Features
* **Synthesized & Local Audio Playback:** Real-time synth note generation alongside local audio playback support.
* **Word-by-Word Lyrics:** Timed line and word highlighting with live lyric offset adjustment (`-100ms` / `+100ms`) and lyric editing.
* **Track Queue & Controls:** Play/pause, previous/next track navigation, scrubbing, and queue selection.

## Project Structure
* `GoatMusicApp.swift` & `ContentView.swift` (or `macos/`) — SwiftUI macOS player using `AVAudioEngine`.
* `android/` — Kotlin Android project using `AudioTrack` for real-time synth playback and interactive lyrics.

## How to Run
* **macOS (Xcode):** Open the SwiftUI app project in Xcode, select **My Mac**, and press `Cmd + R`.
* **Android (Android Studio):** Open the `android/` project folder in Android Studio, allow Gradle to sync, and build/run on an emulator or device.
