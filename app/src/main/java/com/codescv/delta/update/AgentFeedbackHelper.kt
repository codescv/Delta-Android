package com.codescv.delta.update

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ComponentName
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.net.Uri
import android.os.Build
import android.os.Process
import android.provider.OpenableColumns
import android.util.Log
import android.webkit.MimeTypeMap
import android.widget.Toast
import androidx.core.content.FileProvider
import com.codescv.delta.BuildConfig
import com.codescv.delta.DeltaApplication
import com.codescv.delta.R
import com.codescv.delta.diag.AndroidLogcatReader
import com.codescv.delta.diag.CrashLogRecorder
import com.codescv.delta.diag.CrashLogStorage
import com.codescv.delta.diag.DeltaDiagLog
import com.codescv.delta.diag.ProcessLogcatReader
import com.codescv.delta.i18n.DeltaI18n
import java.io.File
import java.io.IOException
import java.net.URLEncoder
import java.util.Locale

/**
 * Helper for locally persisted Agent feedback email configuration, email validation,
 * subject formatting, `mailto:` URI generation, and optional feedback image attachment staging.
 */
object AgentFeedbackHelper {
    /** A feedback attachment staged in `cacheDir/feedback/` and exposed through the app [FileProvider]. */
    data class StagedFeedbackImage(
        val file: File,
        val contentUri: Uri,
        val displayName: String,
        val mimeType: String,
    )

    /** Staged attachments prepared off the main thread for feedback dispatch. */
    data class PreparedFeedbackAttachments(
        val image: StagedFeedbackImage? = null,
        val diagnosticLog: StagedFeedbackImage? = null,
        val imageFailed: Boolean = false,
        val logFailed: Boolean = false,
    ) {
        val all: List<StagedFeedbackImage>
            get() = listOfNotNull(image, diagnosticLog)
    }

    const val PREF_KEY_AGENT_FEEDBACK_EMAIL = "agent_feedback_email"
    const val DEFAULT_EMAIL = ""
    const val EMAIL_PLACEHOLDER = "agent@example.com"
    const val PROJECT_PREFIX = "delta-android"

    private const val MAX_EMAIL_LENGTH = 254
    private const val MAX_LOCAL_PART_LENGTH = 64
    private const val MAX_FALLBACK_SUMMARY_LENGTH = 60
    private const val DEFAULT_SUMMARY_FALLBACK = "Feedback"
    private const val IMAGE_SUMMARY_PREFIX = "Image: "
    private const val MAX_ATTACHMENT_NAME_LENGTH = 100
    private const val DEFAULT_ATTACHMENT_BASENAME = "feedback_image"
    private const val DEFAULT_IMAGE_MIME_TYPE = "image/*"
    private const val FEEDBACK_CACHE_DIR = "feedback"
    private const val FEEDBACK_CLIP_LABEL = "feedback_image"
    private const val TAG = "AgentFeedbackHelper"

    private val LOCAL_PART_REGEX = Regex("^[A-Za-z0-9.!#\$%&'*+/=?^_`{|}~-]+\$")
    private val DOMAIN_LABEL_REGEX = Regex("^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$")
    private val TLD_LABEL_REGEX = Regex("^[A-Za-z]{2,63}$")
    private val WHITESPACE_OR_CONTROL_REGEX = Regex("[\\s\\p{Cntrl}]")
    private val LINE_BREAK_RUN_REGEX = Regex("[\\r\\n]+")
    private val FILE_EXTENSION_REGEX = Regex("^[a-z0-9]{1,8}$")
    private val UNSAFE_FILENAME_CHARS_REGEX = Regex("[\\p{Cntrl}/\\\\:*?\"<>|]")

    fun normalizeEmail(raw: String?): String = raw?.trim().orEmpty()

