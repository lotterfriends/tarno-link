package com.lotterfriends.tarnolink

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Die eine Flutter-Engine der App, geteilt zwischen [MainActivity] und
 * [BackgroundSyncWorker]. Der Abgleich läuft im Dart-Teil; mit nur einer
 * Engine gibt es auch nur eine Verbindung und einen Zugriff auf die Daten.
 *
 * Alles hier läuft im Main-Thread.
 */
object AppEngine {
    private const val ENGINE_ID = "main"
    private const val CHANNEL = "tarnolink/background"

    private var channel: MethodChannel? = null

    /** Dart hat sich gemeldet und nimmt Aufrufe an. */
    private var ready = false
    private val waiting = mutableListOf<() -> Unit>()

    fun obtain(context: Context): FlutterEngine {
        FlutterEngineCache.getInstance().get(ENGINE_ID)?.let { return it }
        val app = context.applicationContext
        val engine = FlutterEngine(app)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "ready" -> {
                        ready = true
                        waiting.forEach { it() }
                        waiting.clear()
                        result.success(null)
                    }
                    "setActive" -> {
                        BackgroundSync.setActive(app, call.arguments as? Boolean ?: false)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        AppUpdate.register(app, engine)
        Pling.register(app, engine)
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        FlutterEngineCache.getInstance().put(ENGINE_ID, engine)
        return engine
    }

    /** Holt den Stand des Servers; [done] läuft danach, auch wenn es nicht geklappt hat. */
    fun syncNow(done: () -> Unit) {
        if (!ready) {
            waiting.add { syncNow(done) }
            return
        }
        channel!!.invokeMethod("syncNow", null, object : MethodChannel.Result {
            override fun success(result: Any?) = done()
            override fun error(code: String, message: String?, details: Any?) = done()
            override fun notImplemented() = done()
        })
    }
}
