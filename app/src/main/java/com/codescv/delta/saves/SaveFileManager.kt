package com.codescv.delta.saves

import com.codescv.delta.i18n.DeltaI18n
import com.codescv.delta.i18n.StrKey
import com.codescv.delta.library.RomEntry
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

class SaveTransferException(message: String) : Exception(message) {
    companion object {
        fun gameRunning() = SaveTransferException(DeltaI18n.tr(StrKey.ERR_SAVE_GAME_RUNNING))
        fun emptyFile() = SaveTransferException(DeltaI18n.tr(StrKey.ERR_SAVE_EMPTY_FILE))
        fun tooLarge(size: Int) = SaveTransferException(DeltaI18n.tr(StrKey.ERR_SAVE_TOO_LARGE, size))
        fun zipArchive() = SaveTransferException(DeltaI18n.tr(StrKey.ERR_SAVE_ZIP_ARCHIVE))
        fun noSaveYet() = SaveTransferException(DeltaI18n.tr(StrKey.ERR_SAVE_NO_SAVE_YET))
        fun verificationFailed() = SaveTransferException(DeltaI18n.tr(StrKey.ERR_SAVE_VERIFICATION_FAILED))
        fun invalidState(why: String) = SaveTransferException(DeltaI18n.tr(StrKey.ERR_SAVE_INVALID_STATE, why))
        fun wrongSystem(expected: String, found: String) =
            SaveTransferException(DeltaI18n.tr(StrKey.ERR_SAVE_WRONG_SYSTEM, found, expected))
        fun wrongCore(expected: String, found: String) =
            SaveTransferException(DeltaI18n.tr(StrKey.ERR_SAVE_WRONG_CORE, found, expected))
        fun locked() = SaveTransferException(DeltaI18n.tr(StrKey.ERR_SAVE_LOCKED))
    }
}

data class SaveStateHeader(
    val coreId: String,
    val systemId: String,
    val romCrc: Long,
    val createdAtSeconds: Double,
)

/** Delta's `SaveStateContainer` ("LMST" v1, little-endian), byte-compatible with iOS. */
object SaveStateContainer {
    val MAGIC = byteArrayOf('L'.code.toByte(), 'M'.code.toByte(), 'S'.code.toByte(), 'T'.code.toByte())
    const val VERSION = 1

    fun encode(payload: ByteArray, header: SaveStateHeader): ByteArray {
        val core = header.coreId.toByteArray(Charsets.UTF_8).take(255).toByteArray()
        val system = header.systemId.toByteArray(Charsets.UTF_8).take(255).toByteArray()
        val buf = ByteBuffer.allocate(4 + 4 + 2 + core.size + 2 + system.size + 4 + 8 + 4 + payload.size)
            .order(ByteOrder.LITTLE_ENDIAN)
        buf.put(MAGIC)
        buf.putInt(VERSION)
        buf.putShort(core.size.toShort()); buf.put(core)
        buf.putShort(system.size.toShort()); buf.put(system)
        buf.putInt(header.romCrc.toInt())
        buf.putLong(java.lang.Double.doubleToRawLongBits(header.createdAtSeconds))
        buf.putInt(payload.size)
        buf.put(payload)
        return buf.array()
    }

