package com.codescv.delta.sync

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import java.security.KeyStore
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

@Serializable
data class StoredOAuthCredentials(
    val clientId: String = "",
    val clientSecret: String = "",
    val accessToken: String = "",
    val refreshToken: String = "",
    val expiresAtMs: Long = 0L,
    val accountEmail: String = "",
    val accountName: String = "",
) {
    val isSignedIn: Boolean get() = refreshToken.isNotBlank() || accessToken.isNotBlank()
}

@Serializable
data class StoredWebDavCredentials(
    val serverUrl: String = "",
    val username: String = "",
    val password: String = "",
    val isConnected: Boolean = false,
) {
    val normalizedUrl: String get() = serverUrl.trim().trimEnd('/')
    val isConfigured: Boolean get() = isConnected && normalizedUrl.isNotEmpty()
}

/**
 * Storage boundary for OAuth client credentials/tokens and WebDAV credentials.
 * Production uses [AndroidKeystoreSyncSecretStore]; JVM unit tests use [InMemorySyncSecretStore].
 */
interface SyncSecretStore {
    fun load(): StoredOAuthCredentials
    fun save(credentials: StoredOAuthCredentials)

    fun loadWebDav(): StoredWebDavCredentials = StoredWebDavCredentials()
    fun saveWebDav(credentials: StoredWebDavCredentials) {}

    /** Clears OAuth tokens and user identity while preserving the configured GCP client ID/secret. */
    fun clearTokens() {
        val current = load()
        save(
            StoredOAuthCredentials(
                clientId = current.clientId,
                clientSecret = current.clientSecret,
            ),
        )
    }

    /** Disconnects WebDAV and wipes the stored password while optionally keeping serverUrl/username. */
    fun clearWebDav(preserveEndpoint: Boolean = true) {
        val current = loadWebDav()
        saveWebDav(
            if (preserveEndpoint) {
                StoredWebDavCredentials(
                    serverUrl = current.serverUrl,
                    username = current.username,
                    password = "",
                    isConnected = false,
                )
            } else {
                StoredWebDavCredentials()
            },
        )
    }
}

class InMemorySyncSecretStore(
    initial: StoredOAuthCredentials = StoredOAuthCredentials(),
    initialWebDav: StoredWebDavCredentials = StoredWebDavCredentials(),
) : SyncSecretStore {
    @Volatile
    private var state: StoredOAuthCredentials = initial

    @Volatile
    private var webDavState: StoredWebDavCredentials = initialWebDav

    @Synchronized
    override fun load(): StoredOAuthCredentials = state

    @Synchronized
    override fun save(credentials: StoredOAuthCredentials) {
        state = credentials
    }

    @Synchronized
    override fun loadWebDav(): StoredWebDavCredentials = webDavState

    @Synchronized
    override fun saveWebDav(credentials: StoredWebDavCredentials) {
        webDavState = credentials
    }
}

/**
 * Encrypts [StoredOAuthCredentials] and [StoredWebDavCredentials] at rest using an Android Keystore
 * AES-256/GCM/NoPadding key and stores the IV + ciphertext in private SharedPreferences.
 */
class AndroidKeystoreSyncSecretStore(
    context: Context,
    private val keyAlias: String = DEFAULT_KEY_ALIAS,
    prefsName: String = DEFAULT_PREFS_NAME,
) : SyncSecretStore {
    private val prefs = context.applicationContext.getSharedPreferences(prefsName, Context.MODE_PRIVATE)

    @Synchronized
    override fun load(): StoredOAuthCredentials {
        val plain = decryptPayload(KEY_PAYLOAD) ?: return StoredOAuthCredentials()
        return runCatching {
            syncJson.decodeFromString<StoredOAuthCredentials>(plain)
        }.getOrElse {
            StoredOAuthCredentials()
        }
    }

    @Synchronized
    override fun save(credentials: StoredOAuthCredentials) {
        encryptPayload(KEY_PAYLOAD, syncJson.encodeToString(credentials))
    }

    @Synchronized
    override fun loadWebDav(): StoredWebDavCredentials {
        val plain = decryptPayload(KEY_WEBDAV_PAYLOAD) ?: return StoredWebDavCredentials()
        return runCatching {
            syncJson.decodeFromString<StoredWebDavCredentials>(plain)
        }.getOrElse {
            StoredWebDavCredentials()
        }
    }

    @Synchronized
    override fun saveWebDav(credentials: StoredWebDavCredentials) {
        encryptPayload(KEY_WEBDAV_PAYLOAD, syncJson.encodeToString(credentials))
    }

    private fun decryptPayload(prefKey: String): String? {
        val encoded = prefs.getString(prefKey, null) ?: return null
        return runCatching {
            val raw = Base64.getDecoder().decode(encoded)
            if (raw.size <= GCM_IV_BYTES) return null
            val iv = raw.copyOfRange(0, GCM_IV_BYTES)
            val cipherText = raw.copyOfRange(GCM_IV_BYTES, raw.size)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateSecretKey(), GCMParameterSpec(GCM_TAG_BITS, iv))
            cipher.doFinal(cipherText).toString(Charsets.UTF_8)
        }.getOrNull()
    }

    private fun encryptPayload(prefKey: String, plainText: String) {
        val plain = plainText.toByteArray(Charsets.UTF_8)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateSecretKey())
        val iv = cipher.iv
        val cipherText = cipher.doFinal(plain)
        val combined = ByteArray(iv.size + cipherText.size)
        System.arraycopy(iv, 0, combined, 0, iv.size)
        System.arraycopy(cipherText, 0, combined, iv.size, cipherText.size)
        val encoded = Base64.getEncoder().encodeToString(combined)
        prefs.edit().putString(prefKey, encoded).apply()
    }

    private fun getOrCreateSecretKey(): SecretKey {
        val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        (ks.getKey(keyAlias, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            keyAlias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    companion object {
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val DEFAULT_KEY_ALIAS = "delta_gdrive_sync_aes_gcm_v1"
        private const val DEFAULT_PREFS_NAME = "delta_gdrive_sync_secrets"
        private const val KEY_PAYLOAD = "oauth_credentials_v1"
        private const val KEY_WEBDAV_PAYLOAD = "webdav_credentials_v1"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val GCM_IV_BYTES = 12
        private const val GCM_TAG_BITS = 128
    }
}
