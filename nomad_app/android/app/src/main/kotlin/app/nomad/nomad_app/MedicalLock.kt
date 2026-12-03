package app.nomad.nomad_app

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Native side of `nomad/lock` (module_care): the medical details' lock and key.
 *
 * - `unlock`: the phone's own prompt (fingerprint, face, or its PIN), with
 *   Android's BiometricPrompt (9+) or the screen-lock confirmation before.
 *   No extra library, nothing stored: the phone says yes or no.
 * - `dataKey`: the key Care encrypts its records with. Made once, kept in the
 *   app's preferences wrapped by a key that never leaves the Android Keystore.
 *   It needs no fingerprint, on purpose: the SOS screen and the lock-screen
 *   card must read the medical card at once, in an emergency.
 */
class MedicalLock(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private var pending: MethodChannel.Result? = null

    private val keyguard get() = activity.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // A screen lock is set: there is something to unlock with.
            "available" -> result.success(keyguard.isDeviceSecure)
            "unlock" -> unlock(call.argument<String>("reason") ?: "Your medical details", result)
            "dataKey" -> try {
                result.success(dataKey())
            } catch (e: Exception) {
                result.error("key", e.message, null)
            }
            else -> result.notImplemented()
        }
    }

    private fun unlock(reason: String, result: MethodChannel.Result) {
        if (!keyguard.isDeviceSecure) return result.success(mapOf("ok" to true))
        pending?.success(mapOf("ok" to false))
        pending = result
        if (Build.VERSION.SDK_INT < 28) return confirmCredential(reason, null)
        try {
            val builder = BiometricPrompt.Builder(activity)
                .setTitle("Your medical details")
                .setSubtitle(reason)
            if (Build.VERSION.SDK_INT >= 30) {
                builder.setAllowedAuthenticators(
                    BiometricManager.Authenticators.BIOMETRIC_WEAK or BiometricManager.Authenticators.DEVICE_CREDENTIAL,
                )
            } else {
                @Suppress("DEPRECATION")
                builder.setDeviceCredentialAllowed(true)
            }
            builder.build().authenticate(
                CancellationSignal(),
                activity.mainExecutor,
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult) = answer(true)

                    override fun onAuthenticationError(code: Int, message: CharSequence) {
                        // The person said no: that's an answer. Anything else (no
                        // fingerprint enrolled, this kind of prompt not supported on
                        // this phone…): the phone's own lock screen check instead.
                        if (code in CANCELLED) answer(false) else confirmCredential(reason, message.toString())
                    }
                },
            )
        } catch (e: Exception) {
            confirmCredential(reason, e.message)
        }
    }

    /** The phone's screen-lock check (PIN, pattern, or its fingerprint): works on every version. */
    private fun confirmCredential(reason: String, why: String?) {
        try {
            @Suppress("DEPRECATION")
            val intent = keyguard.createConfirmDeviceCredentialIntent("Your medical details", reason)
            if (intent == null) answer(false, why ?: "the phone has no screen lock to check")
            else activity.startActivityForResult(intent, CONFIRM)
        } catch (e: Exception) {
            answer(false, why ?: e.message)
        }
    }

    private fun answer(ok: Boolean, problem: String? = null) {
        pending?.success(mapOf("ok" to ok, "problem" to problem))
        pending = null
    }

    /** The screen-lock check came back. */
    fun onResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != CONFIRM) return false
        answer(resultCode == Activity.RESULT_OK)
        return true
    }

    private fun wrappingKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getEntry(ALIAS, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    /** The 32-byte data key: unwrapped, or made and wrapped the first time. */
    private fun dataKey(): ByteArray {
        val prefs = activity.getSharedPreferences("nomad_lock", Context.MODE_PRIVATE)
        val wrapped = prefs.getString("dataKey", null)
        if (wrapped != null) {
            val bytes = Base64.decode(wrapped, Base64.NO_WRAP)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, wrappingKey(), GCMParameterSpec(128, bytes, 0, 12))
            return cipher.doFinal(bytes, 12, bytes.size - 12)
        }
        val key = ByteArray(32).also { SecureRandom().nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, wrappingKey())
        val sealed = cipher.iv + cipher.doFinal(key)
        prefs.edit().putString("dataKey", Base64.encodeToString(sealed, Base64.NO_WRAP)).apply()
        return key
    }

    private companion object {
        const val ALIAS = "nomad.care.wrap"
        const val CONFIRM = 7043

        /** The person cancelled, or the prompt was dismissed: not a failure. */
        val CANCELLED = setOf(
            BiometricPrompt.BIOMETRIC_ERROR_CANCELED,
            BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED,
            13, // The negative button (androidx names it BIOMETRIC_ERROR_NEGATIVE_BUTTON).
        )
    }
}