    /** Returns (header or null for a raw core state, payload). */
    fun decode(data: ByteArray): Pair<SaveStateHeader?, ByteArray> {
        if (data.isEmpty()) throw SaveTransferException.emptyFile()
        if (data.size < 4 || !data.copyOfRange(0, 4).contentEquals(MAGIC)) {
            if (data.size >= 4 && data[0] == 0x50.toByte() && data[1] == 0x4B.toByte() && data[2] == 0x03.toByte() && data[3] == 0x04.toByte()) {
                throw SaveTransferException.zipArchive()
            }
            return null to data
        }
        val buf = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN)
        buf.position(4)
        fun need(n: Int) {
            if (buf.remaining() < n) throw SaveTransferException.invalidState(DeltaI18n.tr(StrKey.ERR_SAVE_TRUNCATED_HEADER))
        }
        fun str(): String {
            need(2)
            val n = buf.short.toInt() and 0xFFFF
            need(n)
            val b = ByteArray(n)
            buf.get(b)
            return String(b, Charsets.UTF_8)
        }
        need(4)
        val ver = buf.int
        if (ver != VERSION) throw SaveTransferException.invalidState(DeltaI18n.tr(StrKey.ERR_SAVE_UNSUPPORTED_VERSION, ver))
        val core = str()
        val system = str()
        need(4)
        val crc = buf.int.toLong() and 0xFFFFFFFFL
        need(8)
        val time = java.lang.Double.longBitsToDouble(buf.long)
        need(4)
        val length = buf.int
        if (length <= 0 || buf.remaining() != length) throw SaveTransferException.invalidState(DeltaI18n.tr(StrKey.ERR_SAVE_PAYLOAD_MISMATCH))
        val payload = ByteArray(length)
        buf.get(payload)
        return SaveStateHeader(core, system, crc, time) to payload
    }
}

/** Delta save state sections in the Save States screen. */
enum class SaveStateType { AUTO, QUICK, GENERAL, LOCKED }

/** Entry of `states.json` (one per state file). */
@Serializable
data class SaveStateInfo(
    val id: String,
    /** `auto`, `quick` or `general`. */
    val kind: String,
    val name: String? = null,
    val locked: Boolean = false,
    val createdAt: Long,
    val modifiedAt: Long,
    val coreId: String,
    val systemId: String,
) {
    val type: SaveStateType
        get() = when {
            kind == KIND_AUTO -> SaveStateType.AUTO
            kind == KIND_QUICK -> SaveStateType.QUICK
            locked -> SaveStateType.LOCKED
            else -> SaveStateType.GENERAL
        }
    val isLocked: Boolean get() = locked
    val isAuto: Boolean get() = kind == KIND_AUTO

    companion object {
        const val KIND_AUTO = "auto"
        const val KIND_QUICK = "quick"
        const val KIND_GENERAL = "general"
    }
}

@Serializable
data class SaveStateIndex(val entries: List<SaveStateInfo> = emptyList())

/**
 * Battery saves (`Saves/<system>/<base>.srm`) and save states
 * (`States/<system>/<base>/<id>.state|.png|.json`) for library games.
 */
