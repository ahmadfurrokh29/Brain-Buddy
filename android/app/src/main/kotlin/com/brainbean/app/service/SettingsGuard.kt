package com.brainbean.app.service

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

    /** Uninstall prompts and permission pages: Brain Bean's name anywhere on them is enough. */
    private val NAME_ANYWHERE = setOf(
        "com.android.packageinstaller", "com.google.android.packageinstaller", "com.samsung.android.packageinstaller",
        "com.miui.packageinstaller", "com.android.permissioncontroller", "com.google.android.permissioncontroller",
    )

    /** Buttons that only an app's own info page has. */
    private val APP_INFO_BUTTONS = setOf(
        "force stop", "uninstall", "clear data", "clear storage", "clear all data", "disable", "uninstall updates",
    )

    private const val MAX_NODES = 600
    private const val TITLE_TEXTS = 4

    private class Seen {
        var nodes = 0
        var texts = 0
        var nameNearTop = false
        var nameAnywhere = false
        var appInfoButton = false
        var uninstall = false
        var switches = 0
    }

    /** True when the screen [root] (from app [pkg]) is one of Brain Bean's protected pages. */
    fun isProtected(root: AccessibilityNodeInfo, pkg: String, appName: String): Boolean {
        val seen = Seen()
        look(root, appName, seen)
        return when {
            pkg in NAME_ANYWHERE -> seen.nameAnywhere
            pkg == "com.android.vending" -> seen.nameAnywhere && seen.uninstall
            // Its own page: the name as its title (among the first texts on screen), with app-info buttons or a
            // few switches (the accessibility switch, "Display over other apps"…). A list of apps isn't.
            else -> seen.nameNearTop && (seen.appInfoButton || seen.switches in 1..6)
        }
    }

    private fun look(node: AccessibilityNodeInfo, appName: String, seen: Seen) {
        if (++seen.nodes > MAX_NODES) return
        val shown = node.text?.toString()?.trim()
        val text = shown?.takeIf { it.isNotEmpty() } ?: node.contentDescription?.toString()?.trim()
        if (!shown.isNullOrEmpty()) seen.texts++
        if (!text.isNullOrEmpty()) {
            val lower = text.lowercase()
            if (text.equals(appName, ignoreCase = true)) {
                seen.nameAnywhere = true
                // A page's title comes first ("App info", then the app's name): in a list it's further down.
                if (seen.texts <= TITLE_TEXTS) seen.nameNearTop = true
            }
            if (lower in APP_INFO_BUTTONS) seen.appInfoButton = true
            if (lower == "uninstall") seen.uninstall = true
        }
        if (node.className?.toString()?.contains("Switch") == true) seen.switches++
        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            look(child, appName, seen)
        }
    }
}
