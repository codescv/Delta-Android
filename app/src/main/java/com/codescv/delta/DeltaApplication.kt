package com.codescv.delta

import android.app.Application
import android.os.Build
import com.codescv.delta.diag.CrashLogRecorder
import com.codescv.delta.diag.DeltaDiagLog
import com.codescv.delta.emulation.SessionLifecycleCoordinator
import com.codescv.delta.i18n.AppLanguage
import com.codescv.delta.i18n.DeltaI18n
import com.codescv.delta.library.CoverArtFetcher
import com.codescv.delta.library.LibraryStore
import com.codescv.delta.library.OpenVgdbTable
import com.codescv.delta.saves.SaveFileManager
import com.codescv.delta.settings.PreferencesStore
import com.codescv.delta.skins.SkinRepository
import com.codescv.delta.sync.AndroidKeystoreSyncSecretStore
import com.codescv.delta.sync.GoogleDriveSyncManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import java.io.File

/**
 * Process-wide singletons (the Android counterpart of Delta's DeltaRootView environment).
 * Data layout (design §6) lives under `filesDir`:
 * `ROMs/ Saves/ States/ System/ Covers/ Skins/ Screenshots/ library.json preferences.json`.
 */
class AppContainer(val app: Application) {
    val root: File = app.filesDir
    val romsDir: File get() = File(root, "ROMs").apply { mkdirs() }
    val systemDir: File get() = File(root, "System").apply { mkdirs() }
    val coversDir: File get() = File(root, "Covers").apply { mkdirs() }
    val skinsDir: File get() = File(root, "Skins").apply { mkdirs() }
    val screenshotsDir: File get() = File(root, "Screenshots").apply { mkdirs() }
    val coreCacheDir: File get() = File(app.cacheDir, "delta").apply { mkdirs() }

    /** Background scope for library scans, cover downloads and file I/O. */
    val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    val preferences = PreferencesStore(File(root, "preferences.json"))
    val saves = SaveFileManager(root)
    val sessionLifecycle = SessionLifecycleCoordinator()

    val openVgdb: OpenVgdbTable by lazy {
        runCatching {
            app.assets.open("OpenVGDB/openvgdb_boxart.tsv").bufferedReader().use { OpenVgdbTable.parse(it.readText()) }
        }.getOrDefault(OpenVgdbTable.EMPTY)
    }

    val covers = CoverArtFetcher(coversDir, { openVgdb })
    val library = LibraryStore(root, File(root, "library.json"), saves, covers)
    val skins = SkinRepository(app, skinsDir)
    val syncSecretStore = AndroidKeystoreSyncSecretStore(app)
    val sync = GoogleDriveSyncManager(
        secretStore = syncSecretStore,
        preferences = preferences,
        romsProvider = { library.value.entries },
        saves = saves,
        filesDir = root,
        scope = ioScope,
        deviceName = "${Build.MANUFACTURER} ${Build.MODEL}".trim().ifBlank { "Android" },
        defaultClientId = BuildConfig.DEFAULT_GDRIVE_CLIENT_ID,
        registeredRedirectScheme = BuildConfig.GDRIVE_REDIRECT_SCHEME,
        onLocalFilesUpdated = { library.bumpCovers() },
    )
}

class DeltaApplication : Application() {
    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        CrashLogRecorder.install(this)
        DeltaDiagLog.log("APP", "launch v${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE}) sdk=${Build.VERSION.SDK_INT}")
        instance = this
        container = AppContainer(this)
        DeltaI18n.applyPreference(AppLanguage.fromRaw(container.preferences.value.language))
    }

    companion object {
        lateinit var instance: DeltaApplication
            private set

        val container: AppContainer get() = instance.container
    }
}