class SaveFileManager(val root: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = false; encodeDefaults = true }
    private val runningLock = Any()
    private val runningCounts = HashMap<String, Int>()
    private val romLocks = ConcurrentHashMap<String, Any>()

    val savesDirectory get() = File(root, "Saves")
    val statesDirectory get() = File(root, "States")
    val systemDirectory get() = File(root, "System")
    val cheatsDirectory get() = File(root, "Cheats")

    private fun romLock(rom: RomEntry): Any =
        romLocks.computeIfAbsent("${rom.systemId}/${rom.baseName}") { Any() }

    /** Ref-counted running state so overlapping/aborted sessions for the same ROM cannot prematurely clear it. */
    fun markRunning(rom: RomEntry, isRunning: Boolean) {
        synchronized(runningLock) {
            if (isRunning) {
                runningCounts[rom.id] = (runningCounts[rom.id] ?: 0) + 1
            } else {
                val next = (runningCounts[rom.id] ?: 0) - 1
                if (next > 0) {
                    runningCounts[rom.id] = next
                } else {
                    runningCounts.remove(rom.id)
                }
            }
        }
    }

    fun isRunning(rom: RomEntry): Boolean = synchronized(runningLock) {
        (runningCounts[rom.id] ?: 0) > 0
    }

    private fun ensureIdle(rom: RomEntry) {
        if (isRunning(rom)) throw SaveTransferException.gameRunning()
    }

    // Battery SRAM -------------------------------------------------------------------------

    fun saveRamFile(rom: RomEntry) = File(File(savesDirectory, rom.systemId), rom.baseName + ".srm")

    fun hasSaveRam(rom: RomEntry) = saveRamFile(rom).isFile

    fun readSaveRam(rom: RomEntry): ByteArray? = synchronized(romLock(rom)) {
        saveRamFile(rom).takeIf { it.isFile }?.readBytes()
    }

    fun writeSaveRam(data: ByteArray, rom: RomEntry) = synchronized(romLock(rom)) {
        atomicWrite(saveRamFile(rom), data)
    }

    fun importSaveRam(data: ByteArray, rom: RomEntry) = synchronized(romLock(rom)) {
        ensureIdle(rom)
        validateSaveRam(data)
        writeSaveRam(data, rom)
        if (!(readSaveRam(rom) contentEquals data)) throw SaveTransferException.verificationFailed()
        // A stale auto save would immediately overwrite the imported battery save.
        deleteAutoStates(rom)
    }

    fun exportSaveRam(rom: RomEntry): ByteArray = synchronized(romLock(rom)) {
        ensureIdle(rom)
        val data = readSaveRam(rom)
        if (data == null || data.isEmpty()) throw SaveTransferException.noSaveYet()
        data
    }

    fun suggestedSaveRamFileName(rom: RomEntry, sav: Boolean = true) = rom.baseName + if (sav) ".sav" else ".srm"

    // Save states --------------------------------------------------------------------------

    fun stateDirectory(rom: RomEntry) = File(File(statesDirectory, rom.systemId), rom.baseName)
    fun stateFile(rom: RomEntry, id: String) = File(stateDirectory(rom), "$id.state")
    fun screenshotFile(rom: RomEntry, id: String) = File(stateDirectory(rom), "$id.png")
    private fun indexFile(rom: RomEntry) = File(stateDirectory(rom), "states.json")

    private fun readIndexLocked(rom: RomEntry): SaveStateIndex =
        runCatching { json.decodeFromString<SaveStateIndex>(indexFile(rom).readText()) }.getOrNull() ?: SaveStateIndex()

    private fun writeIndexLocked(rom: RomEntry, index: SaveStateIndex) =
        atomicWrite(indexFile(rom), json.encodeToString(index).toByteArray())

    fun readStateIndex(rom: RomEntry): List<SaveStateInfo> = synchronized(romLock(rom)) {
        readIndexLocked(rom).entries
    }

    fun replaceStateIndex(rom: RomEntry, entries: List<SaveStateInfo>) = synchronized(romLock(rom)) {
        writeIndexLocked(rom, SaveStateIndex(entries))
    }

    private fun upsertLocked(rom: RomEntry, info: SaveStateInfo) {
        val idx = readIndexLocked(rom)
        writeIndexLocked(rom, SaveStateIndex(idx.entries.filter { it.id != info.id } + info))
    }

    /** All states (newest first) whose payload exists. */
    fun listStates(rom: RomEntry): List<SaveStateInfo> = synchronized(romLock(rom)) {
        readIndexLocked(rom).entries.filter { stateFile(rom, it.id).isFile }.sortedByDescending { it.modifiedAt }
    }

    fun state(rom: RomEntry, id: String): SaveStateInfo? = synchronized(romLock(rom)) {
        readIndexLocked(rom).entries.firstOrNull { it.id == id }
    }

    /** Sections in Delta order: Auto Save, Quick Save, General, Locked. */
    fun sections(rom: RomEntry): Map<SaveStateType, List<SaveStateInfo>> = synchronized(romLock(rom)) {
        val all = listStates(rom)
        SaveStateType.entries.associateWith { t -> all.filter { it.type == t } }
    }

    /** Newest auto save, if any (used for "Resume Auto Save" / Continue Playing). */
    fun latestAutoState(rom: RomEntry): SaveStateInfo? = synchronized(romLock(rom)) {
        listStates(rom).firstOrNull { it.isAuto }
    }

    /** The auto slot to overwrite next: the missing one, else the older of auto1/auto2. */
    fun nextAutoId(rom: RomEntry): String = synchronized(romLock(rom)) {
        val autos = listStates(rom).filter { it.isAuto }.associateBy { it.id }
        when {
            AUTO_IDS[0] !in autos -> AUTO_IDS[0]
            AUTO_IDS[1] !in autos -> AUTO_IDS[1]
            else -> AUTO_IDS.minBy { autos.getValue(it).modifiedAt }
        }
    }

    /**
     * Writes a state. [type] AUTO rotates between `auto1`/`auto2`, QUICK uses `quick`,
     * GENERAL creates a new UUID unless [id] targets an existing general state.
     * Locked states are never overwritten.
     */
    fun writeState(
        rom: RomEntry,
        payload: ByteArray,
        header: SaveStateHeader,
        screenshotPng: ByteArray?,
        type: SaveStateType,
        id: String? = null,
        name: String? = null,
    ): SaveStateInfo = synchronized(romLock(rom)) {
        val targetId = id ?: when (type) {
            SaveStateType.AUTO -> nextAutoId(rom)
            SaveStateType.QUICK -> QUICK_ID
            else -> UUID.randomUUID().toString()
        }
        val existing = state(rom, targetId)
        if (existing?.isLocked == true) throw SaveTransferException.locked()
        val now = System.currentTimeMillis()
        atomicWrite(stateFile(rom, targetId), SaveStateContainer.encode(payload, header))
        val shot = screenshotFile(rom, targetId)
        if (screenshotPng != null) atomicWrite(shot, screenshotPng) else shot.delete()
        val kind = when (type) {
            SaveStateType.AUTO -> SaveStateInfo.KIND_AUTO
            SaveStateType.QUICK -> SaveStateInfo.KIND_QUICK
            else -> SaveStateInfo.KIND_GENERAL
        }
        val info = SaveStateInfo(
            id = targetId,
            kind = kind,
            name = name ?: existing?.name ?: if (kind == SaveStateInfo.KIND_GENERAL) nextGeneralName(rom) else null,
            locked = type == SaveStateType.LOCKED,
            createdAt = existing?.createdAt ?: now,
            modifiedAt = now,
            coreId = header.coreId,
            systemId = header.systemId,
        )
        upsertLocked(rom, info)
        info
    }

    private fun nextGeneralName(rom: RomEntry): String {
        val states = listStates(rom)
        val used = states.mapNotNull { it.name }.toSet()
        var n = states.count { it.kind == SaveStateInfo.KIND_GENERAL } + 1
        while (DeltaI18n.tr(StrKey.SAVES_DEFAULT_NUMBERED, n) in used) n++
        return DeltaI18n.tr(StrKey.SAVES_DEFAULT_NUMBERED, n)
    }

    fun readState(rom: RomEntry, id: String): Pair<SaveStateHeader?, ByteArray> = synchronized(romLock(rom)) {
        val f = stateFile(rom, id)
        if (!f.isFile) throw SaveTransferException.noSaveYet()
        SaveStateContainer.decode(f.readBytes())
    }

    fun rename(rom: RomEntry, id: String, name: String?): SaveStateInfo? = synchronized(romLock(rom)) {
        val info = state(rom, id) ?: return@synchronized null
        val updated = info.copy(name = name?.trim()?.takeIf { it.isNotEmpty() })
        upsertLocked(rom, updated)
        updated
    }

    /** Locks / unlocks a general state (auto and quick saves cannot be locked). */
    fun setLocked(rom: RomEntry, id: String, locked: Boolean): SaveStateInfo? = synchronized(romLock(rom)) {
        val info = state(rom, id) ?: return@synchronized null
        if (info.kind != SaveStateInfo.KIND_GENERAL) return@synchronized info
        val updated = info.copy(locked = locked)
        upsertLocked(rom, updated)
        updated
    }

    fun deleteState(rom: RomEntry, id: String, force: Boolean = true): Boolean = synchronized(romLock(rom)) {
        val info = state(rom, id)
        if (!force && info?.isLocked == true) throw SaveTransferException.locked()
        val a = stateFile(rom, id).delete()
        screenshotFile(rom, id).delete()
        val idx = readIndexLocked(rom)
        if (idx.entries.any { it.id == id }) writeIndexLocked(rom, SaveStateIndex(idx.entries.filter { it.id != id }))
        a
    }

    fun deleteAutoStates(rom: RomEntry) = synchronized(romLock(rom)) {
        val ids = LinkedHashSet<String>()
        ids.addAll(AUTO_IDS)
        ids.add("auto")
        for (entry in readStateIndex(rom)) {
            if (entry.isAuto || entry.id == "auto") {
                ids.add(entry.id)
            }
        }
        for (id in ids) {
            deleteState(rom, id, force = true)
        }
    }

    fun latestScreenshot(rom: RomEntry): File? = synchronized(romLock(rom)) {
        listStates(rom).firstOrNull { screenshotFile(rom, it.id).isFile }?.let { screenshotFile(rom, it.id) }
    }

    fun exportState(rom: RomEntry, id: String): ByteArray = synchronized(romLock(rom)) {
        val f = stateFile(rom, id)
        if (!f.isFile || f.length() == 0L) throw SaveTransferException.noSaveYet()
        f.readBytes()
    }

    fun suggestedStateFileName(rom: RomEntry, info: SaveStateInfo): String =
        rom.baseName + "." + (info.name ?: info.id).map { if (it in "/\\:?%*|\"<>") '_' else it }.joinToString("") + ".svs"

    /** Imports an `.svs` / raw state as a new General state (or into [targetId] if given). */
    fun importState(data: ByteArray, rom: RomEntry, expectedCoreId: String?, name: String? = null, targetId: String? = null): SaveStateInfo =
        synchronized(romLock(rom)) {
            if (data.size > MAX_SAVE_BYTES * 8) throw SaveTransferException.tooLarge(data.size)
            val (header, payload) = SaveStateContainer.decode(data)
            if (header != null) {
                if (header.systemId != rom.systemId) throw SaveTransferException.wrongSystem(rom.systemId, header.systemId)
                if (expectedCoreId != null && header.coreId != expectedCoreId) throw SaveTransferException.wrongCore(expectedCoreId, header.coreId)
            }
            val normalized = header ?: SaveStateHeader(expectedCoreId ?: "unknown", rom.systemId, rom.crc32 ?: 0, System.currentTimeMillis() / 1000.0)
            val targetType = targetId?.let { state(rom, it)?.type } ?: SaveStateType.GENERAL
            val info = writeState(rom, payload, normalized, null, if (targetType == SaveStateType.LOCKED) SaveStateType.GENERAL else targetType, id = targetId, name = name)
            if (!stateFile(rom, info.id).isFile) throw SaveTransferException.verificationFailed()
            info
        }

    fun deleteAllData(rom: RomEntry) = synchronized(romLock(rom)) {
        saveRamFile(rom).delete()
        stateDirectory(rom).deleteRecursively()
    }

    companion object {
        val AUTO_IDS = listOf("auto1", "auto2")
        const val QUICK_ID = "quick"
        const val MAX_SAVE_BYTES = 16 * 1024 * 1024

        fun validateSaveRam(data: ByteArray) {
            if (data.isEmpty()) throw SaveTransferException.emptyFile()
            if (data.size > MAX_SAVE_BYTES) throw SaveTransferException.tooLarge(data.size)
            if (data.size >= 4 && data[0] == 0x50.toByte() && data[1] == 0x4B.toByte() && data[2] == 0x03.toByte() && data[3] == 0x04.toByte()) {
                throw SaveTransferException.zipArchive()
            }
        }

        fun atomicWrite(target: File, data: ByteArray) {
            val dir = target.parentFile?.also { it.mkdirs() } ?: File(".")
            val safePrefix = ".${target.name.take(64)}.".let { if (it.length < 3) ".delta." else it }
            val tmp = File.createTempFile(safePrefix, ".tmp", dir)
            var moved = false
            try {
                tmp.outputStream().use { out ->
                    out.write(data)
                    out.fd.sync()
                }
                try {
                    Files.move(
                        tmp.toPath(),
                        target.toPath(),
                        StandardCopyOption.REPLACE_EXISTING,
                        StandardCopyOption.ATOMIC_MOVE,
                    )
                } catch (_: AtomicMoveNotSupportedException) {
                    Files.move(
                        tmp.toPath(),
                        target.toPath(),
                        StandardCopyOption.REPLACE_EXISTING,
                    )
                }
                moved = true
            } finally {
                if (!moved) runCatching { tmp.delete() }
            }
        }
    }
}