    /**
     * Validates a standard single-recipient email address without relying on Android framework stubs.
     * Rejects blank addresses, header-injection control chars, missing TLD, and malformed labels.
     */
    fun isValidEmail(raw: String?): Boolean {
        val candidate = normalizeEmail(raw)
        if (candidate.isEmpty() || candidate.length > MAX_EMAIL_LENGTH) return false
        if (WHITESPACE_OR_CONTROL_REGEX.containsMatchIn(candidate)) return false

        val atIndex = candidate.indexOf('@')
        if (atIndex <= 0 || atIndex != candidate.lastIndexOf('@') || atIndex == candidate.lastIndex) {
            return false
        }

        val local = candidate.substring(0, atIndex)
        val domain = candidate.substring(atIndex + 1)
        if (local.length > MAX_LOCAL_PART_LENGTH) return false
        if (local.startsWith('.') || local.endsWith('.') || local.contains("..")) return false
        if (!LOCAL_PART_REGEX.matches(local)) return false

        if (domain.startsWith('.') || domain.endsWith('.') || domain.contains("..")) return false
        val labels = domain.split('.')
        if (labels.size < 2) return false
        if (!labels.all { DOMAIN_LABEL_REGEX.matches(it) }) return false
        return TLD_LABEL_REGEX.matches(labels.last())
    }

    /** Normalizes an app `versionName` (such as `2.0.5` or `2.0.5-DEBUG`) to a `v2.0.5` tag. */
    fun normalizeVersionTag(versionName: String): String {
        val stripped =
            SemanticVersion.stripDebugSuffix(versionName)
                .orEmpty()
                .removePrefix("v")
                .removePrefix("V")
                .trim()
        return if (stripped.isEmpty()) "v0.0.0" else "v$stripped"
    }

    /**
     * Resolves a single-line summary from explicit [summary] input or falls back to the first
     * non-blank line of [details] when [summary] is blank. When both are blank and an image
     * [attachmentName] is present, falls back to `Image: <name>`.
     */
    fun resolveSummary(
        summary: String,
        details: String = "",
        attachmentName: String? = null,
    ): String {
        val explicit = summary.trim().replace(LINE_BREAK_RUN_REGEX, " ").trim()
        if (explicit.isNotEmpty()) return explicit

        val firstDetailLine =
            details.lineSequence()
                .map { it.trim() }
                .firstOrNull { it.isNotEmpty() }
                .orEmpty()
        val fallback =
            firstDetailLine.ifEmpty {
                val name = attachmentName?.replace(LINE_BREAK_RUN_REGEX, " ")?.trim().orEmpty()
                if (name.isEmpty()) "" else "$IMAGE_SUMMARY_PREFIX$name"
            }
        return if (fallback.length > MAX_FALLBACK_SUMMARY_LENGTH) {
            fallback.take(MAX_FALLBACK_SUMMARY_LENGTH).trimEnd() + "…"
        } else {
            fallback
        }
    }

    /** Formats the email subject with the `delta-android:` project prefix and normalized version tag. */
    fun formatSubject(
        summary: String,
        versionName: String = BuildConfig.VERSION_NAME,
    ): String {
        val tag = normalizeVersionTag(versionName)
        val cleanSummary =
            summary.trim()
                .replace(LINE_BREAK_RUN_REGEX, " ")
                .trim()
                .ifEmpty { DEFAULT_SUMMARY_FALLBACK }
        return "$PROJECT_PREFIX: [$tag] $cleanSummary"
    }

