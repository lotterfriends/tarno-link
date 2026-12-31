package com.lotterfriends.tarnolink

import android.content.Context
import android.media.AudioAttributes
import android.media.SoundPool
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Der Ton beim Abhaken (lib/pling.dart). Als Bedienton unterbricht er keine
 * Musik und bleibt still, wenn das Telefon lautlos ist.
 */
object Pling {
    private const val CHANNEL = "tarnolink/pling"
    private const val ASSET = "sounds/pling.wav"

    private var pool: SoundPool? = null
    private var sound = 0
    private var loaded = false

    fun register(app: Context, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method != "play") return@setMethodCallHandler result.notImplemented()
            try {
                play(app)
                result.success(null)
            } catch (e: Exception) {
                result.error("sound", "Der Ton ließ sich nicht laden", e.message)
            }
        }
    }

    private fun play(app: Context) {
        if (pool == null) load(app) else if (loaded) start()
    }

    private fun start() {
        pool?.play(sound, 1f, 1f, 1, 0, 1f)
    }

    /** Beim ersten Mal: spielt den Ton, sobald er geladen ist. */
    private fun load(app: Context) {
        val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(ASSET)
        app.assets.openFd(key).use { file ->
            pool = SoundPool.Builder()
                .setMaxStreams(3)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                )
                .build()
                .apply {
                    setOnLoadCompleteListener { _, _, status ->
                        loaded = status == 0
                        if (loaded) start()
                    }
                    sound = load(file, 1)
                }
        }
    }
}
