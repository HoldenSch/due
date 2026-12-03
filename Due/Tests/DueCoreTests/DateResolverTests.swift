import XCTest
@testable import DueCore

final class DateResolverTests: XCTestCase {
    // Sunday 2026-11-29 10:42 America/New_York
    let tz = TimeZone(identifier: "America/New_York")!
    var now: Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return c.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 10, minute: 42))!
    }
    func r(_ s: String...) -> Resolved { DateResolver(now: now, timeZone: tz).resolve(s) }
    func ymd(_ d: Date?) -> String {
        guard let d else { return "nil" }
        let f = DateFormatter(); f.timeZone = tz; f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
    }

    func testExplicitDateAndTime() {
        let x = r("dec 12", "3:30pm")
        XCTAssertEqual(ymd(x.day), "2026-12-12"); XCTAssertEqual(x.time, HM(15, 30)); XCTAssertTrue(x.flags.isEmpty)
    }
    func testWeekdayTime() {
        let x = r("fri 3pm")
        XCTAssertEqual(ymd(x.day), "2026-12-04"); XCTAssertEqual(x.time, HM(15, 0)); XCTAssertTrue(x.flags.isEmpty)
    }
    func testTomorrow() {
        XCTAssertEqual(ymd(r("tmrw").day), "2026-11-30")
        XCTAssertEqual(ymd(r("tomorrow", "9am").day), "2026-11-30")
    }
    func testDateOnly() {
        let x = r("dec 8")
        XCTAssertEqual(ymd(x.day), "2026-12-08"); XCTAssertNil(x.time); XCTAssertTrue(x.flags.isEmpty)
    }
    func testNextWeekdayIsFlaggedWithTwoCandidates() {
        let x = r("next tues", "2pm")
        XCTAssertEqual(x.time, HM(14, 0))
        guard case .weekdayNext(let c)? = x.flags.first else { return XCTFail("expected weekdayNext, got \(x.flags)") }
        XCTAssertEqual(c.count, 2)
        XCTAssertEqual(ymd(c[0].day), "2026-12-01"); XCTAssertEqual(ymd(c[1].day), "2026-12-08")
    }
    func testWeekdayNamedOnThatWeekdayIsFlagged() {
        let x = r("sun 5pm")
        guard case .weekdaySame? = x.flags.first else { return XCTFail("expected weekdaySame, got \(x.flags)") }
    }
    func testWeekendFlag() {
        let x = r("this weekend")
        guard case .weekend(let c)? = x.flags.first else { return XCTFail("\(x.flags)") }
        XCTAssertEqual(ymd(c[0].day), "2026-12-05"); XCTAssertEqual(ymd(c[1].day), "2026-12-06")
    }
    func testEOD() {
        let x = r("fri", "eod")
        XCTAssertEqual(ymd(x.day), "2026-12-04")
        guard case .eod? = x.flags.first else { return XCTFail("\(x.flags)") }
    }
    func testBareTimeFlagged() {
        let x = r("thu", "10:30")
        guard case .bareTime? = x.flags.first else { return XCTFail("\(x.flags)") }
    }
    func testTimeOnlyHasNoDay() {
        let x = r("11:59pm")
        XCTAssertNil(x.day); XCTAssertEqual(x.time, HM(23, 59)); XCTAssertTrue(x.flags.isEmpty)
    }
    func testInTwoWeeks() {
        XCTAssertEqual(ymd(r("in 2 wks").day), "2026-12-13")
        XCTAssertEqual(ymd(r("in 3 days").day), "2026-12-02")
    }
    func testNumericDate() {
        XCTAssertEqual(ymd(r("12/8").day), "2026-12-08")
        XCTAssertEqual(ymd(r("1/5").day), "2027-01-05")
    }
    func testOrdinalDay() {
        XCTAssertEqual(ymd(r("the 1st").day), "2026-12-01")
    }
    func testPastTimeToday() {
        let x = r("today", "9am")
        XCTAssertTrue(x.flags.contains { if case .pastTime = $0 { return true } else { return false } })
    }
    func testTonightResolvesToday() {
        let x = r("tonight")
        XCTAssertEqual(ymd(x.day), "2026-11-29"); XCTAssertEqual(x.time, HM(20, 0))
    }
    func testUnparsed() {
        let x = r("whenever")
        guard case .unparsed? = x.flags.first else { return XCTFail("\(x.flags)") }
    }
    func testNoonAndMidnight() {
        XCTAssertEqual(r("tomorrow noon").time, HM(12, 0))
        XCTAssertEqual(r("12am").time, HM(0, 0))
        XCTAssertEqual(r("12pm").time, HM(12, 0))
    }
    func testLoneNumberTimeIsAmPmQuestion() {
        let x = r("wed", "7")
        XCTAssertEqual(ymd(x.day), "2026-12-02")
        guard case .bareTime? = x.flags.first else { return XCTFail("\(x.flags)") }
    }
    func testMonthNamesAreWholeWords() {
        XCTAssertEqual(ymd(r("march 3").day), "2027-03-03")
        XCTAssertEqual(ymd(r("sept 9").day), "2027-09-09")
        guard case .unparsed? = r("mark 5").flags.first else { return XCTFail("mark 5 must not be March 5") }
    }
    func testTyposAndSlang() {
        XCTAssertEqual(ymd(r("thrus", "noon").day), "2026-12-03")
        XCTAssertEqual(ymd(r("tuesdy").day), "2026-12-01")
        XCTAssertEqual(ymd(r("fryday").day), "2026-12-04")
        XCTAssertEqual(ymd(r("2moro").day), "2026-11-30")
        XCTAssertEqual(r("12/17", "2:15p").time, HM(14, 15))
        XCTAssertEqual(r("tomorrow", "9a").time, HM(9, 0))
    }
    func testTimeRanges() {
        var x = r("wed", "9-10am"); XCTAssertEqual(x.time, HM(9, 0)); XCTAssertEqual(x.end, HM(10, 0))
        x = r("tues", "3-4pm"); XCTAssertEqual(x.time, HM(15, 0)); XCTAssertEqual(x.end, HM(16, 0))
        x = r("dec 7", "9am to 1pm"); XCTAssertEqual(x.time, HM(9, 0)); XCTAssertEqual(x.end, HM(13, 0))
        x = r("fri", "11-1pm"); XCTAssertEqual(x.time, HM(11, 0)); XCTAssertEqual(x.end, HM(13, 0))
    }
    func testHolidays() {
        XCTAssertEqual(ymd(r("christmas eve", "7pm").day), "2026-12-24")
        XCTAssertEqual(ymd(r("christmas day").day), "2026-12-25")
        XCTAssertEqual(ymd(r("new year's day").day), "2027-01-01")
    }
    func testOrdinalBeatsWeekday() {
        XCTAssertEqual(ymd(r("fri the 11th").day), "2026-12-11")
        XCTAssertEqual(ymd(r("the 21st").day), "2026-12-21")
        XCTAssertEqual(ymd(r("the 5th").day), "2026-12-05")
    }
    func testRelativeMinutes() {
        let x = r("in 45 minutes")
        XCTAssertEqual(ymd(x.day), "2026-11-29"); XCTAssertEqual(x.time, HM(11, 27)); XCTAssertTrue(x.flags.isEmpty)
        XCTAssertEqual(r("in 2 hours").time, HM(12, 42))
    }
    func testCompactThreeDigitRanges() {
        // "dinner tn from 745-9pm" must keep 7:45 as the start; "today from 745-945" must not fall back to an all-day item.
        let a = r("tn", "from 745-9pm"); XCTAssertEqual(a.time, HM(19, 45)); XCTAssertEqual(a.end, HM(21, 0))
        let b = r("today", "745-945"); XCTAssertEqual(b.time, HM(19, 45)); XCTAssertEqual(b.end, HM(21, 45))
        let c = r("sat", "930-1030am"); XCTAssertEqual(c.time, HM(9, 30)); XCTAssertEqual(c.end, HM(10, 30))
        // four-digit military pairs are untouched
        let d = r("fri", "0900-1030"); XCTAssertEqual(d.time, HM(9, 0)); XCTAssertEqual(d.end, HM(10, 30))
        let e = r("fri", "1500-2330"); XCTAssertEqual(e.time, HM(15, 0)); XCTAssertEqual(e.end, HM(23, 30))
    }
    func testBareHourUsesContext() {
        var x = r("tonight", "9"); XCTAssertEqual(x.time, HM(21, 0)); XCTAssertTrue(x.flags.isEmpty)
        x = r("tomorrow morning", "at 9"); XCTAssertEqual(x.time, HM(9, 0)); XCTAssertTrue(x.flags.isEmpty)
        x = r("thursday", "12:30"); XCTAssertEqual(x.time, HM(12, 30)); XCTAssertTrue(x.flags.isEmpty)
        x = r("thu", "10"); guard case .bareTime? = x.flags.first else { return XCTFail("expected a question") }
    }
    func testBareRangesAndColonlessTimes() {
        var x = r("wed", "4-5"); XCTAssertEqual(x.time, HM(16, 0)); XCTAssertEqual(x.end, HM(17, 0)); XCTAssertTrue(x.flags.isEmpty)
        x = r("thu", "9 to 10:30"); XCTAssertEqual(x.time, HM(9, 0)); XCTAssertEqual(x.end, HM(10, 30))
        x = r("fri", "11-1"); XCTAssertEqual(x.time, HM(11, 0)); XCTAssertEqual(x.end, HM(13, 0))
        x = r("dec 3", "1030"); XCTAssertEqual(x.time, HM(10, 30)); XCTAssertEqual(ymd(x.day), "2026-12-03")
        x = r("dec 3", "1530"); XCTAssertEqual(x.time, HM(15, 30)); XCTAssertTrue(x.flags.isEmpty)
        x = r("dec 3", "at 930"); XCTAssertEqual(x.time, HM(9, 30))
        XCTAssertNil(r("dec 3-5").time, "a date range is not a time range")
    }
    func testAfterTomorrowWithAndWithoutDay() {
        XCTAssertEqual(ymd(r("day after tomorrow").day), "2026-12-01")
        XCTAssertEqual(ymd(r("after tomorrow").day), "2026-12-01")   // the model sometimes drops "day"
    }
    func testImpossiblePastAndOrdinalDates() {
        XCTAssertEqual(ymd(r("the 31st").day), "2026-12-31", "Nov has no 31st")
        XCTAssertEqual(ymd(r("the 29th").day), "2026-11-29")
        XCTAssertEqual(ymd(r("the 5th").day), "2026-12-05")
        XCTAssertNil(r("feb 30").day, "a date that never exists must not roll into March")
        XCTAssertEqual(ymd(r("feb 29").day), "2028-02-29")
        XCTAssertEqual(ymd(r("dec 3 2027").day), "2027-12-03")
        XCTAssertNil(r("dec 3 2025", "2pm").day, "a stated past year is not silently moved to this year")
        XCTAssertEqual(ymd(r("jan 15, 2027").day), "2027-01-15")
    }
    func testWordyTimesAndOffsets() {
        var x = r("14 Dec", "17:30"); XCTAssertEqual(ymd(x.day), "2026-12-14"); XCTAssertEqual(x.time, HM(17, 30))
        x = r("5 December", "7 in the evening"); XCTAssertEqual(ymd(x.day), "2026-12-05"); XCTAssertEqual(x.time, HM(19, 0)); XCTAssertTrue(x.flags.isEmpty)
        x = r("Friday, December 4", "quarter to five in the afternoon"); XCTAssertEqual(ymd(x.day), "2026-12-04"); XCTAssertEqual(x.time, HM(16, 45))
        x = r("tomorrow", "half past 9 in the morning"); XCTAssertEqual(x.time, HM(9, 30))
        x = r("tonight", "9 o'clock"); XCTAssertEqual(x.time, HM(21, 0))
        x = r("coming Wednesday", "10 o'clock in morning"); XCTAssertEqual(x.time, HM(10, 0)); XCTAssertEqual(ymd(x.day), "2026-12-02")
        x = r("December 3rd, 2026", "10:00 to 13:00"); XCTAssertEqual(x.time, HM(10, 0)); XCTAssertEqual(x.end, HM(13, 0)); XCTAssertEqual(ymd(x.day), "2026-12-03")
        XCTAssertEqual(ymd(r("In two days").day), "2026-12-01")
        XCTAssertEqual(ymd(r("in three weeks").day), "2026-12-20")
        XCTAssertEqual(ymd(r("a week from tomorrow").day), "2026-12-07")
        XCTAssertEqual(ymd(r("Two weeks from today").day), "2026-12-13")
        XCTAssertNil(r("one on one with sam").day)
    }
    func testIshTimesKeepTheirHour() {
        let x = r("sat", "4ish")
        XCTAssertEqual(ymd(x.day), "2026-12-05")
        XCTAssertEqual(x.time?.minutes, 16 * 60)         // a guess, and the question is still asked
        XCTAssertFalse(x.flags.isEmpty)
    }
    func testPeriodWordBeforeHour() {
        XCTAssertEqual(r("tmrw", "morning 10").time, HM(10, 0))
        XCTAssertEqual(r("tmrw", "evening 7").time, HM(19, 0))
    }
    func testDayFirstLocaleAndUnambiguousNumbers() {
        let us = DateResolver(now: now, timeZone: tz), uk = DateResolver(now: now, timeZone: tz, dayFirst: true)
        XCTAssertEqual(ymd(us.resolve(["3/12"]).day), "2027-03-12")      // US order: March 12 (already past this year, so next)
        XCTAssertEqual(ymd(uk.resolve(["3/12"]).day), "2026-12-03")
        XCTAssertEqual(ymd(us.resolve(["14/12"]).day), "2026-12-14")     // 14 cannot be a month, so day-first either way
        XCTAssertEqual(ymd(uk.resolve(["14/12"]).day), "2026-12-14")
        XCTAssertEqual(ymd(uk.resolve(["03-12-2026"]).day), "2026-12-03")
        XCTAssertEqual(ymd(uk.resolve(["3.12.26"]).day), "2026-12-03")
        XCTAssertNil(us.resolve(["python 3.10.12"]).day)
        XCTAssertTrue(DateResolver.dayFirst(for: Locale(identifier: "en_GB")))
        XCTAssertFalse(DateResolver.dayFirst(for: Locale(identifier: "en_US")))
    }
    func testPhoneSlang() {
        XCTAssertEqual(ymd(r("tn").day), "2026-11-29")
        XCTAssertEqual(r("tn").time, HM(20, 0))
        let w = r("this wknd")
        XCTAssertTrue(w.flags.contains { if case .weekend = $0 { return true }; return false }, "\(w.flags)")
        XCTAssertEqual(ymd(r("attn lecture", "mon").day), "2026-11-30")
    }
    func testReminderLabels() {
        XCTAssertEqual(reminderLabel(1440, kind: .timed), "1 day before")
        XCTAssertEqual(reminderLabel(60, kind: .timed), "1 hour before")
        XCTAssertEqual(reminderLabel(-540, kind: .dateOnly), "9 AM that day")
        XCTAssertEqual(reminderLabel(900, kind: .dateOnly), "9 AM the day before")
    }
}