    /** Formats the email body combining user feedback details with app version metadata. */
    fun formatEmailBody(
        summary: String,
        details: String,
        versionName: String = BuildConfig.VERSION_NAME,
        versionCode: Int = BuildConfig.VERSION_CODE,
        attachmentName: String? = null,
        diagnosticLogName: String? = null,
    ): String {
        val normalizedAttachment = attachmentName?.replace(LINE_BREAK_RUN_REGEX, " ")?.trim().orEmpty()
        val normalizedLog = diagnosticLogName?.replace(LINE_BREAK_RUN_REGEX, " ")?.trim().orEmpty()
        val normalizedDetails = details.replace("\r\n", "\n").replace('\r', '\n').trim()
        val normalizedSummary = summary.trim().replace(LINE_BREAK_RUN_REGEX, " ").trim()
        val content = normalizedDetails.ifEmpty { normalizedSummary }
        val tag = normalizeVersionTag(versionName)
        return buildString {
            if (content.isNotEmpty()) {
                append(content)
                append("\n\n")
            }
            if (normalizedAttachment.isNotEmpty() || normalizedLog.isNotEmpty()) {
                if (normalizedAttachment.isNotEmpty()) {
                    append("Attachment: ")
                    append(normalizedAttachment)
                    append("\n")
                }
                if (normalizedLog.isNotEmpty()) {
                    append("Diagnostic Log: ")
                    append(normalizedLog)
                    append("\n")
                }
                append("\n")
            }
            append("---\n")
            append("App: Delta-Android ")
            append(tag)
            append(" (")
            append(versionCode)
            append(")")
        }
    }

    /** Percent-encodes a `mailto:` query parameter value per RFC 6068 (`%20` instead of `+`). */
    internal fun encodeMailtoParam(value: String): String =
        URLEncoder.encode(value, Charsets.UTF_8.name()).replace("+", "%20")

    /**
     * Builds an RFC 6068 `mailto:` URI for [email] with formatted `delta-android:` subject
     * and optional [body]. Throws [IllegalArgumentException] if [email] is not valid.
     */
    fun buildMailtoUri(
        email: String,
        summary: String,
        body: String = "",
        versionName: String = BuildConfig.VERSION_NAME,
    ): String {
        val normalizedEmail = normalizeEmail(email)
        require(isValidEmail(normalizedEmail)) { "Invalid feedback email address" }

        val subject = formatSubject(summary = summary, versionName = versionName)
        val encodedSubject = encodeMailtoParam(subject)
        val normalizedBody = body.replace("\r\n", "\n").replace('\r', '\n').trim()

        return if (normalizedBody.isEmpty()) {
            "mailto:$normalizedEmail?subject=$encodedSubject"
        } else {
            "mailto:$normalizedEmail?subject=$encodedSubject&body=${encodeMailtoParam(normalizedBody)}"
        }
    }

    /**
     * Produces a safe single-segment file name for a staged attachment: strips path separators and
     * control/reserved characters, limits length, and appends an extension derived from [extension]
     * when [rawName] has none.
     */
    fun sanitizeAttachmentName(
        rawName: String?,
        extension: String? = null,
    ): String {
        val baseName =
            rawName.orEmpty()
                .substringAfterLast('/')
                .substringAfterLast('\\')
                .replace(UNSAFE_FILENAME_CHARS_REGEX, "_")
                .trim()
                .trim('.')
                .ifEmpty { DEFAULT_ATTACHMENT_BASENAME }
        val cleanExtension =
            extension?.trim()
                ?.trimStart('.')
                ?.lowercase()
                ?.takeIf { FILE_EXTENSION_REGEX.matches(it) }
        val withExtension =
            if (cleanExtension != null && !baseName.contains('.')) "$baseName.$cleanExtension" else baseName
        if (withExtension.length <= MAX_ATTACHMENT_NAME_LENGTH) return withExtension
        val dot = withExtension.lastIndexOf('.')
        val suffix = if (dot > 0 && withExtension.length - dot <= 9) withExtension.substring(dot) else ""
        return withExtension.take(MAX_ATTACHMENT_NAME_LENGTH - suffix.length) + suffix
    }

