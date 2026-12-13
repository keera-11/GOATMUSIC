import SwiftUI
import AVFoundation
import Combine
import UniformTypeIdentifiers

enum MusicSource: String, CaseIterable, Identifiable {
    case synth = "Goat Synth"
    case spotify = "Spotify"
    case ytMusic = "YouTube Music"
    case local = "Local Audio"
    var id: String { rawValue }
}

struct LyricWord: Identifiable, Equatable {
    let id = UUID()
    let word: String
    let start: TimeInterval
    let end: TimeInterval
}

struct LyricLine: Identifiable, Equatable {
    let id = UUID()
    let start: TimeInterval
    let end: TimeInterval
    let words: [LyricWord]
    let isBreak: Bool
}

struct SongTrack: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var source: MusicSource
    var urlString: String
    var localURL: URL?
    var bpm: Double
    var midi: Int
    var lines: [LyricLine]
}

enum LyricMaker {
    static func build(from raw: String, duration: TimeInterval) -> [LyricLine] {
        let total = max(20, duration)
        let parts = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let fallback = [
            "Neon rain is falling on the glass",
            "Every word we whisper turns to light",
            "...",
            "Hold the rhythm as the city slows down",
            "We are floating in the midnight sound"
        ]
        let list = parts.isEmpty ? fallback : parts
        let step = total / Double(list.count)
        return list.enumerated().map { idx, text in
            let s = Double(idx) * step
            let e = Double(idx + 1) * step
            if text == "..." || text == "---" {
                return LyricLine(start: s, end: e, words: [], isBreak: true)
            }
            let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            let wStart = s + min(0.15, step * 0.05)
            let wEnd = max(wStart + 0.4, e - min(0.25, step * 0.1))
            let wSpan = max(0.3, wEnd - wStart) / Double(max(1, tokens.count))
            let words = tokens.enumerated().map { wIdx, tok in
                let a = wStart + Double(wIdx) * wSpan
                let b = min(wEnd, a + max(0.08, wSpan))
                return LyricWord(word: tok, start: a, end: b)
            }
            return LyricLine(start: s, end: e, words: words, isBreak: false)
        }
    }
}

@MainActor
final class PlayerModel: ObservableObject {
    @Published var tracks: [SongTrack] = []
    @Published var index: Int = 0
    @Published var time: TimeInterval = 0
    @Published var isPlaying: Bool = false
    @Published var offsetMs: Double = 0
    @Published var vol: Double = 0.75 {
        didSet {
            synthPlayer.volume = Float(vol * 0.35)
            filePlayer.volume = Float(vol)
        }
    }
    @Published var status: String = "Ready"
    @Published var showAdd: Bool = false
    @Published var showEdit: Bool = false
    @Published var showServices: Bool = false
    @Published var showQueue: Bool = false
    @Published var spotifyInfo: String = ""
    @Published var ytInfo: String = ""

    private let audioEngine = AVAudioEngine()
    private let synthPlayer = AVAudioPlayerNode()
    private let filePlayer = AVAudioPlayerNode()
    private var fileRef: AVAudioFile?
    private var useFile: Bool = false
    private var clock: Timer?
    private var lastDate: Date?
    private var phase: Double = 0

    init() {
        let l1 = "Neon rain is falling on the glass\nEvery word we whisper turns to light\n...\nHold the rhythm as the city slows down\nWe are floating in the midnight sound"
        let l2 = "Velvet echoes through the quiet hall\nChasing shadows till the morning call\n...\nFeel the pulse beneath your feet tonight\nEvery syllable shines so clear and bright"
        tracks = [
            SongTrack(title: "Glass & Neon", artist: "GoatMusic Studio", album: "Liquid Frequencies", duration: 90, source: .spotify, urlString: "https://open.spotify.com", localURL: nil, bpm: 96, midi: 60, lines: LyricMaker.build(from: l1, duration: 90)),
            SongTrack(title: "Velvet Echoes", artist: "GoatMusic Collective", album: "Midnight Sessions", duration: 90, source: .ytMusic, urlString: "https://music.youtube.com", localURL: nil, bpm: 88, midi: 57, lines: LyricMaker.build(from: l2, duration: 90))
        ]
        setupAudio()
        loadTrack(at: 0, playNow: false)
    }

