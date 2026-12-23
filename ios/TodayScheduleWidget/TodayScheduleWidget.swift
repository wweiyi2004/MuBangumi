import SwiftUI
import WidgetKit

private enum TodayScheduleStore {
  static let payloadKey = "schedule_by_day_v1"
  static let defaultAppGroupId = "group.com.wweiyi.mubangumi"
  static let scheduleDeepLink = URL(string: "mubangumi://schedule")!

  static var appGroupId: String {
    if let configured = Bundle.main.object(forInfoDictionaryKey: "MubangumiAppGroupId") as? String,
      !configured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      return configured
    }
    return defaultAppGroupId
  }

  static func readEntry(for date: Date) -> TodayScheduleEntry {
    let calendar = Calendar.current
    let year = calendar.component(.year, from: date)
    let month = calendar.component(.month, from: date)
    let quarter = max(0, (month - 1) / 3)
    let seasonKey = "\(year)-Q\(quarter)"
    let iosWeekday = calendar.component(.weekday, from: date)
    let dartWeekday = (iosWeekday + 5) % 7 + 1

    let defaults = UserDefaults(suiteName: appGroupId)
    guard
      let raw = defaults?.string(forKey: payloadKey),
      let data = raw.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      return TodayScheduleEntry(
        date: date,
        weekday: dartWeekday,
        hasSnapshot: false,
        count: 0,
        unread: 0,
        lines: []
      )
    }

    let unread = (json["unread"] as? NSNumber)?.intValue ?? 0
    let seasons = json["seasons"] as? [String: Any]
    let seasonMap = seasons?[seasonKey] as? [String: Any]
    let dayMap = seasonMap?["\(dartWeekday)"] as? [String: Any]
    let count = (dayMap?["count"] as? NSNumber)?.intValue ?? 0
    let rawLines = (dayMap?["lines"] as? [String]) ?? []
    let cleanedLines = rawLines
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }

    return TodayScheduleEntry(
      date: date,
      weekday: dartWeekday,
      hasSnapshot: true,
      count: count,
      unread: unread,
      lines: Array(cleanedLines.prefix(4))
    )
  }
}

struct TodayScheduleEntry: TimelineEntry {
  let date: Date
  let weekday: Int
  let hasSnapshot: Bool
  let count: Int
  let unread: Int
  let lines: [String]

  var weekdayTitle: String {
    let chars = ["一", "二", "三", "四", "五", "六", "日"]
    let idx = max(0, min(chars.count - 1, weekday - 1))
    return "今日新番 · 周\(chars[idx])"
  }

  var summaryText: String {
    if !hasSnapshot {
      return "打开 App 同步新番表"
    }
    if count > 0 {
      return "今天 \(count) 部" + (unread > 0 ? " · RSS 未读 \(unread)" : "")
    }
    if unread > 0 {
      return "RSS 未读 \(unread) · 今天无排期"
    }
    return "今天新番表还是空的"
  }

  var badgeText: String? {
    guard unread > 0 else { return nil }
    return unread > 99 ? "99+" : "\(unread)"
  }
}

struct TodayScheduleProvider: TimelineProvider {
  func placeholder(in context: Context) -> TodayScheduleEntry {
    TodayScheduleEntry(
      date: Date(),
      weekday: (Calendar.current.component(.weekday, from: Date()) + 5) % 7 + 1,
      hasSnapshot: true,
      count: 2,
      unread: 3,
      lines: ["● 葬送的芙莉莲", "· 迷宫饭"]
    )
  }

  func getSnapshot(in context: Context, completion: @escaping (TodayScheduleEntry) -> Void) {
    completion(TodayScheduleStore.readEntry(for: Date()))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<TodayScheduleEntry>) -> Void) {
    let now = Date()
    let entry = TodayScheduleStore.readEntry(for: now)
    let calendar = Calendar.current
    let nextMidnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
      ?? now.addingTimeInterval(3600 * 6)
    completion(Timeline(entries: [entry], policy: .after(nextMidnight)))
  }
}

struct TodayScheduleWidgetView: View {
  @Environment(\.widgetFamily) private var family
  @Environment(\.colorScheme) private var colorScheme
  let entry: TodayScheduleEntry

  private var accentColor: Color {
    Color(red: 0.94, green: 0.57, blue: 0.60)
  }

  private var surfaceColor: Color {
    colorScheme == .dark
      ? Color(red: 0.11, green: 0.11, blue: 0.14)
      : Color(red: 1.0, green: 0.98, blue: 0.985)
  }

  private var primaryInk: Color {
    colorScheme == .dark
      ? Color(red: 0.96, green: 0.95, blue: 0.98)
      : Color(red: 0.12, green: 0.10, blue: 0.14)
  }

  private var secondaryInk: Color {
    colorScheme == .dark
      ? Color(red: 0.70, green: 0.67, blue: 0.75)
      : Color(red: 0.42, green: 0.38, blue: 0.45)
  }

  private var maxVisibleLines: Int {
    family == .systemSmall ? 2 : 4
  }

  var body: some View {
    Group {
      if #available(iOSApplicationExtension 17.0, *) {
        content
          .containerBackground(for: .widget) {
            surfaceColor
          }
      } else {
        content
          .padding(14)
          .background(surfaceColor)
      }
    }
    .widgetURL(TodayScheduleStore.scheduleDeepLink)
  }

  private var content: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .center, spacing: 6) {
        Text(entry.weekdayTitle)
          .font(.system(size: family == .systemSmall ? 13.5 : 15, weight: .bold))
          .foregroundColor(primaryInk)
          .lineLimit(1)
        Spacer(minLength: 4)
        if let badge = entry.badgeText {
          Text(badge)
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(accentColor))
        }
      }

      Text(entry.summaryText)
        .font(.system(size: 11.5))
        .foregroundColor(secondaryInk)
        .lineLimit(1)

      Spacer(minLength: 4)

      if entry.lines.isEmpty {
        Text("今天还没有安排")
          .font(.system(size: 12.5))
          .foregroundColor(secondaryInk)
          .lineLimit(1)
      } else {
        VStack(alignment: .leading, spacing: 3.5) {
          ForEach(Array(entry.lines.prefix(maxVisibleLines).enumerated()), id: \.offset) { _, line in
            Text(line)
              .font(.system(size: 12.5, weight: line.hasPrefix("●") ? .semibold : .regular))
              .foregroundColor(line.hasPrefix("●") ? primaryInk : secondaryInk)
              .lineLimit(1)
          }
        }
      }

      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

struct TodayScheduleWidget: Widget {
  let kind: String = "TodayScheduleWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: TodayScheduleProvider()) { entry in
      TodayScheduleWidgetView(entry: entry)
    }
    .configurationDisplayName("今日新番")
    .description("查看今日本地新番排期与 RSS 未读数，点击直达新番表。")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}

@main
struct TodayScheduleWidgetBundle: WidgetBundle {
  var body: some Widget {
    TodayScheduleWidget()
  }
}