    /** Returns the user-visible display name of [uri] (via [OpenableColumns.DISPLAY_NAME]) when available. */
    fun queryDisplayName(
        context: Context,
        uri: Uri,
    ): String? {
        val fromResolver =
            try {
                context.contentResolver
                    .query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { cursor ->
                        val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (index >= 0 && cursor.moveToFirst()) cursor.getString(index) else null
                    }
            } catch (e: Exception) {
                Log.w(TAG, "Unable to query display name for feedback image", e)
                null
            }
        return fromResolver?.takeIf { it.isNotBlank() } ?: uri.lastPathSegment?.takeIf { it.isNotBlank() }
    }

    /** Ensures `cacheDir/feedback/` exists and purges ONLY stale files older than 24h (keeps fresh siblings). */
    private fun ensureFeedbackCacheDir(context: Context): File {
        val feedbackDir = File(context.cacheDir, FEEDBACK_CACHE_DIR)
        if (feedbackDir.isDirectory) {
            CrashLogStorage.purgeStaleFiles(feedbackDir)
        } else if (!feedbackDir.mkdirs()) {
            throw IOException("Unable to create ${feedbackDir.absolutePath}")
        }
        return feedbackDir
    }

    /**
     * Copies the image at [sourceUri] into `cacheDir/feedback/` without wiping sibling staged files
     * (purging only files >24h old), and returns its [FileProvider] `content://` URI, or `null` when
     * the source cannot be read.
     */
    fun stageFeedbackImage(
        context: Context,
        sourceUri: Uri,
        preferredName: String? = null,
    ): StagedFeedbackImage? {
        val resolver = context.contentResolver
        val mimeType =
            resolver.getType(sourceUri)?.takeIf { it.startsWith("image/") } ?: DEFAULT_IMAGE_MIME_TYPE
        val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(mimeType)
        val displayName =
            sanitizeAttachmentName(
                rawName = preferredName?.takeIf { it.isNotBlank() } ?: queryDisplayName(context, sourceUri),
                extension = extension,
            )
        return try {
            val feedbackDir = ensureFeedbackCacheDir(context)
            val target = File(feedbackDir, displayName)
            val input = resolver.openInputStream(sourceUri) ?: throw IOException("Unable to open $sourceUri")
            input.use { source -> target.outputStream().use { sink -> source.copyTo(sink) } }
            if (target.length() == 0L) throw IOException("Empty feedback image")
            val contentUri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", target)
            StagedFeedbackImage(
                file = target,
                contentUri = contentUri,
                displayName = displayName,
                mimeType = mimeType,
            )
        } catch (e: Exception) {
            Log.w(TAG, "Unable to stage feedback image", e)
            null
        }
    }