    var current: SongTrack { tracks[index] }
    var syncedNow: TimeInterval { max(0, time + offsetMs / 1000.0) }
    var activeLine: Int {
        let t = syncedNow
        for (i, line) in current.lines.enumerated() {
            if t >= line.start && t < line.end { return i }
        }
        return max(0, current.lines.count - 1)
    }

    private func setupAudio() {
        audioEngine.attach(synthPlayer)
        audioEngine.attach(filePlayer)
        if let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2) {
            audioEngine.connect(synthPlayer, to: audioEngine.mainMixerNode, format: fmt)
            audioEngine.connect(filePlayer, to: audioEngine.mainMixerNode, format: fmt)
        }
        synthPlayer.volume = Float(vol * 0.35)
        filePlayer.volume = Float(vol)
    }

    func loadTrack(at idx: Int, playNow: Bool) {
        guard tracks.indices.contains(idx) else { return }
        stopAudio()
        index = idx
        time = 0
        useFile = false
        fileRef = nil
        if let url = tracks[idx].localURL, let f = try? AVAudioFile(forReading: url) {
            fileRef = f
            tracks[idx].duration = max(1, Double(f.length) / f.processingFormat.sampleRate)
            useFile = true
        }
        status = "Loaded \(tracks[idx].title)"
        if playNow { playAudio() }
    }

    func playAudio() {
        guard !isPlaying else { return }
        if !audioEngine.isRunning { try? audioEngine.start() }
        if useFile, let f = fileRef {
            let sr = f.processingFormat.sampleRate
            let start = AVAudioFramePosition(max(0, min(time, current.duration - 0.1)) * sr)
            let len = max(1, f.length - start)
            filePlayer.stop()
            filePlayer.scheduleSegment(f, startingFrame: start, frameCount: AVAudioFrameCount(len), at: nil)
            filePlayer.play()
        } else {
            fillSynth()
            synthPlayer.play()
        }
        isPlaying = true
        lastDate = Date()
        startClock()
    }

    func pauseAudio() {
        guard isPlaying else { return }
        isPlaying = false
        stopClock()
        filePlayer.pause()
        synthPlayer.pause()
    }

    func stopAudio() {
        isPlaying = false
        stopClock()
        filePlayer.stop()
        synthPlayer.stop()
    }

    func toggle() { isPlaying ? pauseAudio() : playAudio() }

    func seek(to t: TimeInterval) {
        time = max(0, min(t, current.duration))
        lastDate = Date()
        if isPlaying { pauseAudio(); playAudio() }
    }

    func jumpLine(_ idx: Int) {
        guard current.lines.indices.contains(idx) else { return }
        seek(to: max(0, current.lines[idx].start - offsetMs / 1000.0))
        if !isPlaying { playAudio() }
    }

    func next() { loadTrack(at: (index + 1) % tracks.count, playNow: isPlaying) }
    func prev() { loadTrack(at: (index - 1 + tracks.count) % tracks.count, playNow: isPlaying) }

    func addTrack(title: String, artist: String, album: String, source: MusicSource, urlString: String, localURL: URL?, rawLyrics: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "New Song" : title
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Goat Artist" : artist
        let al = album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Single" : album
        var dur: TimeInterval = 90
        if let localURL, let f = try? AVAudioFile(forReading: localURL) {
            dur = max(1, Double(f.length) / f.processingFormat.sampleRate)
        }
        let song = SongTrack(title: t, artist: a, album: al, duration: dur, source: source, urlString: urlString, localURL: localURL, bpm: 96, midi: 60, lines: LyricMaker.build(from: rawLyrics, duration: dur))
        tracks.append(song)
        loadTrack(at: tracks.count - 1, playNow: true)
    }

    func updateLyrics(_ raw: String) {
        tracks[index].lines = LyricMaker.build(from: raw, duration: current.duration)
        status = "Updated lyrics"
    }

    func clockText(_ sec: TimeInterval) -> String {
        let s = max(0, Int(sec))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func fillSynth() {
        let sr: Double = 44100
        let frames: AVAudioFrameCount = 22050
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2), let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames) else { return }
        buf.frameLength = frames
        let beat = 60.0 / max(60.0, current.bpm)
        let notes = [0.0, 3.0, 7.0, 10.0, 12.0]
        let root = 440.0 * pow(2.0, Double(current.midi - 69) / 12.0)
        for i in 0..<Int(frames) {
            let t = Double(i) / sr
            let stepIdx = Int((time + t) / (beat * 0.5)) % notes.count
            let freq = root * pow(2.0, notes[stepIdx] / 12.0)
            let env = 0.14 * (0.65 + 0.35 * sin(2.0 * .pi * (time + t) / beat))
            let sample = Float(sin(phase) * env)
            phase += 2.0 * .pi * freq / sr
            if phase > 6283.0 { phase -= 6283.0 }
            buf.floatChannelData?[0][i] = sample
            buf.floatChannelData?[1][i] = sample
        }
        synthPlayer.scheduleBuffer(buf) { [weak self] in
            Task { @MainActor in
                guard let self, self.isPlaying, !self.useFile else { return }
                self.fillSynth()
            }
        }
    }

    private func startClock() {
        stopClock()
        clock = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                let now = Date()
                let dt = now.timeIntervalSince(self.lastDate ?? now)
                self.lastDate = now
                if self.useFile, let f = self.fileRef, let rt = self.filePlayer.lastRenderTime, let pt = self.filePlayer.playerTime(forNodeTime: rt) {
                    self.time = min(self.current.duration, max(0, Double(pt.sampleTime) / f.processingFormat.sampleRate))
                } else {
                    self.time += max(0, dt)
                }
                if self.time >= self.current.duration {
                    self.time = self.current.duration
                    self.pauseAudio()
                    self.next()
                }
            }
        }
    }

    private func stopClock() {
        clock?.invalidate()
        clock = nil
    }
}

