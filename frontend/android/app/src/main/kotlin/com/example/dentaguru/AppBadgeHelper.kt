package com.example.dentaguru

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationCompat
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
    private const val BADGE_SYNC_CHANNEL_ID = "dentaguru_badge_sync"
    private const val BADGE_SYNC_CHANNEL_NAME = "GS HEALTH Unread Badge"
    private const val BADGE_SYNC_CHANNEL_DESCRIPTION = "Silent summary used to keep the app icon unread count accurate"
    private const val BADGE_SYNC_NOTIFICATION_ID = 900421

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

            val badgeChannel = nm.getNotificationChannel(BADGE_SYNC_CHANNEL_ID)
            if (badgeChannel == null) {
                val silentChannel = NotificationChannel(
                    BADGE_SYNC_CHANNEL_ID,
                    BADGE_SYNC_CHANNEL_NAME,
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = BADGE_SYNC_CHANNEL_DESCRIPTION
                    setShowBadge(true)
                    setSound(null, null)
                    enableVibration(false)
                    enableLights(false)
                }
                nm.createNotificationChannel(silentChannel)
            } else if (!badgeChannel.canShowBadge()) {
                badgeChannel.setShowBadge(true)
                nm.createNotificationChannel(badgeChannel)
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

        // On Android 8+ (including ColorOS 12/13/14+), launchers compute numeric app icon badges
        // from active notifications on badge-enabled channels (`Notification.number`).
        // - When count == 0: cancel all notifications so the badge clears immediately.
        // - When count > 0: if no other active notifications exist in the tray (e.g. after login
        //   or app restart), post/update a single silent badge-sync notification carrying
        //   `setNumber(count)`. If real FCM/local notifications are already in the tray, cancel
        //   the silent summary so we never create duplicate notifications or double-count.
        val badgeSyncPosted = syncAndroidTrayBadgeNotification(context, count)

        val updatedLaunchers = mutableListOf<String>()

        if (!launcherClassName.isNullOrBlank()) {
            if (trySamsungAndGenericBadge(context, packageName, launcherClassName, count)) {
                updatedLaunchers.add("samsung_generic")
            }
            if (tryHuaweiBadge(context, packageName, launcherClassName, count)) {
                updatedLaunchers.add("huawei")
            }
            if (tryOppoColorOsBadge(context, packageName, launcherClassName, homeLauncherPackage, count)) {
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
            "packageName" to packageName,
            "launcherClassName" to (launcherClassName ?: ""),
            "homeLauncher" to (homeLauncherPackage ?: "unknown"),
            "channelShowBadge" to isChannelBadgeEnabled(context),
            "notificationsEnabled" to areNotificationsEnabled(context),
            "badgeSyncNotificationPosted" to badgeSyncPosted,
            "activeNotificationCount" to getActiveNotificationCount(context),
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
            "packageName" to context.packageName,
            "launcherClassName" to (resolveLauncherClassName(context) ?: ""),
            "notificationsEnabled" to areNotificationsEnabled(context),
            "channelShowBadge" to isChannelBadgeEnabled(context),
            "activeNotificationCount" to getActiveNotificationCount(context),
            "homeLauncher" to (resolveHomeLauncherPackage(context) ?: "unknown"),
            "sdkInt" to Build.VERSION.SDK_INT
        )
    }

    private fun getActiveNotificationCount(context: Context): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return 0
        return try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.activeNotifications?.size ?: 0
        } catch (_: Throwable) {
            0
        }
    }

    private fun syncAndroidTrayBadgeNotification(context: Context, count: Int): Boolean {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return false
        if (count <= 0) {
            try {
                nm.cancel(BADGE_SYNC_NOTIFICATION_ID)
                nm.cancelAll()
            } catch (_: Throwable) {}
            return false
        }

        if (!areNotificationsEnabled(context)) {
            return false
        }

        val otherActiveNotifications = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                nm.activeNotifications.count { it.id != BADGE_SYNC_NOTIFICATION_ID }
            } catch (_: Throwable) {
                0
            }
        } else {
            0
        }

        // If real FCM/local notifications in the tray already match the exact unread count,
        // avoid posting a duplicate summary notification that could double-count.
        // If the tray has stale notifications after in-app reads (otherActiveNotifications != count),
        // clear stale tray items and post a single silent summary with setNumber(count) so
        // stock Android launchers decrement cleanly (e.g. 3 -> 2 -> 1 -> 0).
        if (otherActiveNotifications == count) {
            try {
                nm.cancel(BADGE_SYNC_NOTIFICATION_ID)
            } catch (_: Throwable) {}
            return false
        }
        if (otherActiveNotifications > 0) {
            try {
                nm.cancelAll()
            } catch (_: Throwable) {}
        }

        return try {
            val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
                ?: Intent(context, MainActivity::class.java)
            launchIntent.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            launchIntent.putExtra("gs_health_open_notifications", true)
            launchIntent.putExtra("notification_type", "open_notifications")
            val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            val pendingIntent = PendingIntent.getActivity(context, 0, launchIntent, pendingFlags)
            val summaryText = if (count == 1) {
                "You have 1 unread notification"
            } else {
                "You have $count unread notifications"
            }

            val notification = NotificationCompat.Builder(context, BADGE_SYNC_CHANNEL_ID)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("GS HEALTH")
                .setContentText(summaryText)
                .setNumber(count)
                .setBadgeIconType(NotificationCompat.BADGE_ICON_SMALL)
                .setSilent(true)
                .setOnlyAlertOnce(true)
                .setAutoCancel(false)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setCategory(NotificationCompat.CATEGORY_STATUS)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setContentIntent(pendingIntent)
                .build()

            nm.notify(BADGE_SYNC_NOTIFICATION_ID, notification)
            true
        } catch (_: Throwable) {
            false
        }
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
            launchIntent?.component?.className ?: "${context.packageName}.MainActivity"
        } catch (_: Throwable) {
            "${context.packageName}.MainActivity"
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
        homeLauncherPackage: String?,
        count: Int
    ): Boolean {
        val manufacturer = Build.MANUFACTURER.lowercase()
        val brand = Build.BRAND.lowercase()
        val launcher = (homeLauncherPackage ?: "").lowercase()
        val isColorOsFamily = manufacturer.contains("oppo") ||
            manufacturer.contains("realme") ||
            manufacturer.contains("oneplus") ||
            manufacturer.contains("oplus") ||
            brand.contains("oppo") ||
            brand.contains("realme") ||
            brand.contains("oneplus") ||
            brand.contains("oplus") ||
            launcher.contains("oppo") ||
            launcher.contains("oplus") ||
            launcher.contains("coloros") ||
            launcher == "com.android.launcher"
        if (!isColorOsFamily) {
            return false
        }

        var providerSucceeded = false
        try {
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
            providerSucceeded = true
        } catch (_: Throwable) {
            providerSucceeded = false
        }

        // Legacy ColorOS broadcast fallback (uses OPPO's historical "pakeageName" extra key)
        var broadcastSucceeded = false
        try {
            val intent = Intent("com.oppo.unsettledevent").apply {
                putExtra("pakeageName", packageName)
                putExtra("number", count)
                putExtra("upgradeNumber", count)
                putExtra("number_type", 1)
            }
            context.sendBroadcast(intent)
            broadcastSucceeded = true
        } catch (_: Throwable) {
            broadcastSucceeded = false
        }

        return providerSucceeded || broadcastSucceeded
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
