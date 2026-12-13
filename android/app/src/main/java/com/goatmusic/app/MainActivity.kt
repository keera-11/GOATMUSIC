package com.goatmusic.app

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.MediaPlayer
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.widget.Button
import android.widget.EditText
import android.widget.SeekBar
import android.widget.TextView
import android.widget.Toast
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.app.AppCompatActivity
import kotlin.math.PI
import kotlin.math.pow
import kotlin.math.sin

data class LyricWord(val word: String, val start: Double, val end: Double)
data class LyricLine(val start: Double, val end: Double, val words: List<LyricWord>, val isBreak: Boolean)

data class SongTrack(
    val title: String,
    val artist: String,
    val album: String,
    val durationSec: Int,
    val bpm: Double,
    val midi: Int,
    val localUri: Uri? = null,
    val lines: List<LyricLine>
)

object LyricMaker {
    fun build(raw: String, durationSec: Int): List<LyricLine> {
        val total = durationSec.coerceAtLeast(20).toDouble()
        val parts = raw.lines()
            .map { it.trim() }
            .filter { it.isNotEmpty() }
        val fallback = listOf(
            "Neon rain is falling on the glass",
            "Every word we whisper turns to light",
            "...",
            "Hold the rhythm as the city slows down",
            "We are floating in the midnight sound"
        )
        val list = if (parts.isEmpty()) fallback else parts
        val step = total / list.size.toDouble()
        return list.mapIndexed { idx, text ->
            val s = idx * step
            val e = (idx + 1) * step
            if (text == "..." || text == "---") {
                LyricLine(s, e, emptyList(), true)
            } else {
                val tokens = text.split(Regex("\\s+")).filter { it.isNotEmpty() }
                val wStart = s + minOf(0.15, step * 0.05)
                val wEnd = maxOf(wStart + 0.4, e - minOf(0.25, step * 0.1))
                val wSpan = maxOf(0.3, wEnd - wStart) / tokens.size.coerceAtLeast(1).toDouble()
                val words = tokens.mapIndexed { wIdx, tok ->
                    val a = wStart + wIdx * wSpan
                    val b = minOf(wEnd, a + maxOf(0.08, wSpan))
                    LyricWord(tok, a, b)
                }
                LyricLine(s, e, words, false)
            }
        }
    }
}

class MainActivity : AppCompatActivity() {

    private lateinit var tvStatus: TextView
    private lateinit var tvSourceBadge: TextView
    private lateinit var tvAlbum: TextView
    private lateinit var tvTitle: TextView
    private lateinit var tvArtist: TextView
    private lateinit var seekBar: SeekBar
    private lateinit var tvElapsed: TextView
    private lateinit var tvDuration: TextView
    private lateinit var btnPrev: Button
    private lateinit var btnPlayPause: Button
    private lateinit var btnNext: Button
    private lateinit var btnPickAudio: Button
    private lateinit var btnQueue: Button
    private lateinit var tvOffset: TextView
    private lateinit var btnOffsetMinus: Button
    private lateinit var btnOffsetPlus: Button
    private lateinit var tvLyrics: TextView
    private lateinit var etCustomLyrics: EditText
    private lateinit var btnApplyLyrics: Button

    private val handler = Handler(Looper.getMainLooper())
    private var tracks: MutableList<SongTrack> = mutableListOf()
    private var currentIndex = 0
    private var elapsedSec = 0.0
    private var offsetMs = 0
    private var isPlaying = false
    private var audioThread: Thread? = null
    private var mediaPlayer: MediaPlayer? = null
    private var isUsingLocalFile = false

    private val audioPicker = registerForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        if (uri != null) {
            addLocalTrack(uri)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)

        tvStatus = findViewById(R.id.tvStatus)
        tvSourceBadge = findViewById(R.id.tvSourceBadge)
        tvAlbum = findViewById(R.id.tvAlbum)
        tvTitle = findViewById(R.id.tvTitle)
        tvArtist = findViewById(R.id.tvArtist)
        seekBar = findViewById(R.id.seekBar)
        tvElapsed = findViewById(R.id.tvElapsed)
        tvDuration = findViewById(R.id.tvDuration)
        btnPrev = findViewById(R.id.btnPrev)
        btnPlayPause = findViewById(R.id.btnPlayPause)
        btnNext = findViewById(R.id.btnNext)
        btnPickAudio = findViewById(R.id.btnPickAudio)
        btnQueue = findViewById(R.id.btnQueue)
        tvOffset = findViewById(R.id.tvOffset)
        btnOffsetMinus = findViewById(R.id.btnOffsetMinus)
        btnOffsetPlus = findViewById(R.id.btnOffsetPlus)
        tvLyrics = findViewById(R.id.tvLyrics)
        etCustomLyrics = findViewById(R.id.etCustomLyrics)
        btnApplyLyrics = findViewById(R.id.btnApplyLyrics)

