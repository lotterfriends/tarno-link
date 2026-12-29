package com.lotterfriends.tarnolink

import android.app.Activity
import androidx.core.content.ContextCompat
import androidx.credentials.CreateCredentialResponse
import androidx.credentials.CreatePublicKeyCredentialRequest
import androidx.credentials.CreatePublicKeyCredentialResponse
import androidx.credentials.CredentialManager
import androidx.credentials.CredentialManagerCallback
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetCredentialResponse
import androidx.credentials.GetPublicKeyCredentialOption
import androidx.credentials.PublicKeyCredential
import androidx.credentials.exceptions.CreateCredentialCancellationException
import androidx.credentials.exceptions.CreateCredentialException
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialException
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Passkeys über den Credential Manager; Ein- und Ausgabe ist das JSON von WebAuthn. */
class Passkeys(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "tarnolink/passkeys")
    private val manager = CredentialManager.create(activity)
    private val executor = ContextCompat.getMainExecutor(activity)

    init {
        channel.setMethodCallHandler { call, result ->
            val options = call.arguments as? String ?: return@setMethodCallHandler result.notImplemented()
            try {
                when (call.method) {
                    "create" -> create(options, result)
                    "get" -> get(options, result)
                    else -> result.notImplemented()
                }
            } catch (e: IllegalArgumentException) {
                result.error("options", e.message, null)
            }
        }
    }

    fun dispose() = channel.setMethodCallHandler(null)

    private fun create(options: String, result: MethodChannel.Result) =
        manager.createCredentialAsync(
            activity, CreatePublicKeyCredentialRequest(options), null, executor,
            object : CredentialManagerCallback<CreateCredentialResponse, CreateCredentialException> {
                override fun onResult(response: CreateCredentialResponse) =
                    result.success((response as CreatePublicKeyCredentialResponse).registrationResponseJson)

                override fun onError(e: CreateCredentialException) = result.error(
                    if (e is CreateCredentialCancellationException) "cancelled" else e.type, e.message, null,
                )
            },
        )

    private fun get(options: String, result: MethodChannel.Result) =
        manager.getCredentialAsync(
            activity, GetCredentialRequest(listOf(GetPublicKeyCredentialOption(options))), null, executor,
            object : CredentialManagerCallback<GetCredentialResponse, GetCredentialException> {
                override fun onResult(response: GetCredentialResponse) =
                    result.success((response.credential as PublicKeyCredential).authenticationResponseJson)

                override fun onError(e: GetCredentialException) = result.error(
                    if (e is GetCredentialCancellationException) "cancelled" else e.type, e.message, null,
                )
            },
        )
}