    /**
     * Collects recent ~10 min diagnostic logs (in-memory ring + ≤30m previous crash + per-process
     * logcat) and stages a UTF-8 `.txt` attachment in `cacheDir/feedback/` without wiping sibling
     * files. MUST be called off the main thread (`Dispatchers.IO`).
     */
    fun stageDiagnosticLog(
        context: Context,
        summary: String,
        details: String,
        versionName: String = BuildConfig.VERSION_NAME,
        versionCode: Int = BuildConfig.VERSION_CODE,
        logcatReader: ProcessLogcatReader = AndroidLogcatReader(),
    ): StagedFeedbackImage? {
        return try {
            val nowMs = System.currentTimeMillis()
            val feedbackDir = ensureFeedbackCacheDir(context)
            val subject = formatSubject(summary = summary, versionName = versionName)
            val osInfo = "Android ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT})"
            val deviceInfo = "${Build.MANUFACTURER} ${Build.MODEL}".trim().ifBlank { "Android" }
            val localeTag = Locale.getDefault().toLanguageTag()
            val stateLines =
                runCatching {
                    val c = DeltaApplication.container
                    val prefs = c.preferences.value
                    val lib = c.library.value
                    listOf(
                        "roms=${lib.entries.size} favorites=${lib.favorites.size}",
                        "lang=${prefs.language} filter=${prefs.filter} syncProvider=${c.sync.uiState.value.provider.name}",
                    )
                }.getOrDefault(emptyList())
            val recentCrash = CrashLogRecorder.readRecentCrashIfFresh(context, nowMs = nowMs)
            val systemLines =
                logcatReader.readRecent(
                    pid = Process.myPid(),
                    windowMs = ProcessLogcatReader.DEFAULT_WINDOW_MS,
                    maxLines = ProcessLogcatReader.DEFAULT_MAX_LINES,
                    timeoutMs = ProcessLogcatReader.DEFAULT_TIMEOUT_MS,
                )
            val reportText =
                DeltaDiagLog.buildExportReport(
                    subject = subject,
                    versionName = normalizeVersionTag(versionName).removePrefix("v"),
                    versionCode = versionCode,
                    osInfo = osInfo,
                    deviceInfo = deviceInfo,
                    locale = localeTag,
                    userTitle = summary,
                    userDescription = details,
                    stateLines = stateLines,
                    previousCrash = recentCrash,
                    systemLogLines = systemLines,
                    nowMs = nowMs,
                )
            val fileName = DeltaDiagLog.formatAttachmentFilename(nowMs = nowMs)
            val target = File(feedbackDir, fileName)
            target.writeText(reportText, Charsets.UTF_8)
            val contentUri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", target)
            StagedFeedbackImage(
                file = target,
                contentUri = contentUri,
                displayName = fileName,
                mimeType = FeedbackEmailTargetResolver.TEXT_PLAIN_MIME,
            )
        } catch (e: Exception) {
            Log.w(TAG, "Unable to stage diagnostic log", e)
            null
        }
    }

    /**
     * Stages the optional image and optional diagnostic `.txt` log into `cacheDir/feedback/` so
     * both sibling files coexist cleanly. Call from `Dispatchers.IO`.
     */
    fun prepareFeedbackAttachments(
        context: Context,
        summary: String,
        details: String,
        versionName: String = BuildConfig.VERSION_NAME,
        versionCode: Int = BuildConfig.VERSION_CODE,
        attachmentUri: Uri? = null,
        attachmentName: String? = null,
        includeDiagnosticLogs: Boolean = false,
        logcatReader: ProcessLogcatReader = AndroidLogcatReader(),
    ): PreparedFeedbackAttachments {
        val stagedImage = attachmentUri?.let { stageFeedbackImage(context, it, attachmentName) }
        val imageFailed = attachmentUri != null && stagedImage == null
        val effectiveSummary = resolveSummary(summary, details, stagedImage?.displayName)
        val stagedLog =
            if (includeDiagnosticLogs && !imageFailed) {
                stageDiagnosticLog(
                    context = context,
                    summary = effectiveSummary,
                    details = details,
                    versionName = versionName,
                    versionCode = versionCode,
                    logcatReader = logcatReader,
                )
            } else {
                null
            }
        val logFailed = includeDiagnosticLogs && !imageFailed && stagedLog == null
        return PreparedFeedbackAttachments(
            image = stagedImage,
            diagnosticLog = stagedLog,
            imageFailed = imageFailed,
            logFailed = logFailed,
        )
    }

    fun getSavedEmail(prefs: SharedPreferences): String =
        normalizeEmail(prefs.getString(PREF_KEY_AGENT_FEEDBACK_EMAIL, DEFAULT_EMAIL))

    fun getSavedEmail(context: Context): String = getSavedEmail(UpdateManager.prefs(context))

    /**
     * Saves a trimmed valid email (or empty string to clear) into local [SharedPreferences].
     * Returns `false` without mutating preferences when [email] is non-empty and invalid.
     */
    fun saveEmail(
        prefs: SharedPreferences,
        email: String,
    ): Boolean {
        val normalized = normalizeEmail(email)
        if (normalized.isNotEmpty() && !isValidEmail(normalized)) {
            return false
        }
        prefs.edit().putString(PREF_KEY_AGENT_FEEDBACK_EMAIL, normalized).apply()
        return true
    }