        val l1 = "Neon rain is falling on the glass\nEvery word we whisper turns to light\n...\nHold the rhythm as the city slows down\nWe are floating in the midnight sound"
        val l2 = "Velvet echoes through the quiet hall\nChasing shadows till the morning call\n...\nFeel the pulse beneath your feet tonight\nEvery syllable shines so clear and bright"
        val l3 = "Midnight signal beaming through the haze\nEchoes dancing in a violet maze\n...\nTurn the tempo up and let it glide\nEvery lyric moving side by side"

        tracks = mutableListOf(
            SongTrack("Glass & Neon", "GoatMusic Studio", "Liquid Frequencies", 90, 96.0, 60, null, LyricMaker.build(l1, 90)),
            SongTrack("Velvet Echoes", "GoatMusic Collective", "Midnight Sessions", 90, 88.0, 57, null, LyricMaker.build(l2, 90)),
            SongTrack("Violet Signal", "Goat Synth Lab", "Pulse Archive", 90, 104.0, 62, null, LyricMaker.build(l3, 90))
        )

        loadTrack(0, autoPlay = false)

        btnPlayPause.setOnClickListener {
            if (isPlaying) pausePlayback() else startPlayback()
        }
        btnPrev.setOnClickListener {
            val prevIdx = (currentIndex - 1 + tracks.size) % tracks.size
            loadTrack(prevIdx, autoPlay = isPlaying)
        }
        btnNext.setOnClickListener {
            val nextIdx = (currentIndex + 1) % tracks.size
            loadTrack(nextIdx, autoPlay = isPlaying)
        }
        btnPickAudio.setOnClickListener {
            audioPicker.launch("audio/*")
        }
        btnQueue.setOnClickListener {
            showQueueDialog()
        }
        btnOffsetMinus.setOnClickListener {
            offsetMs -= 100
            tvOffset.text = "\${offsetMs}ms"
            renderLyrics()
        }
        btnOffsetPlus.setOnClickListener {
            offsetMs += 100
            tvOffset.text = "\${offsetMs}ms"
            renderLyrics()
        }
        btnApplyLyrics.setOnClickListener {
            val raw = etCustomLyrics.text.toString()
            val cur = tracks[currentIndex]
            tracks[currentIndex] = cur.copy(lines = LyricMaker.build(raw, cur.durationSec))
            tvStatus.text = "Updated lyrics"
            renderLyrics()
        }
        seekBar.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(sb: SeekBar?, progress: Int, fromUser: Boolean) {
                if (fromUser) {
                    elapsedSec = progress.toDouble()
                    if (isUsingLocalFile) {
                        mediaPlayer?.seekTo(progress * 1000)
                    }
                    updateTimeLabels()
                    renderLyrics()
                }
            }
            override fun onStartTrackingTouch(sb: SeekBar?) {}
            override fun onStopTrackingTouch(sb: SeekBar?) {}
        })
    }

    private fun addLocalTrack(uri: Uri) {
        val displayName = queryDisplayName(uri) ?: "Local Audio Track"
        val cleanTitle = displayName.substringBeforeLast(".")
        var durSec = 90
        val mp = MediaPlayer()
        try {
            mp.setDataSource(applicationContext, uri)
            mp.prepare()
            if (mp.duration > 0) {
                durSec = (mp.duration / 1000).coerceAtLeast(1)
            }
        } catch (_: Exception) {
            Toast.makeText(this, "Could not inspect audio duration; using default length.", Toast.LENGTH_SHORT).show()
        } finally {
            mp.release()
        }
        val customLinesText = etCustomLyrics.text.toString().trim().ifEmpty {
            "Playing local audio on GoatMusic\nSynced word timing across your track"
        }
        val newTrack = SongTrack(
            title = cleanTitle,
            artist = "Local Device",
            album = "Local Audio",
            durationSec = durSec,
            bpm = 96.0,
            midi = 60,
            localUri = uri,
            lines = LyricMaker.build(customLinesText, durSec)
        )
        tracks.add(newTrack)
        loadTrack(tracks.lastIndex, autoPlay = true)
    }

    private fun queryDisplayName(uri: Uri): String? {
        contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (idx >= 0 && cursor.moveToFirst()) {
                return cursor.getString(idx)
            }
        }
        return null
    }

    private fun showQueueDialog() {
        val labels = tracks.mapIndexed { i, t ->
            val marker = if (i == currentIndex) "▶ " else ""
            val src = if (t.localUri != null) "Local" else "Synth"
            "$marker${t.title} — ${t.artist} ($src)"
        }.toTypedArray()
        AlertDialog.Builder(this)
            .setTitle("Queue")
            .setItems(labels) { _, which ->
                loadTrack(which, autoPlay = true)
            }
            .setNegativeButton("Close", null)
            .show()
    }

    private fun loadTrack(idx: Int, autoPlay: Boolean) {
        pausePlayback()
        releaseMediaPlayer()
        currentIndex = idx
        elapsedSec = 0.0
        val t = tracks[currentIndex]
        isUsingLocalFile = t.localUri != null
        tvSourceBadge.text = if (isUsingLocalFile) "Local Audio" else "Goat Synth"
        tvTitle.text = t.title
        tvArtist.text = t.artist
        tvAlbum.text = t.album

        if (isUsingLocalFile && t.localUri != null) {
            val mp = MediaPlayer()
            try {
                mp.setDataSource(applicationContext, t.localUri)
                mp.prepare()
                val actualSec = (mp.duration / 1000).coerceAtLeast(1)
                tracks[currentIndex] = t.copy(durationSec = actualSec)
                mediaPlayer = mp
            } catch (_: Exception) {
                mp.release()
                mediaPlayer = null
                isUsingLocalFile = false
                tvSourceBadge.text = "Goat Synth"
                tvStatus.text = "Local audio unavailable; using synth"
            }
        }

        val activeTrack = tracks[currentIndex]
        seekBar.max = activeTrack.durationSec
        seekBar.progress = 0
        tvDuration.text = formatClock(activeTrack.durationSec)
        if (!tvStatus.text.toString().startsWith("Local audio unavailable")) {
            tvStatus.text = "Loaded \${activeTrack.title}"
        }
        updateTimeLabels()
        renderLyrics()
        if (autoPlay) startPlayback()
    }

    private fun startPlayback() {
        if (isPlaying) return
        isPlaying = true
        btnPlayPause.text = "Pause"
        tvStatus.text = "Playing \${tracks[currentIndex].title}"
        if (isUsingLocalFile && mediaPlayer != null) {
            mediaPlayer?.seekTo((elapsedSec * 1000).toInt())
            mediaPlayer?.start()
        } else {
            startSynthThread()
        }
        handler.post(tickRunnable)
    }

    private fun pausePlayback() {
        isPlaying = false
        btnPlayPause.text = "Play"
        handler.removeCallbacks(tickRunnable)
        if (isUsingLocalFile) {
            try {
                if (mediaPlayer?.isPlaying == true) mediaPlayer?.pause()
            } catch (_: Exception) {
            }
        }
        audioThread?.interrupt()
        audioThread = null
    }

    private fun releaseMediaPlayer() {
        try {
            mediaPlayer?.stop()
        } catch (_: Exception) {
        }
        try {
            mediaPlayer?.release()
        } catch (_: Exception) {
        }
        mediaPlayer = null
    }

    private val tickRunnable = object : Runnable {
        override fun run() {
            if (!isPlaying) return
            val t = tracks[currentIndex]
            elapsedSec = if (isUsingLocalFile && mediaPlayer != null) {
                try {
                    (mediaPlayer!!.currentPosition / 1000.0).coerceAtLeast(0.0)
                } catch (_: Exception) {
                    elapsedSec + 0.1
                }
            } else {
                elapsedSec + 0.1
            }

            if (elapsedSec >= t.durationSec) {
                val nextIdx = (currentIndex + 1) % tracks.size
                loadTrack(nextIdx, autoPlay = true)
                return
            }
            seekBar.progress = elapsedSec.toInt()
            updateTimeLabels()
            renderLyrics()
            handler.postDelayed(this, 100)
        }
    }

    private fun updateTimeLabels() {
        tvElapsed.text = formatClock(elapsedSec.toInt())
    }

    private fun renderLyrics() {
        val synced = (elapsedSec + offsetMs / 1000.0).coerceAtLeast(0.0)
        val lines = tracks[currentIndex].lines
        val activeIdx = lines.indexOfFirst { synced >= it.start && synced < it.end }.let {
            if (it >= 0) it else lines.lastIndex.coerceAtLeast(0)
        }
        val sb = StringBuilder()
        lines.forEachIndexed { idx, line ->
            val prefix = if (idx == activeIdx) "▶ " else "  "
            val text = if (line.isBreak) "• • •" else line.words.joinToString(" ") { w ->
                if (idx == activeIdx && synced >= w.start && synced <= w.end) "[\${w.word.uppercase()}]" else w.word
            }
            sb.append(prefix).append(text).append("\n")
        }
        tvLyrics.text = sb.toString().trimEnd()
    }

    private fun formatClock(totalSeconds: Int): String {
        val s = totalSeconds.coerceAtLeast(0)
        return String.format("%d:%02d", s / 60, s % 60)
    }

    private fun startSynthThread() {
        audioThread?.interrupt()
        val sampleRate = 44100
        val track = tracks[currentIndex]
        val notes = listOf(0.0, 3.0, 7.0, 10.0, 12.0)
        val root = 440.0 * 2.0.pow((track.midi - 69) / 12.0)
        val beat = 60.0 / track.bpm.coerceAtLeast(60.0)

        audioThread = Thread {
            val minBuf = AudioTrack.getMinBufferSize(
                sampleRate,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            ).coerceAtLeast(4096)
            val audioTrack = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(sampleRate)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build()
                )
                .setBufferSizeInBytes(minBuf)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()

            val buffer = ShortArray(2048)
            var phase = 0.0
            var sampleCount = 0L
            audioTrack
