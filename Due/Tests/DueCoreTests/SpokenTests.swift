import XCTest
@testable import DueCore

final class SpokenTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    var now: Date { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 10, minute: 42))! }
    func r(_ s: String...) -> Resolved { DateResolver(now: now, timeZone: tz).resolve(s) }
    func ymd(_ d: Date?) -> String { guard let d else { return "nil" }; let f = DateFormatter(); f.timeZone = tz; f.dateFormat = "yyyy-MM-dd"; return f.string(from: d) }

    func testSpokenDatesAndTimes() {
        var x = r("december third", "three thirty in the afternoon"); XCTAssertEqual(ymd(x.day), "2026-12-03"); XCTAssertEqual(x.time, HM(15, 30)); XCTAssertTrue(x.flags.isEmpty, "\(x.flags)")
        x = r("december eleventh", "ten a m"); XCTAssertEqual(ymd(x.day), "2026-12-11"); XCTAssertEqual(x.time, HM(10, 0))
        x = r("december ninth", "two pm"); XCTAssertEqual(x.time, HM(14, 0))
        x = r("december fifteenth", "quarter past four"); XCTAssertEqual(x.time?.m, 15)
        x = r("the twenty first", "six thirty pm"); XCTAssertEqual(ymd(x.day), "2026-12-21"); XCTAssertEqual(x.time, HM(18, 30))
        x = r("the first of january", "twenty to six in the morning"); XCTAssertEqual(ymd(x.day), "2027-01-01"); XCTAssertEqual(x.time, HM(5, 40))
        x = r("december nineteenth", "seven forty five pm"); XCTAssertEqual(x.time, HM(19, 45))
        x = r("january fourteenth twenty twenty seven", "one pm"); XCTAssertEqual(ymd(x.day), "2027-01-14"); XCTAssertEqual(x.time, HM(13, 0))
        x = r("december twentieth", "ate pm"); XCTAssertEqual(x.time, HM(20, 0))
        x = r("to morrow", "ten a m"); XCTAssertEqual(ymd(x.day), "2026-11-30")
        x = r("tu s day", "eight thirty am"); XCTAssertEqual(ymd(x.day), "2026-12-01"); XCTAssertEqual(x.time, HM(8, 30))
        XCTAssertEqual(r("in forty five minutes").time, HM(11, 27))
        XCTAssertEqual(ymd(r("december twelfth", "noon").day), "2026-12-12")
    }
    func testBritishClockAndFortnight() {
        XCTAssertEqual(r("thurs", "half five").time, HM(5, 30).minutes == 330 ? HM(17, 30) : nil, "half five in the evening reading is not guessed here")
        XCTAssertEqual(r("monday", "ten to five").time?.m, 50)
        XCTAssertEqual(ymd(r("in a fortnight").day), "2026-12-13")
        XCTAssertEqual(ymd(r("in a couple weeks").day), "2026-12-13")
        XCTAssertEqual(ymd(r("a week from friday").day), "2026-12-11")
        XCTAssertEqual(ymd(r("two weeks from monday").day), "2026-12-14")
        XCTAssertEqual(ymd(r("a fortnight on friday").day), "2026-12-18")
    }
    func testWordsThatAreNotNumbersAreLeftAlone() {
        XCTAssertNil(r("one on one with sam").day)
        XCTAssertNil(r("the second floor study room").day)
        XCTAssertNil(r("a second opinion").day)
    }

    func testShiftRangesMilitaryTimesAndDottedDates() {
        var x = r("sun", "7p-7a"); XCTAssertEqual(x.time, HM(19, 0)); XCTAssertEqual(x.end, HM(7, 0))
        x = r("thurs", "7a-3:30p"); XCTAssertEqual(x.time, HM(7, 0)); XCTAssertEqual(x.end, HM(15, 30))
        x = r("mon", "6:45a-7:15p"); XCTAssertEqual(x.time, HM(6, 45)); XCTAssertEqual(x.end, HM(19, 15))
        x = r("dec 5", "1500-2330"); XCTAssertEqual(x.time, HM(15, 0)); XCTAssertEqual(x.end, HM(23, 30))
        x = r("2/12", "0900 to 0930"); XCTAssertEqual(x.time, HM(9, 0)); XCTAssertEqual(x.end, HM(9, 30))
        x = r("14/12", "1000 hrs"); XCTAssertEqual(x.time, HM(10, 0)); XCTAssertEqual(ymd(x.day), "2026-12-14")
        x = r("dec 3", "1900 hrs"); XCTAssertEqual(x.time, HM(19, 0))
        XCTAssertEqual(r("thu", "11:59").time, HM(23, 59)); XCTAssertTrue(r("thu", "11:59").flags.isEmpty)
        let uk = DateResolver(now: now, timeZone: tz, dayFirst: true)
        XCTAssertEqual(ymd(uk.resolve(["1.12"]).day), "2026-12-01")
        XCTAssertEqual(ymd(uk.resolve(["10.12"]).day), "2026-12-10")
        XCTAssertEqual(ymd(uk.resolve(["08-12"]).day), "2026-12-08")
        XCTAssertNil(uk.resolve(["11-3pm"]).day)
        XCTAssertNil(r("python 3.12").day)
    }
    func testWeekdayRecurrenceAndSinglePeriodWords() {
        XCTAssertEqual(detectRepeat("standup mon-fri 9:30"), .weekdays)
        XCTAssertEqual(detectRepeat("every weekday at 8"), .weekdays)
        XCTAssertEqual(detectRepeat("gym every tuesday"), .weekly)
        let item = Item(title: "s", category: .personal, kind: .timed, start: DateResolver(now: now, timeZone: tz).combine(day: DateResolver(now: now, timeZone: tz).resolve(["mon"]).day!, time: HM(9, 30)), repeats: .weekdays)
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        XCTAssertTrue(item.occurs(on: c.date(from: DateComponents(year: 2026, month: 12, day: 4))!, calendar: c))    // Friday
        XCTAssertFalse(item.occurs(on: c.date(from: DateComponents(year: 2026, month: 12, day: 5))!, calendar: c))   // Saturday
        XCTAssertEqual(r("wed pm").time, HM(15, 0))
        XCTAssertEqual(r("tomorrow", "lunchtime").time, HM(12, 30))
        XCTAssertEqual(r("this arvo").time, HM(15, 0))
    }

    func testSmallInputsFoundInPersonaSets() {
        XCTAssertEqual(r("tonight", "9:15pm").time, HM(21, 15))
        XCTAssertEqual(r("sun 6 dec 1800").time, HM(18, 0))
        XCTAssertEqual(ymd(r("sun 6 dec 1800").day), "2026-12-06")
        XCTAssertEqual(r("3/12 1600").time, HM(16, 0))
        XCTAssertNil(r("write 1500 words").time)
        let uk = DateResolver(now: now, timeZone: tz, dayFirst: true)
        XCTAssertEqual(ymd(uk.resolve(["10th dec 11-3"]).day), "2026-12-10")
        XCTAssertEqual(r("dinner at 7").time, HM(19, 0)); XCTAssertTrue(r("dinner at 7").flags.isEmpty)
        XCTAssertEqual(r("breakfast at 9").time, HM(9, 0)); XCTAssertTrue(r("breakfast at 9").flags.isEmpty)
    }

    func testRoundTwoPhrases() {
        XCTAssertEqual(r("monday", "oh nine hundred").time, HM(9, 0))
        XCTAssertEqual(r("tomorrow", "9 in the night").time, HM(21, 0))
        XCTAssertEqual(r("december 12", "7 evening").time, HM(19, 0))
        XCTAssertEqual(r("wednesday", "4 afternoon").time, HM(16, 0))
        XCTAssertEqual(r("december 5th", "morning 10").time, HM(10, 0))
        XCTAssertEqual(ymd(r("december 5th", "morning 10").day), "2026-12-05")
        XCTAssertEqual(r("tonight late 11").time, HM(23, 0))
        XCTAssertEqual(r("tomorrow", "9 clock in the morning").time, HM(9, 0))
        XCTAssertEqual(r("dec 14", "at 1015").time?.m, 15)
        XCTAssertEqual(r("26th dec 1030am").time, HM(10, 30)); XCTAssertEqual(ymd(r("26th dec 1030am").day), "2026-12-26")
        XCTAssertEqual(r("14-12-2026", "9.30 am").time, HM(9, 30))
        XCTAssertEqual(r("tomorrow", "midday").time, HM(12, 0))
        XCTAssertEqual(r("wensday", "7 in the morning").time, HM(7, 0)); XCTAssertEqual(ymd(r("wensday").day), "2026-12-02")
        XCTAssertEqual(ymd(r("on 14 decmber").day), "2026-12-14")
        XCTAssertEqual(ymd(r("feburary 3").day), "2027-02-03")
        XCTAssertEqual(ymd(r("fryday 5 evening").day), "2026-12-04")
        let x = r("Mon, Nov 30", "between 2 PM and 6 PM"); XCTAssertEqual(x.time, HM(14, 0)); XCTAssertEqual(x.end, HM(18, 0))
        XCTAssertEqual(r("in half an hour").time, HM(11, 12))
    }
    func testNthWeekdayAndOffsetsInWords() {
        XCTAssertEqual(ymd(r("second friday of december").day), "2026-12-11")
        XCTAssertEqual(ymd(r("last friday of december").day), "2026-12-25")
        XCTAssertEqual(ymd(r("the first monday of next month").day), "2026-12-07")
        XCTAssertEqual(ymd(r("friday after next").day), "2026-12-11")
        XCTAssertEqual(ymd(r("next next week monday").day), "2026-12-14")
        XCTAssertEqual(ymd(r("next to next week tues").day), "2026-12-15")
        XCTAssertEqual(ymd(r("after two days").day), "2026-12-01")
        XCTAssertEqual(ymd(r("within three days").day), "2026-12-02")
        XCTAssertEqual(ymd(r("1 week later").day), "2026-12-06")
        XCTAssertEqual(ymd(r("end of year").day), "2026-12-31")
        XCTAssertEqual(ymd(r("last day of the month").day), "2026-11-30")
    }

    func testKeyboardDamageAndTripLegs() {
        XCTAssertEqual(ymd(r("tmorrow").day), "2026-11-30"); XCTAssertEqual(ymd(r("tommorrow").day), "2026-11-30"); XCTAssertEqual(ymd(r("tomoro").day), "2026-11-30")
        XCTAssertEqual(ymd(r("tomorow").day), "2026-11-30")
        XCTAssertEqual(ymd(r("inthree days").day), "2026-12-02")
        XCTAssertEqual(ymd(r("nextfriday").day != nil ? r("nextfriday").day : nil), ymd(r("next friday").day))
        var x = r("tmrw9am"); XCTAssertEqual(ymd(x.day), "2026-11-30"); XCTAssertEqual(x.time, HM(9, 0))
        x = r("dec3rd", "3: 30 pm"); XCTAssertEqual(ymd(x.day), "2026-12-03"); XCTAssertEqual(x.time, HM(15, 30))
        x = r("12/ 7", "@10am"); XCTAssertEqual(ymd(x.day), "2026-12-07"); XCTAssertEqual(x.time, HM(10, 0))
        x = r("dcember 14", "15 :00"); XCTAssertEqual(ymd(x.day), "2026-12-14"); XCTAssertEqual(x.time, HM(15, 0))
        XCTAssertEqual(ymd(r("dec-10").day), "2026-12-10"); XCTAssertEqual(ymd(r("5-dec").day), "2026-12-05")
        XCTAssertEqual(ymd(r("12 / 8", "7:15 P.M.").day), "2026-12-08")
        XCTAssertEqual(r("frday11 am").time, HM(11, 0)); XCTAssertEqual(ymd(r("frday11 am").day), "2026-12-04")
        XCTAssertEqual(r("attwo pm").time, HM(14, 0))
        x = r("dec 28", "dep 14:10 arr 15:35"); XCTAssertEqual(x.time, HM(14, 10)); XCTAssertEqual(x.end, HM(15, 35))
        x = r("mon 21 dec", "dep 0915 arr 1348"); XCTAssertEqual(x.time, HM(9, 15)); XCTAssertEqual(x.end, HM(13, 48))
        x = r("dec 19", "departs 6:05 AM, arrives 9:12 AM"); XCTAssertEqual(x.time, HM(6, 5)); XCTAssertEqual(x.end, HM(9, 12))
        XCTAssertEqual(r("wednesday morning", "ten minutes to nine").time, HM(8, 50))
        XCTAssertEqual(ymd(r("end of Q4").day), "2026-12-31"); XCTAssertEqual(ymd(r("end of q1").day), "2027-03-31")
        XCTAssertEqual(r("thurs after school").time, HM(15, 30))
        XCTAssertNil(r("cs2680 pset review").day, "course numbers must not become dates")
    }

    func testPhrasesAreResolvedSeparatelyThenMerged() {
        var x = r("10th of dec", "1 afternoon"); XCTAssertEqual(ymd(x.day), "2026-12-10"); XCTAssertEqual(x.time, HM(13, 0))
        x = r("12 dec", "7 evening"); XCTAssertEqual(ymd(x.day), "2026-12-12"); XCTAssertEqual(x.time, HM(19, 0))
        XCTAssertEqual(ymd(r("this afternoon", "4").day), "2026-11-29"); XCTAssertEqual(ymd(r("this morning").day), "2026-11-29")
        let uk = DateResolver(now: now, timeZone: tz, dayFirst: true).resolve(["4/12", "morning"])
        XCTAssertEqual(ymd(uk.day), "2026-12-04"); XCTAssertEqual(uk.time, HM(9, 0))
    }
    func testColonRangesWithoutAmPm() {
        var x = r("thurs", "2:30-4:00"); XCTAssertEqual(x.time, HM(14, 30)); XCTAssertEqual(x.end, HM(16, 0)); XCTAssertTrue(x.flags.isEmpty)
        x = r("dec 3", "10:00 to 11:30"); XCTAssertEqual(x.time, HM(10, 0)); XCTAssertEqual(x.end, HM(11, 30))
        x = r("dec 3", "11:00-12:30"); XCTAssertEqual(x.time, HM(11, 0)); XCTAssertEqual(x.end, HM(12, 30))
        x = r("tonight", "7:00-9:00"); XCTAssertEqual(x.time, HM(19, 0)); XCTAssertEqual(x.end, HM(21, 0))
        XCTAssertEqual(r("dec 3", "2:30pm-4:00pm").end, HM(16, 0))
    }
    func testBareHourRightAfterADayWord() {
        var x = r("thurs 6"); XCTAssertEqual(ymd(x.day), "2026-12-03"); XCTAssertEqual(x.time, HM(18, 0)); XCTAssertFalse(x.flags.isEmpty, "6 is ambiguous and asked")
        x = r("sun 2"); XCTAssertEqual(x.time, HM(14, 0))
        x = r("game tonight 7"); XCTAssertEqual(x.time, HM(19, 0)); XCTAssertTrue(x.flags.isEmpty)
        XCTAssertNil(r("dec 3").time, "a month and day is a date")
        XCTAssertNil(r("fri 3rd").time)
    }
    func testTwoPossibleWeekdaysAsk() {
        let x = r("see the tower wed or thu")
        guard case .vagueDay(_, let c)? = x.flags.first else { return XCTFail("expected a question, got \(x.flags)") }
        XCTAssertEqual(c.count, 2); XCTAssertEqual(ymd(c[0].day), "2026-12-02"); XCTAssertEqual(ymd(c[1].day), "2026-12-03")
    }
    func testNumberHeavyNotesAreNotDates() {
        let notes = ["fix issue #12", "bump to python 3.12", "port 8080", "v1.4 release notes", "2 failing tests in auth", "room 3B key", "2 tabs to close", "ISBN 978-3-16-148410-0",
                     "call 555-1234", "order #4821", "cs2680 pset review", "$15.50 refund", "write 1500 words", "3 sections left", "chapter 5 outline", "buy 2 lbs of rice", "take 500mg ibuprofen",
                     "read pages 12-30", "section 4.2 notes", "version 2.0.1 changelog", "grade 8 science fair idea", "apt 3B laundry code 1234", "pick 3 numbers 7 11 23", "the 3 amigos",
                     "mile 26 pacing plan", "1 on 1 with sam notes", "top 10 podcasts", "learn 5 chords", "wifi password is 20262026", "locker 1530", "Hwy 101 exit 12", "iphone 15 pro case"]
        for s in notes {
            let x = r(s)
            XCTAssertNil(x.day, "'\(s)' was read as a date"); XCTAssertNil(x.time, "'\(s)' was read as a time")
        }
    }
}