    fun saveEmail(
        context: Context,
        email: String,
    ): Boolean = saveEmail(UpdateManager.prefs(context), email)

    /**
     * Dialog state after pressing "save email". Saving never dismisses the feedback dialog, so the already
     * entered title, description and image are kept.
     */
    data class EmailSaveState(
        val saved: Boolean,
        val emailInput: String,
        val lastSavedEmail: String,
        val emailError: Boolean,
    ) {
        val shouldDismiss: Boolean
            get() = false
    }

    /** Whether [emailInput] differs from [lastSavedEmail], i.e. whether the "save email" action is offered. */
    fun isEmailChanged(
        emailInput: String,
        lastSavedEmail: String,
    ): Boolean = normalizeEmail(emailInput) != normalizeEmail(lastSavedEmail)

    /**
     * Handles the "save email" action of the feedback dialog. A valid (or empty) email is persisted through
     * [persist] and becomes the new saved baseline; an invalid non-empty email is rejected with an error and
     * nothing is saved.
     */
    fun saveEmailFromDialog(
        emailInput: String,
        lastSavedEmail: String,
        persist: (String) -> Boolean,
    ): EmailSaveState {
        val normalized = normalizeEmail(emailInput)
        val valid = normalized.isEmpty() || isValidEmail(normalized)
        if (!valid || !persist(normalized)) {
            return EmailSaveState(
                saved = false,
                emailInput = emailInput,
                lastSavedEmail = lastSavedEmail,
                emailError = true,
            )
        }
        return EmailSaveState(
            saved = true,
            emailInput = normalized,
            lastSavedEmail = normalized,
            emailError = false,
        )
    }

    fun createSendToIntent(
        email: String,
        summary: String,
        body: String = "",
        versionName: String = BuildConfig.VERSION_NAME,
    ): Intent {
        val mailtoUri = buildMailtoUri(email = email, summary = summary, body = body, versionName = versionName)
        return Intent(Intent.ACTION_SENDTO, Uri.parse(mailtoUri))
    }