struct ContentView: View {
    @StateObject private var model = PlayerModel()

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.12, green: 0.10, blue: 0.24), Color(red: 0.05, green: 0.06, blue: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                topBar
                HStack(alignment: .top, spacing: 16) {
                    playerBox.frame(maxWidth: 360)
                    lyricsBox.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(16)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $model.showAdd) {
            AddTrackView { title, artist, album, source, urlString, localURL, rawLyrics in
                model.addTrack(title: title, artist: artist, album: album, source: source, urlString: urlString, localURL: localURL, rawLyrics: rawLyrics)
            }
        }
        .sheet(isPresented: $model.showEdit) {
            let initialText = model.current.lines.map { $0.isBreak ? "..." : $0.words.map(\.word).joined(separator: " ") }.joined(separator: "\n")
            EditLyricsView(initial: initialText) { model.updateLyrics($0) }
        }
        .sheet(isPresented: $model.showServices) {
            ServicesView(spotify: $model.spotifyInfo, yt: $model.ytInfo)
        }
        .sheet(isPresented: $model.showQueue) {
            QueueView(tracks: model.tracks, currentIndex: model.index) {
                model.loadTrack(at: $0, playNow: true)
                model.showQueue = false
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform.circle.fill").font(.title2).foregroundStyle(.pink)
            Text("GoatMusic").font(.title3.bold())
            Text(model.current.source.rawValue).font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 4).background(.white.opacity(0.14), in: Capsule())
            Text(model.status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Button("Spotify & YT") { model.showServices = true }.buttonStyle(.bordered)
            Button("Add Song") { model.showAdd = true }.buttonStyle(.borderedProminent)
            Button("Queue") { model.showQueue = true }.buttonStyle(.bordered)
        }
    }

    private var playerBox: some View {
        VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [.pink.opacity(0.85), .indigo.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(height: 220)
                .overlay {
                    VStack(spacing: 8) {
                        Image(systemName: "music.note").font(.system(size: 46, weight: .bold))
                        Text(model.current.album).font(.caption.bold()).foregroundStyle(.white.opacity(0.85))
                    }
                }
            VStack(spacing: 4) {
                Text(model.current.title).font(.title2.bold()).lineLimit(1)
                Text(model.current.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            VStack(spacing: 4) {
                Slider(value: Binding(get: { model.time }, set: { model.seek(to: $0) }), in: 0...max(1, model.current.duration))
                HStack {
                    Text(model.clockText(model.time))
                    Spacer()
                    Text(model.clockText(model.current.duration))
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 24) {
                Button { model.prev() } label: { Image(systemName: "backward.fill").font(.title2) }.buttonStyle(.plain)
                Button { model.toggle() } label: { Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 54)) }.buttonStyle(.plain)
                Button { model.next() } label: { Image(systemName: "forward.fill").font(.title2) }.buttonStyle(.plain)
            }
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill").font(.caption)
                Slider(value: $model.vol, in: 0...1)
                Image(systemName: "speaker.wave.3.fill").font(.caption)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var lyricsBox: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Word-by-Word Lyrics").font(.headline.bold())
                Spacer()
                Text("Offset: \(Int(model.offsetMs))ms").font(.caption.monospacedDigit())
                Button("-100ms") { model.offsetMs -= 100 }.buttonStyle(.bordered).controlSize(.small)
                Button("+100ms") { model.offsetMs += 100 }.buttonStyle(.bordered).controlSize(.small)
                Button("Edit Lyrics") { model.showEdit = true }.buttonStyle(.bordered).controlSize(.small)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(model.current.lines.enumerated()), id: \.element.id) { idx, line in
                            let cur = model.activeLine == idx
                            VStack(alignment: .leading, spacing: 4) {
                                if line.isBreak {
                                    Text("• • •").font(.title3.bold()).foregroundStyle(cur ? .white : .white.opacity(0.35))
                                } else {
                                    HStack(spacing: 6) {
                                        ForEach(line.words) { w in
                                            let now = model.syncedNow
                                            let active = cur && now >= w.start && now <= w.end
                                            let sung = cur && now > w.end
                                            Text(w.word)
                                                .font(.system(size: cur ? 22 : 19, weight: .bold, design: .rounded))
                                                .foregroundStyle((active || sung) ? .white : .white.opacity(cur ? 0.45 : 0.25))
                                                .offset(y: active ? -2 : 0)
                                        }
                                    }
                                }
                            }
                            .id(idx)
                            .onTapGesture { model.jumpLine(idx) }
                        }
                    }
                    .padding(12)
                }
                .onChange(of: model.activeLine) { _, target in
                    withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(target, anchor: .center) }
                }
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct AddTrackView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var source: MusicSource = .spotify
    @State private var urlString = ""
    @State private var localURL: URL?
    @State private var rawLyrics = "First word lights up right on cue\nEvery syllable follows the beat"
    @State private var pickAudio = false

    let onDone: (String, String, String, MusicSource, String, URL?, String) -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Song Title", text: $title)
                TextField("Artist", text: $artist)
                TextField("Album", text: $album)
                Picker("Source", selection: $source) {
                    ForEach(MusicSource.allCases) { s in Text(s.rawValue).tag(s) }
                }
                TextField("Spotify or YouTube Music URL", text: $urlString)
                Button(localURL?.lastPathComponent ?? "Pick Local Audio File") { pickAudio = true }
                TextEditor(text: $rawLyrics).frame(minHeight: 120)
            }
            .navigationTitle("Add Song")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onDone(title, artist, album, source, urlString, localURL, rawLyrics)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .fileImporter(isPresented: $pickAudio, allowedContentTypes: [.audio]) { result in
                if let url = try? result.get().first { localURL = url }
            }
        }
        .frame(minWidth: 420, minHeight: 420)
    }
}

