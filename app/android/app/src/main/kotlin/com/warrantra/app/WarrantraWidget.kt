package com.warrantra.app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.util.Calendar
import java.util.TimeZone

/**
 * Home-screen widget: the next deadlines. The app hands over a snapshot (already
 * in the person's language) whenever its list loads; the days left are counted
 * here from each due date, so the widget stays right without opening the app.
 */
class WarrantraWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        render(context, manager, ids)
    }

    companion object {
        private const val PREFS = "warrantra_widget"
        private const val KEY = "snapshot"
        const val EXTRA_ROUTE = "warrantra_widget_route"
        private val ROWS = listOf(
            intArrayOf(R.id.row_1, R.id.kind_1, R.id.name_1, R.id.due_1),
            intArrayOf(R.id.row_2, R.id.kind_2, R.id.name_2, R.id.due_2),
            intArrayOf(R.id.row_3, R.id.kind_3, R.id.name_3, R.id.due_3),
        )

        /** Called by the app (warrantra/widget "update"). An empty string means signed out. */
        fun save(context: Context, json: String) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, json).apply()
            refresh(context)
        }

        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, WarrantraWidget::class.java))
            if (ids.isNotEmpty()) render(context, manager, ids)
        }

        /** Whole days from today to an ISO date (yyyy-MM-dd), in the phone's time zone. */
        fun daysUntil(isoDate: String, now: Calendar = Calendar.getInstance()): Int? {
            val p = isoDate.take(10).split("-")
            if (p.size != 3) return null
            val y = p[0].toIntOrNull() ?: return null
            val m = p[1].toIntOrNull() ?: return null
            val d = p[2].toIntOrNull() ?: return null
            val utc = TimeZone.getTimeZone("UTC")
            val due = Calendar.getInstance(utc).apply { clear(); set(y, m - 1, d) }
            val today = Calendar.getInstance(utc).apply { clear(); set(now.get(Calendar.YEAR), now.get(Calendar.MONTH), now.get(Calendar.DAY_OF_MONTH)) }
            return ((due.timeInMillis - today.timeInMillis) / 86_400_000L).toInt()
        }

        private fun open(context: Context, route: String?, code: Int): PendingIntent {
            val intent = Intent(context, MainActivity::class.java)
                .setAction(Intent.ACTION_VIEW)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            if (route != null) intent.putExtra(EXTRA_ROUTE, route)
            return PendingIntent.getActivity(context, code, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }

        private fun render(context: Context, manager: AppWidgetManager, ids: IntArray) {
            val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)
            val snap = try { if (raw.isNullOrEmpty()) null else JSONObject(raw) } catch (_: Exception) { null }
            val views = RemoteViews(context.packageName, R.layout.widget_next)
            views.setOnClickPendingIntent(R.id.widget_root, open(context, "/home", 0))
            views.setOnClickPendingIntent(R.id.header, open(context, "/home", 0))
            val labels = snap?.optJSONObject("labels")
            if (labels != null) views.setTextViewText(R.id.title, labels.optString("title", context.getString(R.string.widget_title)))

            val items = snap?.optJSONArray("items")
            var shown = 0
            if (items != null) {
                for (i in 0 until items.length()) {
                    if (shown == ROWS.size) break
                    val it = items.optJSONObject(i) ?: continue
                    val due = it.optString("due", "")
                    val days = if (due.isEmpty()) null else daysUntil(due)
                    // Gone by now (the app hasn't been opened since): skip, unless
                    // it's overdue on the app's own list.
                    if (days != null && days < 0 && !it.optBoolean("overdue_ok", false)) continue
                    val (row, kind, name, dueView) = ROWS[shown].let { r -> listOf(r[0], r[1], r[2], r[3]) }
                    val urgent = it.optBoolean("recall") || (days != null && days <= 2)
                    views.setViewVisibility(row, View.VISIBLE)
                    views.setTextViewText(kind, it.optString("kind"))
                    views.setTextColor(kind, context.getColor(if (it.optBoolean("recall")) R.color.widget_danger else R.color.widget_muted))
                    views.setTextViewText(name, it.optString("name"))
                    val dueText = when {
                        days == null -> labels?.optString("check") ?: ""
                        days < 0 -> labels?.optString("overdue") ?: ""
                        days == 0 -> labels?.optString("today") ?: ""
                        days == 1 -> labels?.optString("tomorrow") ?: ""
                        else -> (labels?.optString("in_days") ?: "{0}").replace("{0}", days.toString())
                    }
                    views.setTextViewText(dueView, dueText)
                    views.setViewVisibility(dueView, if (dueText.isEmpty()) View.GONE else View.VISIBLE)
                    views.setInt(dueView, "setBackgroundResource", if (urgent) R.drawable.widget_pill_urgent else R.drawable.widget_pill)
                    views.setTextColor(dueView, context.getColor(if (urgent) R.color.widget_danger else R.color.widget_accent))
                    views.setOnClickPendingIntent(row, open(context, it.optString("route", "/home"), 100 + shown))
                    shown++
                }
            }
            for (k in shown until ROWS.size) views.setViewVisibility(ROWS[k][0], View.GONE)
            val empty = when {
                snap == null -> context.getString(R.string.widget_signed_out)
                shown == 0 -> labels?.optString("empty") ?: ""
                else -> null
            }
            views.setViewVisibility(R.id.empty, if (empty == null) View.GONE else View.VISIBLE)
            if (empty != null) views.setTextViewText(R.id.empty, empty)
            manager.updateAppWidget(ids, views)
        }
    }
}
