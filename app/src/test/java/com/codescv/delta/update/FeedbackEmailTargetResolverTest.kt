package com.codescv.delta.update

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FeedbackEmailTargetResolverTest {
    private val gmailCompose =
        ResolvedEmailActivity(
            FeedbackEmailTargetResolver.GMAIL_PACKAGE,
            "com.google.android.gm.ComposeActivityGmailExternal",
        )
    private val gmailMultiCompose =
        ResolvedEmailActivity(
            FeedbackEmailTargetResolver.GMAIL_PACKAGE,
            "com.google.android.gm.ComposeActivityGmailExternalMulti",
        )
    private val outlookCompose =
        ResolvedEmailActivity(
            "com.microsoft.office.outlook",
            "com.microsoft.office.outlook.compose.ComposeLauncherActivity",
        )
    private val qqMailCompose =
        ResolvedEmailActivity(
            "com.tencent.androidqqmail",
            "com.tencent.qqmail.launcher.desktop.LauncherActivity",
        )
    private val aospResolver = ResolvedEmailActivity("android", "com.android.internal.app.ResolverActivity")
    private val oplusResolver = ResolvedEmailActivity("com.oplus.resolver", "com.oplus.resolver.OplusResolverActivity")
    private val intentResolverChooser =
        ResolvedEmailActivity(
            "com.android.intentresolver",
            "com.android.intentresolver.ChooserActivity",
        )

    @Test
    fun isSystemResolverFiltersAndroidOplusIntentResolverAndResolverChooserActivities() {
        assertTrue(FeedbackEmailTargetResolver.isSystemResolver(aospResolver))
        assertTrue(FeedbackEmailTargetResolver.isSystemResolver(oplusResolver))
        assertTrue(FeedbackEmailTargetResolver.isSystemResolver(intentResolverChooser))
        assertTrue(
            FeedbackEmailTargetResolver.isSystemResolver(
                ResolvedEmailActivity("com.google.android.intentresolver", "x.Foo"),
            ),
        )
        assertTrue(
            FeedbackEmailTargetResolver.isSystemResolver(
                ResolvedEmailActivity("com.example.oem", "com.example.oem.CustomChooserActivity"),
            ),
        )
        assertTrue(FeedbackEmailTargetResolver.isSystemResolver(ResolvedEmailActivity(" ", "x")))
        assertFalse(FeedbackEmailTargetResolver.isSystemResolver(gmailCompose))
        assertFalse(FeedbackEmailTargetResolver.isSystemResolver(outlookCompose))
        assertFalse(FeedbackEmailTargetResolver.isSystemResolver(qqMailCompose))
    }

    @Test
    fun defaultEmailPackageIgnoresResolversAndUnverifiedOemSystemPackages() {
        val mailto = listOf(gmailCompose, outlookCompose)
        assertEquals(
            "com.microsoft.office.outlook",
            FeedbackEmailTargetResolver.defaultEmailPackage(outlookCompose, mailto),
        )
        assertNull(FeedbackEmailTargetResolver.defaultEmailPackage(null, mailto))
        assertNull(FeedbackEmailTargetResolver.defaultEmailPackage(aospResolver, mailto))
        assertNull(FeedbackEmailTargetResolver.defaultEmailPackage(oplusResolver, mailto))

        val oplusMail = ResolvedEmailActivity("com.oplus.mail", "com.oplus.mail.ComposeActivity")
        assertNull(FeedbackEmailTargetResolver.defaultEmailPackage(oplusMail, mailto))
        assertEquals(
            "com.oplus.mail",
            FeedbackEmailTargetResolver.defaultEmailPackage(oplusMail, mailto + oplusMail),
        )
    }

    @Test
    fun orderEmailPackagesPutsDefaultThenGmailThenOtherMailtoHandlers() {
        val mailto = listOf(qqMailCompose, aospResolver, outlookCompose, gmailCompose)
        assertEquals(
            listOf("com.microsoft.office.outlook", "com.google.android.gm", "com.tencent.androidqqmail"),
            FeedbackEmailTargetResolver.orderEmailPackages(outlookCompose, mailto),
        )
        assertEquals(
            listOf("com.google.android.gm", "com.tencent.androidqqmail", "com.microsoft.office.outlook"),
            FeedbackEmailTargetResolver.orderEmailPackages(oplusResolver, mailto),
        )
        assertEquals(
            listOf("com.tencent.androidqqmail"),
            FeedbackEmailTargetResolver.orderEmailPackages(
                defaultMailto = aospResolver,
                mailtoActivities = listOf(qqMailCompose, intentResolverChooser),
                includeGmailIfInstalled = false,
            ),
        )
    }

    @Test
    fun sendMimeCandidatesNeverClampTextPlainOrBlankToImageWildcard() {
        assertEquals(
            listOf("image/png", "image/*", "*/*", "message/rfc822"),
            FeedbackEmailTargetResolver.sendMimeCandidates("image/png"),
        )
        assertEquals(
            listOf("text/plain", "text/*", "*/*", "message/rfc822"),
            FeedbackEmailTargetResolver.sendMimeCandidates("text/plain"),
        )
        assertFalse(FeedbackEmailTargetResolver.sendMimeCandidates("text/plain").contains("image/*"))
        assertEquals(
            listOf("*/*", "message/rfc822"),
            FeedbackEmailTargetResolver.sendMimeCandidates(" "),
        )
        assertEquals(
            listOf("*/*", "message/rfc822"),
            FeedbackEmailTargetResolver.sendMimeCandidates(null),
        )
    }

    @Test
    fun sendMultipleMimeCandidatesComputeTightestCommonMime() {
        assertEquals(
            listOf("*/*", "message/rfc822"),
            FeedbackEmailTargetResolver.sendMultipleMimeCandidates(listOf("image/png", "text/plain")),
        )
        assertEquals(
            listOf("image/*", "*/*", "message/rfc822"),
            FeedbackEmailTargetResolver.sendMultipleMimeCandidates(listOf("image/png", "image/jpeg")),
        )
        assertEquals(
            listOf("text/plain", "text/*", "*/*", "message/rfc822"),
            FeedbackEmailTargetResolver.sendMultipleMimeCandidates(listOf("text/plain", "text/plain")),
        )
    }

    @Test
    fun singleTextPlainLogUsesActionSendTextPlainAndNeverProbesImageWildcard() {
        val queried = mutableListOf<Triple<String, String, String>>()
        val targets =
            FeedbackEmailTargetResolver.resolveComposeTargets(
                defaultMailto = gmailCompose,
                mailtoActivities = listOf(gmailCompose),
                attachmentMimes = listOf("text/plain"),
            ) { pkg, action, mime ->
                queried += Triple(pkg, action, mime)
                if (pkg == FeedbackEmailTargetResolver.GMAIL_PACKAGE &&
                    action == FeedbackEmailTargetResolver.ACTION_SEND &&
                    mime == "text/plain"
                ) {
                    listOf(gmailCompose)
                } else {
                    emptyList()
                }
            }
        assertEquals(
            listOf(
                EmailComposeTarget(
                    FeedbackEmailTargetResolver.GMAIL_PACKAGE,
                    gmailCompose.activityName,
                    "text/plain",
                    FeedbackEmailTargetResolver.ACTION_SEND,
                ),
            ),
            targets,
        )
        assertTrue(queried.all { it.second == FeedbackEmailTargetResolver.ACTION_SEND })
        assertTrue(queried.none { it.third == "image/*" })

        val logUri = "content://com.codescv.delta.fileprovider/feedback/delta-android-diag-20261212-090000.txt"
        val spec =
            FeedbackEmailTargetResolver.buildAttachmentsSendSpec(
                recipient = "agent@example.com",
                subject = AgentFeedbackHelper.formatSubject("Audio crackle", "2.3.2"),
                text = "body",
                target = targets.first(),
                attachmentUris = listOf(logUri),
            )
        assertEquals(FeedbackEmailTargetResolver.ACTION_SEND, spec.action)
        assertEquals("text/plain", spec.mimeType)
        assertEquals(listOf(logUri), spec.streamUris)
        assertFalse(spec.hasSelector)
        assertTrue(spec.grantReadUriPermission)
    }

    @Test
    fun findSendActivityPrefersMailtoActivityWithinPackage() {
        val other =
            ResolvedEmailActivity(
                FeedbackEmailTargetResolver.GMAIL_PACKAGE,
                "com.google.android.gm.ComposeActivityGmail",
            )
        val target =
            FeedbackEmailTargetResolver.findSendActivity(
                packageName = FeedbackEmailTargetResolver.GMAIL_PACKAGE,
                action = FeedbackEmailTargetResolver.ACTION_SEND,
                mimeCandidates = FeedbackEmailTargetResolver.sendMimeCandidates("image/jpeg"),
                mailtoActivities = listOf(gmailCompose),
            ) { _, _, mime -> if (mime == "image/jpeg") listOf(other, gmailCompose) else emptyList() }
        assertEquals(
            EmailComposeTarget(FeedbackEmailTargetResolver.GMAIL_PACKAGE, gmailCompose.activityName, "image/jpeg"),
            target,
        )
    }

    @Test
    fun resolveComposeTargetsProbesOnlyEmailPackagesInPriorityOrder() {
        val queried = mutableListOf<Triple<String, String, String>>()
        val sendIndex =
            mapOf(
                Triple(FeedbackEmailTargetResolver.GMAIL_PACKAGE, FeedbackEmailTargetResolver.ACTION_SEND, "image/jpeg") to listOf(gmailCompose),
                Triple("com.microsoft.office.outlook", FeedbackEmailTargetResolver.ACTION_SEND, "*/*") to listOf(outlookCompose),
            )
        val targets =
            FeedbackEmailTargetResolver.resolveComposeTargets(
                defaultMailto = oplusResolver,
                mailtoActivities = listOf(outlookCompose, gmailCompose, aospResolver),
                attachmentMime = "image/jpeg",
            ) { pkg, action, mime ->
                queried += Triple(pkg, action, mime)
                sendIndex[Triple(pkg, action, mime)].orEmpty()
            }

        assertEquals(
            listOf(
                EmailComposeTarget(FeedbackEmailTargetResolver.GMAIL_PACKAGE, gmailCompose.activityName, "image/jpeg"),
                EmailComposeTarget("com.microsoft.office.outlook", outlookCompose.activityName, "image/jpeg"),
            ),
            targets,
        )
        assertTrue(queried.none { it.first == "android" || it.first.startsWith("com.oplus") })
    }

    @Test
    fun multiAttachmentQueriesActionSendMultipleAndResolvesDistinctActivityClass() {
        val queried = mutableListOf<Triple<String, String, String>>()
        val targets =
            FeedbackEmailTargetResolver.resolveComposeTargets(
                defaultMailto = gmailCompose,
                mailtoActivities = listOf(gmailCompose),
                attachmentMimes = listOf("image/png", "text/plain"),
            ) { pkg, action, mime ->
                queried += Triple(pkg, action, mime)
                when {
                    pkg == FeedbackEmailTargetResolver.GMAIL_PACKAGE &&
                        action == FeedbackEmailTargetResolver.ACTION_SEND -> listOf(gmailCompose)
                    pkg == FeedbackEmailTargetResolver.GMAIL_PACKAGE &&
                        action == FeedbackEmailTargetResolver.ACTION_SEND_MULTIPLE &&
                        mime == "*/*" -> listOf(gmailMultiCompose)
                    else -> emptyList()
                }
            }
        assertEquals(
            listOf(
                EmailComposeTarget(
                    FeedbackEmailTargetResolver.GMAIL_PACKAGE,
                    gmailMultiCompose.activityName,
                    "*/*",
                    FeedbackEmailTargetResolver.ACTION_SEND_MULTIPLE,
                ),
            ),
            targets,
        )
        assertTrue(queried.all { it.second == FeedbackEmailTargetResolver.ACTION_SEND_MULTIPLE })

        val imgUri = "content://com.codescv.delta.fileprovider/feedback/feedback_image.png"
        val logUri = "content://com.codescv.delta.fileprovider/feedback/delta-android-diag-20261212-090000.txt"
        val spec =
            FeedbackEmailTargetResolver.buildAttachmentsSendSpec(
                recipient = "agent@example.com",
                subject = AgentFeedbackHelper.formatSubject("Crash on load", "2.3.2"),
                text = "body",
                target = targets.first(),
                attachmentUris = listOf(imgUri, logUri),
            )
        assertEquals(FeedbackEmailTargetResolver.ACTION_SEND_MULTIPLE, spec.action)
        assertEquals(FeedbackEmailTargetResolver.GMAIL_PACKAGE, spec.packageName)
        assertEquals(gmailMultiCompose.activityName, spec.className)
        assertEquals("*/*", spec.mimeType)
        assertEquals(listOf("agent@example.com"), spec.recipients)
        assertEquals("delta-android: [v2.3.2] Crash on load", spec.subject)
        assertEquals("body", spec.text)
        assertEquals(listOf(imgUri, logUri), spec.streamUris)
        assertEquals(FeedbackEmailTargetResolver.MULTI_CLIP_LABEL, spec.clipLabel)
        assertTrue(spec.grantReadUriPermission)
        assertFalse(spec.hasSelector)
    }

    @Test
    fun packageLackingSendMultipleFallsThroughToNextEmailClientAndChooserFallback() {
        val mailto = listOf(outlookCompose, gmailCompose, qqMailCompose)
        val targets =
            FeedbackEmailTargetResolver.resolveComposeTargets(
                defaultMailto = outlookCompose,
                mailtoActivities = mailto,
                attachmentMimes = listOf("image/png", "text/plain"),
            ) { pkg, action, mime ->
                when {
                    pkg == outlookCompose.packageName && action == FeedbackEmailTargetResolver.ACTION_SEND -> listOf(outlookCompose)
                    pkg == gmailCompose.packageName && action == FeedbackEmailTargetResolver.ACTION_SEND_MULTIPLE && mime == "*/*" -> listOf(gmailCompose)
                    else -> emptyList()
                }
            }
        assertEquals(listOf(gmailCompose.packageName), targets.map { it.packageName })

        // No package supports ACTION_SEND_MULTIPLE -> empty list triggers Intent.createChooser fallback.
        val none =
            FeedbackEmailTargetResolver.resolveComposeTargets(
                defaultMailto = outlookCompose,
                mailtoActivities = mailto,
                attachmentMimes = listOf("image/png", "text/plain"),
            ) { pkg, action, _ ->
                if (action == FeedbackEmailTargetResolver.ACTION_SEND) {
                    mailto.filter { it.packageName == pkg }
                } else {
                    emptyList()
                }
            }
        assertTrue(none.isEmpty())
    }

    @Test
    fun rfc822OnlyComposerKeepsRfc822TypeAndResolverHitsAreIgnored() {
        val pkg = "com.example.mail"
        val target =
            FeedbackEmailTargetResolver.findSendActivity(
                packageName = pkg,
                action = FeedbackEmailTargetResolver.ACTION_SEND,
                mimeCandidates = FeedbackEmailTargetResolver.sendMimeCandidates("image/png"),
                mailtoActivities = emptyList(),
            ) { p, _, mime ->
                when (mime) {
                    "image/png" -> listOf(ResolvedEmailActivity(p, "com.example.mail.ResolverActivity"))
                    "message/rfc822" ->
                        listOf(
                            ResolvedEmailActivity("other.pkg", "other.Compose"),
                            ResolvedEmailActivity(p, "com.example.mail.Compose"),
                        )
                    else -> emptyList()
                }
            }
        assertEquals(EmailComposeTarget(pkg, "com.example.mail.Compose", "message/rfc822"), target)
    }

    @Test
    fun uninstalledGmailWithoutSendActivityIsDropped() {
        val targets =
            FeedbackEmailTargetResolver.resolveComposeTargets(
                defaultMailto = null,
                mailtoActivities = listOf(qqMailCompose),
                attachmentMime = "image/jpeg",
            ) { pkg, _, _ -> if (pkg == qqMailCompose.packageName) listOf(qqMailCompose) else emptyList() }
        assertEquals(listOf(qqMailCompose.packageName), targets.map { it.packageName })
        assertTrue(
            FeedbackEmailTargetResolver.resolveComposeTargets(null, emptyList(), "image/jpeg") { _, _, _ -> emptyList() }
                .isEmpty(),
        )
    }

    @Test
    fun attachmentSendSpecIsExplicitActionSendWithExtrasGrantFlagAndNoSelector() {
        val uri = "content://com.codescv.delta.fileprovider/feedback/feedback_image.png"
        val subject = AgentFeedbackHelper.formatSubject(summary = "Crash on load", versionName = "2.3.2")
        val spec =
            FeedbackEmailTargetResolver.buildAttachmentSendSpec(
                recipient = "agent@example.com",
                subject = subject,
                text = "body",
                target =
                    EmailComposeTarget(
                        FeedbackEmailTargetResolver.GMAIL_PACKAGE,
                        gmailCompose.activityName,
                        "image/png",
                    ),
                attachmentUri = uri,
            )
        assertEquals("android.intent.action.SEND", spec.action)
        assertEquals("com.google.android.gm", spec.packageName)
        assertEquals("com.google.android.gm.ComposeActivityGmailExternal", spec.className)
        assertEquals("image/png", spec.mimeType)
        assertEquals(listOf("agent@example.com"), spec.recipients)
        assertEquals("delta-android: [v2.3.2] Crash on load", spec.subject)
        assertEquals("body", spec.text)
        assertEquals(uri, spec.streamUri)
        assertEquals(FeedbackEmailTargetResolver.CLIP_LABEL, spec.clipLabel)
        assertTrue(spec.grantReadUriPermission)
        assertFalse(spec.hasSelector)
    }

    @Test
    fun blankActivityNameFallsBackToPackageScopedIntentAndBlankMimeToWildcard() {
        val spec =
            FeedbackEmailTargetResolver.buildAttachmentSendSpec(
                recipient = "agent@example.com",
                subject = "s",
                text = "t",
                target = EmailComposeTarget("com.example.mail", "", ""),
                attachmentUri = "content://x/y",
            )
        assertEquals("com.example.mail", spec.packageName)
        assertNull(spec.className)
        assertEquals("*/*", spec.mimeType)
        assertFalse(spec.hasSelector)
    }
}