struct EditLyricsView: View {
    @Environment(\.dismiss) private var dismiss
    @State var text: String
    let onSave: (String) -> Void

    init(initial: String, onSave: @escaping (String) -> Void) {
        _text = State(initialValue: initial)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            TextEditor(text: $text).padding().navigationTitle("Edit Lyrics")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Apply") { onSave(text); dismiss() } }
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
        }
        .frame(minWidth: 400, minHeight: 340)
    }
}

struct ServicesView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var spotify: String
    @Binding var yt: String

    var body: some View {
        NavigationStack {
            Form {
                TextField("Spotify Account / Link", text: $spotify)
                TextField("YouTube Music Account / Link", text: $yt)
            }
            .navigationTitle("Connected Services")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .frame(minWidth: 380, minHeight: 240)
    }
}

struct QueueView: View {
    @Environment(\.dismiss) private var dismiss
    let tracks: [SongTrack]
    let currentIndex: Int
    let onPick: (Int) -> Void

    var body: some View {
        NavigationStack {
            List(Array(tracks.enumerated()), id: \.element.id) { idx, t in
                Button { onPick(idx) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(t.title).bold()
                            Text("\(t.artist) • \(t.source.rawValue)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if idx == currentIndex { Image(systemName: "waveform") }
                    }
                }
            }
            .navigationTitle("Queue")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .frame(minWidth: 360, minHeight: 300)
    }
}

#Preview {
    ContentView()
}
