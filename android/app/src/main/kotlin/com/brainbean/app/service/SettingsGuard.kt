package com.brainbean.app.service

import android.os.SystemClock
import android.view.accessibility.AccessibilityNodeInfo

/**
 * On a phone a parent manages: spots Brain Bean's own pages in Settings, the uninstall prompt and the Play
 * Store, where the child could stop the counter (Force stop, Uninstall, Clear data, its accessibility switch,
 * its permissions). Only these apps are watched, and only on a managed phone.
 */
object SettingsGuard {
    /** Settings, permission and uninstall screens, across phone makers, plus the Play Store. */
    val PACKAGES = setOf(
        "com.android.settings", "com.samsung.accessibility", "com.google.android.settings.intelligence",
        "com.android.packageinstaller", "com.google.android.packageinstaller", "com.samsung.android.packageinstaller",
        "com.miui.packageinstaller", "com.android.permissioncontroller", "com.google.android.permissioncontroller",
        "com.android.vending", "com.miui.securitycenter", "com.coloros.safecenter", "com.oplus.safecenter",
        "com.coloros.securitypermission", "com.iqoo.secure", "com.vivo.permissionmanager", "com.huawei.systemmanager",
        "com.hihonor.systemmanager", "com.oneplus.security", "com.transsion.phonemaster",
    )

    /** Uninstall prompts: Brain Bean's name anywhere on them is enough. */
    private val INSTALLERS = setOf(
        "com.android.packageinstaller", "com.google.android.packageinstaller", "com.samsung.android.packageinstaller",
        "com.miui.packageinstaller",
    )

    /** Permission pages: the same. */
    private val PERMISSIONS = setOf("com.android.permissioncontroller", "com.google.android.permissioncontroller")

    /** Buttons that only an app's own info page has. */
    private val APP_INFO_BUTTONS = setOf(
        "force stop", "uninstall", "clear data", "clear storage", "clear all data", "disable", "uninstall updates",
    )

    private const val MAX_NODES = 600
    private const val PASS_MS = 60_000L

    private var passKind: String? = null
    private var passUntil = 0L

    /**
     * Brain Bean itself is sending the child to one of its pages to turn something on that it needs (its
     * notifications, background activity): that page ([kind]) isn't covered for the next minute.
     */
    fun allowOnce(kind: String) {
        passKind = kind
        passUntil = SystemClock.uptimeMillis() + PASS_MS
    }

    fun isAllowed(kind: String) = kind == passKind && SystemClock.uptimeMillis() < passUntil
    private const val TITLE_TEXTS = 4

    private class Seen {
        var nodes = 0
        var texts = 0
        var nameNearTop = false
        var nameAnywhere = false
        /** The counter's own name ("Brain Bean reel counter"), which titles its accessibility page. */
        var serviceName = false
        var appInfoButton = false
        var uninstall = false
        /** "Uninstall" anywhere in a text: the uninstall prompt asks it, the update prompt doesn't. */
        var uninstallWord = false
        var switches = 0
    }

    /**
     * Which of Brain Bean's protected pages the screen [root] (from app [pkg]) is, or null: "uninstall",
     * "permissions", "store", "appInfo" or "accessibility". [names] are Brain Bean's name and the counter's.
     */
    fun protectedPage(root: AccessibilityNodeInfo, pkg: String, names: Names): String? {
        val seen = Seen()
        look(root, names, seen)
        return when {
            // Installing an update shows the same prompt with Brain Bean's name: only uninstalling is stopped.
            pkg in INSTALLERS -> "uninstall".takeIf { seen.nameAnywhere && seen.uninstallWord }
            pkg in PERMISSIONS -> "permissions".takeIf { seen.nameAnywhere }
            pkg == "com.android.vending" -> "store".takeIf { seen.nameAnywhere && seen.uninstall }
            // Its own page: the name as its title (among the first texts on screen), with app-info buttons or a
            // few switches (the accessibility switch, "Display over other apps"…). A list of apps isn't.
            !seen.nameNearTop -> null
            seen.appInfoButton -> "appInfo"
            seen.switches in 1..6 -> if (seen.serviceName) "accessibility" else "permissions"
            else -> null
        }
    }

    /** Brain Bean's name and its counter's name, as they're shown on screen. */
    class Names(val app: String, val service: String)

    private fun look(node: AccessibilityNodeInfo, names: Names, seen: Seen) {
        if (++seen.nodes > MAX_NODES) return
        val shown = node.text?.toString()?.trim()
        val text = shown?.takeIf { it.isNotEmpty() } ?: node.contentDescription?.toString()?.trim()
        if (!shown.isNullOrEmpty()) seen.texts++
        if (!text.isNullOrEmpty()) {
            val lower = text.lowercase()
            val isService = text.equals(names.service, ignoreCase = true)
            if (isService || text.equals(names.app, ignoreCase = true)) {
                seen.nameAnywhere = true
                if (isService) seen.serviceName = true
                // A page's title comes first ("App info", then the app's name): in a list it's further down.
                if (seen.texts <= TITLE_TEXTS) seen.nameNearTop = true
            }
            if (lower in APP_INFO_BUTTONS) seen.appInfoButton = true
            if (lower == "uninstall") seen.uninstall = true
            if ("uninstall" in lower) seen.uninstallWord = true
        }
        if (node.className?.toString()?.contains("Switch") == true) seen.switches++
        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            look(child, names, seen)
        }
    }
}
