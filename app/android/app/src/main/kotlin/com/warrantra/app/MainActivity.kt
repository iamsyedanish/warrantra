package com.warrantra.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var share: ShareReceiver? = null
    // Brought back after Android closed the app: the share it was opened
    // with has been handled already.
    private var restored = false
    private var widget: MethodChannel? = null
    // A widget row that opened the app, until the app asks for it.
    private var widgetRoute: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        share = ShareReceiver(applicationContext, MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "warrantra/share")).also { if (!restored) it.handle(intent) }
        // The home-screen widget: the app sends the next deadlines; a tapped
        // row opens its screen.
        if (!restored) widgetRoute = intent?.getStringExtra(WarrantraWidget.EXTRA_ROUTE)
        widget = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "warrantra/widget").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "update" -> { WarrantraWidget.save(applicationContext, call.argument<String>("json") ?: ""); result.success(null) }
                    "takeLaunchRoute" -> { result.success(widgetRoute); widgetRoute = null }
                    else -> result.notImplemented()
                }
            }
        }
        // Android shows nothing for a push that arrives while the app is open.
        // The app uses this to show one in the notification bar anyway (the test).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "warrantra/notifications").setMethodCallHandler { call, result ->
            if (call.method == "show") {
                show(call.argument<String>("title") ?: "", call.argument<String>("body") ?: "", call.argument<String>("channel") ?: "deadlines")
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }

    // A share while Warrantra is already open (launchMode singleTask).
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (share?.handle(intent) == true) setIntent(intent)
        intent.getStringExtra(WarrantraWidget.EXTRA_ROUTE)?.let { widget?.invokeMethod("open", it) }
    }

    private fun show(title: String, body: String, channel: String) {
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, channel) else @Suppress("DEPRECATION") Notification.Builder(this)
        val n = builder
            .setSmallIcon(R.drawable.ic_stat_warrantra)
            .setColor(getColor(R.color.notification_accent))
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        getSystemService(NotificationManager::class.java).notify((System.currentTimeMillis() % Int.MAX_VALUE).toInt(), n)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        restored = savedInstanceState != null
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
