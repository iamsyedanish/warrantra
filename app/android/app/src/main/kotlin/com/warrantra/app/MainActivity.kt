package com.warrantra.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The server sends reminders and household activity on these channels (android.notification.channel_id).
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                "deadlines",
                "Deadlines and reminders",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "Return windows, registrations, coverage endings and follow-ups"
            }
            val household = NotificationChannel(
                "household",
                "Household activity",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "When someone joins or leaves, or shared items change"
            }
            val receipts = NotificationChannel(
                "receipts",
                "Receipts and drafts",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "When a forwarded receipt arrives, or couldn't be saved"
            }
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
            manager.createNotificationChannel(household)
            manager.createNotificationChannel(receipts)
        }
    }
}
