package com.lotterfriends.tarnolink

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.concurrent.futures.CallbackToFutureAdapter
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ListenableWorker
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.google.common.util.concurrent.ListenableFuture
import java.util.concurrent.TimeUnit

/**
 * Abgleich bei geschlossener App, damit Benachrichtigungen auch dann
 * erscheinen. Android erlaubt das höchstens alle 15 Minuten und schiebt es im
 * Energiesparmodus weiter hinaus.
 */
object BackgroundSync {
    private const val WORK_NAME = "background-sync"

    fun setActive(context: Context, active: Boolean) {
        val work = WorkManager.getInstance(context)
        if (!active) {
            work.cancelUniqueWork(WORK_NAME)
            return
        }
        val request = PeriodicWorkRequestBuilder<BackgroundSyncWorker>(15, TimeUnit.MINUTES)
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .build()
        work.enqueueUniquePeriodicWork(WORK_NAME, ExistingPeriodicWorkPolicy.KEEP, request)
    }
}

class BackgroundSyncWorker(context: Context, params: WorkerParameters) : ListenableWorker(context, params) {
    private companion object {
        /** Höchstens so lange auf den Abgleich warten. */
        const val TIMEOUT_MS = 45_000L
    }

    override fun startWork(): ListenableFuture<Result> = CallbackToFutureAdapter.getFuture { completer ->
        val main = Handler(Looper.getMainLooper())
        main.post {
            AppEngine.obtain(applicationContext)
            // Weitere Aufrufe von set() nach dem ersten bleiben ohne Wirkung.
            AppEngine.syncNow { completer.set(Result.success()) }
            main.postDelayed({ completer.set(Result.success()) }, TIMEOUT_MS)
        }
        "BackgroundSyncWorker"
    }
}