    /**
     * Opens the user's email app with a prefilled feedback email. Supports 0 attachments
     * (`ACTION_SENDTO` `mailto:`, fallback `ACTION_SEND` `message/rfc822` chooser), 1 attachment
     * (`ACTION_SEND`), and 2+ attachments (`ACTION_SEND_MULTIPLE`, `ClipData` with ALL URIs,
     * `grantUriPermission` on EVERY URI, `EXTRA_TEXT` as `String`, `hasSelector == false`).
     */
    fun launchFeedbackEmail(
        context: Context,
        email: String,
        summary: String,
        details: String,
        versionName: String = BuildConfig.VERSION_NAME,
        versionCode: Int = BuildConfig.VERSION_CODE,
        attachmentUri: Uri? = null,
        attachmentName: String? = null,
        includeDiagnosticLogs: Boolean = false,
        preparedAttachments: PreparedFeedbackAttachments? = null,
    ): Boolean {
        val prepared =
            preparedAttachments
                ?: prepareFeedbackAttachments(
                    context = context,
                    summary = summary,
                    details = details,
                    versionName = versionName,
                    versionCode = versionCode,
                    attachmentUri = attachmentUri,
                    attachmentName = attachmentName,
                    includeDiagnosticLogs = includeDiagnosticLogs,
                )
        if (prepared.imageFailed) {
            showToast(context, R.string.agent_feedback_image_attach_failed)
            return false
        }
        if (prepared.logFailed) {
            showToast(context, R.string.agent_feedback_log_attach_failed)
            return false
        }
        val attachments = prepared.all
        val effectiveAttachmentName = prepared.image?.displayName
        val effectiveLogName = prepared.diagnosticLog?.displayName
        val effectiveSummary = resolveSummary(summary, details, effectiveAttachmentName)
        val bodyBase =
            formatEmailBody(
                summary = effectiveSummary,
                details = details,
                versionName = versionName,
                versionCode = versionCode,
                attachmentName = effectiveAttachmentName,
                diagnosticLogName = effectiveLogName,
            )
        val fullBody = "$bodyBase • Android ${Build.VERSION.SDK_INT}"
        val hostActivity = context.findHostActivity()
        val launcher = hostActivity ?: context
        val needNewTask = hostActivity == null
        val normalizedEmail = normalizeEmail(email)
        require(isValidEmail(normalizedEmail)) { "Invalid feedback email address" }
        val subject = formatSubject(summary = effectiveSummary, versionName = versionName)

        if (attachments.isEmpty()) {
            val intent =
                createSendToIntent(
                    email = normalizedEmail,
                    summary = effectiveSummary,
                    body = fullBody,
                    versionName = versionName,
                )
            if (needNewTask) {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (launcher.tryStartActivity(intent)) return true
            val fallback =
                Intent(Intent.ACTION_SEND).apply {
                    type = FeedbackEmailTargetResolver.RFC822_MIME
                    putExtra(Intent.EXTRA_EMAIL, arrayOf(normalizedEmail))
                    putExtra(Intent.EXTRA_SUBJECT, subject)
                    putExtra(Intent.EXTRA_TEXT, fullBody)
                }
            val chooser =
                Intent.createChooser(fallback, null).apply {
                    if (needNewTask) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            if (launcher.tryStartActivity(chooser)) return true
            showToast(context, R.string.agent_feedback_no_email_app)
            return false
        }

        val uris = attachments.map { it.contentUri }
        val mimes = attachments.map { it.mimeType }
        val isMultiple = attachments.size >= 2

        val targets = resolveEmailComposeTargets(context, mimes)
        for (target in targets) {
            val spec =
                FeedbackEmailTargetResolver.buildAttachmentsSendSpec(
                    recipient = normalizedEmail,
                    subject = subject,
                    text = fullBody,
                    target = target,
                    attachmentUris = uris.map { it.toString() },
                )
            for (uri in uris) {
                runCatching {
                    context.grantUriPermission(
                        target.packageName,
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION,
                    )
                }
            }
            val intent =
                spec.toIntent(uris).apply {
                    if (needNewTask) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            if (launcher.tryStartActivity(intent)) return true
        }

        // Last resort only when no email client exposes a visible compose activity for the action/MIME.
        val fallbackMime =
            if (isMultiple) {
                FeedbackEmailTargetResolver.commonMimeType(mimes)
            } else {
                mimes.firstOrNull()?.ifBlank { FeedbackEmailTargetResolver.WILDCARD_MIME }
                    ?: FeedbackEmailTargetResolver.WILDCARD_MIME
            }
        val fallbackAction = if (isMultiple) Intent.ACTION_SEND_MULTIPLE else Intent.ACTION_SEND
        val clipLabel =
            if (isMultiple) FeedbackEmailTargetResolver.MULTI_CLIP_LABEL else FeedbackEmailTargetResolver.CLIP_LABEL
        val sendIntent =
            Intent(fallbackAction).apply {
                type = fallbackMime
                putExtra(Intent.EXTRA_EMAIL, arrayOf(normalizedEmail))
                putExtra(Intent.EXTRA_SUBJECT, subject)
                putExtra(Intent.EXTRA_TEXT, fullBody)
                if (isMultiple) {
                    putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(uris))
                } else {
                    putExtra(Intent.EXTRA_STREAM, uris.first())
                }
                clipData = buildAttachmentsClipData(clipLabel, uris)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
        val chooser =
            Intent.createChooser(sendIntent, null).apply {
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                if (needNewTask) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        if (launcher.tryStartActivity(chooser)) return true
        showToast(context, R.string.agent_feedback_no_email_app)
        return false
    }

    private fun resolveEmailComposeTargets(
        context: Context,
        attachmentMimes: List<String>,
    ): List<EmailComposeTarget> {
        val pm = context.packageManager
        val mailtoProbe = Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:"))
        val defaultMailto = runCatching { pm.resolveDefaultActivity(mailtoProbe) }.getOrNull()
        val mailtoActivities =
            (
                pm.queryActivitiesSafe(mailtoProbe, PackageManager.MATCH_DEFAULT_ONLY) +
                    pm.queryActivitiesSafe(mailtoProbe, 0)
            ).distinct()
        return FeedbackEmailTargetResolver.resolveComposeTargets(
            defaultMailto = defaultMailto,
            mailtoActivities = mailtoActivities,
            attachmentMimes = attachmentMimes,
        ) { pkg, action, mime ->
            val probe =
                Intent(action).apply {
                    type = mime
                    setPackage(pkg)
                }
            pm.queryActivitiesSafe(probe, PackageManager.MATCH_DEFAULT_ONLY)
                .ifEmpty { pm.queryActivitiesSafe(probe, 0) }
        }
    }

    private fun buildAttachmentsClipData(
        label: String,
        uris: List<Uri>,
    ): ClipData {
        val clip = ClipData.newRawUri(label, uris[0])
        for (i in 1 until uris.size) {
            clip.addItem(ClipData.Item(uris[i]))
        }
        return clip
    }

    private fun FeedbackSendIntentSpec.toIntent(streamUris: List<Uri>): Intent {
        val intent = Intent(action)
        val explicitClass = className
        if (explicitClass != null) {
            intent.component = ComponentName(packageName, explicitClass)
        } else {
            intent.setPackage(packageName)
        }
        intent.type = mimeType
        intent.putExtra(Intent.EXTRA_EMAIL, recipients.toTypedArray())
        intent.putExtra(Intent.EXTRA_SUBJECT, subject)
        intent.putExtra(Intent.EXTRA_TEXT, text)
        if (action == FeedbackEmailTargetResolver.ACTION_SEND_MULTIPLE) {
            intent.putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(streamUris))
        } else {
            intent.putExtra(Intent.EXTRA_STREAM, streamUris.first())
        }
        intent.clipData = buildAttachmentsClipData(clipLabel, streamUris)
        if (grantReadUriPermission) intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        // hasSelector is always false by contract: never set `selector` on an explicit ACTION_SEND(_MULTIPLE).
        return intent
    }

    private fun Context.tryStartActivity(intent: Intent): Boolean =
        try {
            startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }

    private fun PackageManager.resolveDefaultActivity(intent: Intent): ResolvedEmailActivity? {
        val info =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                resolveActivity(intent, PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong()))
            } else {
                @Suppress("DEPRECATION")
                resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
            }
        return info?.toResolvedEmailActivity()
    }

    private fun PackageManager.queryActivitiesSafe(
        intent: Intent,
        flags: Int,
    ): List<ResolvedEmailActivity> =
        runCatching {
            val infos =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(flags.toLong()))
                } else {
                    @Suppress("DEPRECATION")
                    queryIntentActivities(intent, flags)
                }
            infos.mapNotNull { it.toResolvedEmailActivity() }
        }.getOrDefault(emptyList())

    private fun ResolveInfo.toResolvedEmailActivity(): ResolvedEmailActivity? {
        val info = activityInfo ?: return null
        val pkg = info.packageName ?: return null
        val name = info.name ?: return null
        return ResolvedEmailActivity(packageName = pkg, activityName = name)
    }

    private fun showToast(
        context: Context,
        messageRes: Int,
    ) {
        val loc = DeltaI18n.localizedContext(context)
        Toast.makeText(
            context.applicationContext,
            loc.getString(messageRes),
            Toast.LENGTH_LONG,
        ).show()
    }

    private tailrec fun Context.findHostActivity(): Activity? =
        when (this) {
            is Activity -> this
            is ContextWrapper -> baseContext.findHostActivity()
            else -> null
        }
}
