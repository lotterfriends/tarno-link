package com.lotterfriends.tarnolink

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var passkeys: Passkeys? = null

    /** Die gemeinsame Engine (siehe [AppEngine]), läuft womöglich schon. */
    override fun provideFlutterEngine(context: Context): FlutterEngine = AppEngine.obtain(context)

    /** Der Abgleich soll weiterlaufen, wenn das Fenster geschlossen wird. */
    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        // Die Plugins hat die Engine beim Start schon registriert.
        passkeys = Passkeys(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        passkeys?.dispose()
        passkeys = null
    }
}
