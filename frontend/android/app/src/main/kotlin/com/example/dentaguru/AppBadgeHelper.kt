package com.example.dentaguru

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationManagerCompat

/**
 * Native Android launcher icon badge helper for GS Health.
 *
 * Uses standard Android 8+ notification channel badges (`setShowBadge(true)`)
 * combined with safe, best-effort OEM launcher badge updates (Samsung One UI,
 * Huawei/Honor, Oppo/Realme/OnePlus, Vivo, Sony, Xiaomi MIUI/HyperOS).
 *
 * Never creates duplicate notifications and gracefully falls back on launchers
 * that only support notification dots (e.g. Pixel Launcher / stock AOSP).
 */
object AppBadgeHelper {
    private const val PREFS_NAME = "gs_health_app_badge_prefs"
    private const val KEY_LAST_COUNT = "last_badge_count"
    private const val CHANNEL_ID = "dentaguru_high_importance"
    private const val CHANNEL_NAME = "GS HEALTH Notifications"
    private const val CHANNEL_DESCRIPTION = "Appointment alerts and GS HEALTH updates"

    fun ensureNotificationChannelBadgeEnabled(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            val existing = nm.getNotificationChannel(CHANNEL_ID)
            if (existing == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    CHANNEL_NAME,
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = CHANNEL_DESCRIPTION
                    setShowBadge(true)
                }
                nm.createNotificationChannel(channel)
            } else if (!existing.canShowBadge()) {
                existing.setShowBadge(true)
                nm.createNotificationChannel(existing)
            }
        } catch (_: Throwable) {
            // Non-fatal: continue gracefully
        }
    }

    fun applyBadgeCount(context: Context, rawCount: Int): Map<String, Any> {
        val count = if (rawCount < 0) 0 else rawCount
        ensureNotificationChannelBadgeEnabled(context)

        val packageName = context.packageName
        val launcherClassName = resolveLauncherClassName(context)
        val homeLauncherPackage = resolveHomeLauncherPackage(context)

        // Persist last applied count natively for quick status inspection
        try {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putInt(KEY_LAST_COUNT, count)
                .apply()
        } catch (_: Throwable) {}

        // On Android 8+, active notifications drive launcher dots/badges.
        // Clearing active notifications when count == 0 ensures the dot/badge disappears immediately.
        if (count == 0) {
            try {
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                nm?.cancelAll()
            } catch (_: Throwable) {}
        }

        val updatedLaunchers = mutableListOf<String>()

        if (!launcherClassName.isNullOrBlank()) {
            if (trySamsungAndGenericBadge(context, packageName, launcherClassName, count)) {
                updatedLaunchers.add("samsung_generic")
            }
            if (tryHuaweiBadge(context, packageName, launcherClassName, count)) {
                updatedLaunchers.add("huawei")
            }
            if (tryOppoColorOsBadge(context, packageName, launcherClassName, count)) {
                updatedLaunchers.add("oppo_coloros")
            }
            if (tryVivoBadge(context, packageName, launcherClassName, count)) {
                updatedLaunchers.add("vivo")
            }
            if (trySonyBadge(context, packageName, launcherClassName, count)) {
                updatedLaunchers.add("sony")
            }
            if (tryXiaomiBadge(context, packageName, launcherClassName, count)) {
                updatedLaunchers.add("xiaomi")
            }
        }

        return mapOf(
            "applied" to true,
            "count" to count,
            "homeLauncher" to (homeLauncherPackage ?: "unknown"),
            "channelShowBadge" to isChannelBadgeEnabled(context),
            "notificationsEnabled" to areNotificationsEnabled(context),
            "oemChannels" to updatedLaunchers
        )
    }

    fun clearBadge(context: Context): Map<String, Any> {
        return applyBadgeCount(context, 0)
    }

    fun getBadgeStatus(context: Context): Map<String, Any> {
        val lastCount = try {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getInt(KEY_LAST_COUNT, 0)
        } catch (_: Throwable) {
            0
        }
        return mapOf(
            "lastCount" to lastCount,
            "notificationsEnabled" to areNotificationsEnabled(context),
            "channelShowBadge" to isChannelBadgeEnabled(context),
            "homeLauncher" to (resolveHomeLauncherPackage(context) ?: "unknown"),
            "sdkInt" to Build.VERSION.SDK_INT
        )
    }

    private fun areNotificationsEnabled(context: Context): Boolean {
        return try {
            NotificationManagerCompat.from(context).areNotificationsEnabled()
        } catch (_: Throwable) {
            true
        }
    }

    private fun isChannelBadgeEnabled(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        return try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            val channel = nm?.getNotificationChannel(CHANNEL_ID)
            channel?.canShowBadge() ?: true
        } catch (_: Throwable) {
            true
        }
    }

    private fun resolveLauncherClassName(context: Context): String? {
        return try {
            val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
            launchIntent?.component?.className
        } catch (_: Throwable) {
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun resolveHomeLauncherPackage(context: Context): String? {
        return try {
            val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
            val resolveInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.packageManager.resolveActivity(
                    intent,
                    PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong())
                )
            } else {
                context.packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
            }
            resolveInfo?.activityInfo?.packageName
        } catch (_: Throwable) {
            null
        }
    }

    private fun trySamsungAndGenericBadge(
        context: Context,
        packageName: String,
        className: String,
        count: Int
    ): Boolean {
        return try {
            val intent = Intent("android.intent.action.BADGE_COUNT_UPDATE").apply {
                putExtra("badge_count", count)
                putExtra("badge_count_package_name", packageName)
                putExtra("badge_count_class_name", className)
            }
            context.sendBroadcast(intent)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun tryHuaweiBadge(
        context: Context,
        packageName: String,
        className: String,
        count: Int
    ): Boolean {
        val manufacturer = Build.MANUFACTURER.lowercase()
        if (!manufacturer.contains("huawei") && !manufacturer.contains("honor")) return false
        return try {
            val bundle = Bundle().apply {
                putString("package", packageName)
                putString("class", className)
                putInt("badgenumber", count)
            }
            context.contentResolver.call(
                Uri.parse("content://com.huawei.android.launcher.settings/badge/"),
                "change_badge",
                null,
                bundle
            )
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun tryOppoColorOsBadge(
        context: Context,
        packageName: String,
        className: String,
        count: Int
    ): Boolean {
        val manufacturer = Build.MANUFACTURER.lowercase()
        if (!manufacturer.contains("oppo") &&
            !manufacturer.contains("realme") &&
            !manufacturer.contains("oneplus") &&
            !manufacturer.contains("oplus")
        ) {
            return false
        }
        return try {
            val extras = Bundle().apply {
                putInt("app_badge_count", count)
                putString("app_badge_packageName", packageName)
                putString("app_badge_className", className)
            }
            context.contentResolver.call(
                Uri.parse("content://com.android.badge/badge"),
                "setAppBadgeCount",
                null,
                extras
            )
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun tryVivoBadge(
        context: Context,
        packageName: String,
        className: String,
        count: Int
    ): Boolean {
        val manufacturer = Build.MANUFACTURER.lowercase()
        if (!manufacturer.contains("vivo") && !manufacturer.contains("iqoo")) return false
        return try {
            val intent = Intent("launcher.action.CHANGE_APPLICATION_NOTIFICATION_NUM").apply {
                putExtra("packageName", packageName)
                putExtra("className", className)
                putExtra("notificationNum", count)
            }
            context.sendBroadcast(intent)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun trySonyBadge(
        context: Context,
        packageName: String,
        className: String,
        count: Int
    ): Boolean {
        val manufacturer = Build.MANUFACTURER.lowercase()
        if (!manufacturer.contains("sony")) return false
        return try {
            val intent = Intent("com.sonyericsson.home.action.UPDATE_BADGE").apply {
                putExtra("com.sonyericsson.home.intent.extra.badge.PACKAGE_NAME", packageName)
                putExtra("com.sonyericsson.home.intent.extra.badge.ACTIVITY_NAME", className)
                putExtra("com.sonyericsson.home.intent.extra.badge.MESSAGE", count.toString())
                putExtra("com.sonyericsson.home.intent.extra.badge.SHOW_MESSAGE", count > 0)
            }
            context.sendBroadcast(intent)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun tryXiaomiBadge(
        context: Context,
        packageName: String,
        className: String,
        count: Int
    ): Boolean {
        val manufacturer = Build.MANUFACTURER.lowercase()
        if (!manufacturer.contains("xiaomi") &&
            !manufacturer.contains("redmi") &&
            !manufacturer.contains("poco")
        ) {
            return false
        }
        return try {
            val intent = Intent("android.intent.action.APPLICATION_MESSAGE_UPDATE").apply {
                putExtra(
                    "android.intent.extra.update_application_component_name",
                    ComponentName(packageName, className).flattenToShortString()
                )
                putExtra(
                    "android.intent.extra.update_application_message_text",
                    if (count > 0) count.toString() else ""
                )
            }
            context.sendBroadcast(intent)
            true
        } catch (_: Throwable) {
            false
        }
    }
}
