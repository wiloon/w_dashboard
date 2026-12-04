// Chinese lunar date for the primary clock, per docs/sdd.md §9.3.
// Conversion uses Foundation's Chinese calendar; `lunarLabel` is the pure
// formatter. Both are covered by docs/test-vectors/lunar/dates.json.
// The label is the one place the UI is Chinese (AGENTS.md constraint 8).

import Foundation

private let heavenlyStems = Array("甲乙丙丁戊己庚辛壬癸")
private let earthlyBranches = Array("子丑寅卯辰巳午未申酉戌亥")
private let lunarMonths = ["正月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "冬月", "腊月"]
private let chineseDigits = Array("一二三四五六七八九十")

/// Lunar date components: `cycleYear` is the sexagenary index 1–60 (1 = 甲子).
public struct LunarDate: Equatable, Sendable {
    public var cycleYear: Int
    public var month: Int
    public var day: Int
    public var isLeapMonth: Bool

    public init(cycleYear: Int, month: Int, day: Int, isLeapMonth: Bool) {
        self.cycleYear = cycleYear
        self.month = month
        self.day = day
        self.isLeapMonth = isLeapMonth
    }
}

/// The lunar date of `date`'s local calendar day in `timeZone` (§9.3 step 1).
public func lunarDate(of date: Date, in timeZone: TimeZone) -> LunarDate {
    var calendar = Calendar(identifier: .chinese)
    calendar.timeZone = timeZone
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return LunarDate(cycleYear: c.year ?? 1, month: c.month ?? 1, day: c.day ?? 1, isLeapMonth: c.isLeapMonth ?? false)
}

/// `丙午年 十月廿六` / `乙巳年 闰六月初一` (§9.3 step 2). Pure function.
public func lunarLabel(_ d: LunarDate) -> String {
    let index = ((d.cycleYear - 1) % 60 + 60) % 60
    let year = "\(heavenlyStems[index % 10])\(earthlyBranches[index % 12])年"
    let month = (d.isLeapMonth ? "闰" : "") + lunarMonths[max(1, min(12, d.month)) - 1]
    return "\(year) \(month)\(lunarDayName(d.day))"
}

private func lunarDayName(_ day: Int) -> String {
    switch day {
    case ...10: return "初" + String(chineseDigits[max(1, day) - 1])
    case 11...19: return "十" + String(chineseDigits[day - 11])
    case 20: return "二十"
    case 21...29: return "廿" + String(chineseDigits[day - 21])
    default: return "三十"
    }
}
