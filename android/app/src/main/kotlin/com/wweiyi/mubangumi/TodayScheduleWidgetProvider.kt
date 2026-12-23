package com.wweiyi.mubangumi

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONObject
import java.util.Calendar

/**
 * Medium home-screen widget: today's local schedule titles + RSS unread badge.
 * Data is written from Flutter via home_widget SharedPreferences (`schedule_by_day_v1`).
 */
class TodayScheduleWidgetProvider : HomeWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val snapshot = widgetData.getString("schedule_by_day_v1", null)?.let {
            runCatching { JSONObject(it) }.getOrNull()
        }
        val now = Calendar.getInstance()
        val season = "${now.get(Calendar.YEAR)}-Q${now.get(Calendar.MONTH) / 3}"
        val day = (now.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1
        val schedule = snapshot
            ?.optJSONObject("seasons")
            ?.optJSONObject(season)
            ?.optJSONObject(day.toString())
        val count = schedule?.optInt("count") ?: 0
        val unread = snapshot?.optInt("unread") ?: 0
        val titles = schedule?.optJSONArray("lines")
        val lines = List(4) { titles?.optString(it).orEmpty() }

        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.today_schedule_widget).apply {
                val openIntent = HomeWidgetLaunchIntent.getActivity(
                    context,
                    MainActivity::class.java,
                    Uri.parse("mubangumi://schedule"),
                )
                setOnClickPendingIntent(R.id.widget_root, openIntent)

                val title = "今日新番 · 周${"一二三四五六日"[day - 1]}"
                val summary = when {
                    snapshot == null -> "打开 App 同步新番表"
                    count > 0 -> "今天 ${count} 部" + if (unread > 0) " · RSS 未读 $unread" else ""
                    unread > 0 -> "RSS 未读 $unread · 今天无排期"
                    else -> "今天新番表还是空的"
                }
                setTextViewText(R.id.widget_title, title)
                setTextViewText(R.id.widget_summary, summary)

                if (unread > 0) {
                    setViewVisibility(R.id.widget_badge, View.VISIBLE)
                    setTextViewText(
                        R.id.widget_badge,
                        if (unread > 99) "99+" else unread.toString(),
                    )
                } else {
                    setViewVisibility(R.id.widget_badge, View.GONE)
                }

                val lineViews = listOf(
                    R.id.widget_line1,
                    R.id.widget_line2,
                    R.id.widget_line3,
                    R.id.widget_line4,
                )
                val hasAny = lines.any { it.isNotBlank() }
                if (!hasAny) {
                    setViewVisibility(R.id.widget_empty, View.VISIBLE)
                    setTextViewText(R.id.widget_empty, "今天还没有安排")
                    lineViews.forEach { setViewVisibility(it, View.GONE) }
                } else {
                    setViewVisibility(R.id.widget_empty, View.GONE)
                    lines.forEachIndexed { index, text ->
                        val viewId = lineViews[index]
                        if (text.isBlank()) {
                            setViewVisibility(viewId, View.GONE)
                        } else {
                            setViewVisibility(viewId, View.VISIBLE)
                            setTextViewText(viewId, text)
                        }
                    }
                }
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
