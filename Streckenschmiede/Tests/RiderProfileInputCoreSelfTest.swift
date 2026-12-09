import Foundation

@main struct RiderProfileInputCoreSelfTest {
    static func main() throws {
        var count = 0
        func check(_ condition: Bool, _ label: String) {
            precondition(condition, label)
            count += 1
        }
        func fails(_ field: RiderProfileInputField, _ block: () throws -> Void) {
            do { try block(); preconditionFailure("accepted invalid \(field)") }
            catch let e as RiderProfileInputError { check(e.field == field && !e.message.isEmpty, "wrong error field") }
            catch { preconditionFailure("unexpected \(error)") }
        }
        let today = RiderBirthDate(year: 2026, month: 12, day: 9)
        for year in 1900...2026 {
            for month in 0...13 {
                for day in 0...32 {
                    let d = RiderBirthDate(year: year, month: month, day: day)
                    let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
                    let days = [31, leap ? 29 : 28,31,30,31,30,31,31,30,31,30,31]
                    let valid = (1...12).contains(month) && day >= 1 && day <= days[month-1] && (year < 2026 || month < 12 || day <= 9)
                    check(d.isValid(on: today) == valid, "calendar \(year)-\(month)-\(day)")
                }
            }
        }
        for year in [Int.min, 1899, 2027, Int.max] {
            check(!RiderBirthDate(year: year, month: 1, day: 1).isValid(on: today), "invalid year")
        }
        let leap = RiderBirthDate(year: 2000, month: 2, day: 29)
        let encoded = try JSONEncoder().encode(leap)
        check(try JSONDecoder().decode(RiderBirthDate.self, from: encoded) == leap, "date roundtrip")
        check(leap.germanLabel == "29.02.2000", "display")
        let time = Date(timeIntervalSince1970: 0)
        check(RiderBirthDate.localDay(time, timeZone: TimeZone(secondsFromGMT: -3600)!) == RiderBirthDate(year: 1969, month: 12, day: 31), "local day west")
        check(RiderBirthDate.localDay(time, timeZone: TimeZone(secondsFromGMT: 3600)!) == RiderBirthDate(year: 1970, month: 1, day: 1), "local day east")
        try RiderProfileInputCore.validateBirth(date: nil, legacyYear: 1992, today: today); count += 1
        try RiderProfileInputCore.validateBirth(date: nil, legacyYear: nil, today: today); count += 1
        try RiderProfileInputCore.validateBirth(date: leap, legacyYear: 2000, today: today); count += 1
        fails(.birthDate) { try RiderProfileInputCore.validateBirth(date: nil, legacyYear: 87, today: today) }
        fails(.birthDate) { try RiderProfileInputCore.validateBirth(date: leap, legacyYear: 2001, today: today) }
        fails(.birthDate) { try RiderProfileInputCore.validateBirth(date: RiderBirthDate(year: 2026, month: 12, day: 10), legacyYear: nil, today: today) }
        for (raw,expected) in [("",nil),(" \n",nil),("20",20.0),("250",250.0),("75,5",75.5),("75.5",75.5)] as [(String,Double?)] {
            check(try RiderProfileInputCore.decimal(raw, field: .weight, label: "Gewicht", unit: "kg", range: 20...250) == expected, "decimal \(raw)")
        }
        for s in ["19.99","250.01","NaN","inf","1e2","1,2.3","1 00","-100","75,","75kg","２５"] {
            fails(.weight) { _ = try RiderProfileInputCore.decimal(s, field: .weight, label: "Gewicht", unit: "kg", range: 20...250) }
        }
        for (raw,expected) in [("",nil),("1",1),("1500",1500)] as [(String,Int?)] {
            check(try RiderProfileInputCore.integer(raw, field: .ftp, label: "FTP", unit: "W", range: 1...1500) == expected, "integer \(raw)")
        }
        for s in ["0","1501","2.5","2,5","1e2","-1",String(repeating:"9",count:100)] {
            fails(.ftp) { _ = try RiderProfileInputCore.integer(s, field: .ftp, label: "FTP", unit: "W", range: 1...1500) }
        }
        fails(.name) { _ = try RiderProfileInputCore.validateName(String(repeating:"a",count:81)) }
        check(try RiderProfileInputCore.validateName("  Test ") == "Test", "name trim")
        try RiderProfileInputCore.validateHeartRates(resting: nil, maximum: 100); count += 1
        try RiderProfileInputCore.validateHeartRates(resting: 50, maximum: 150); count += 1
        fails(.maximumHeartRate) { try RiderProfileInputCore.validateHeartRates(resting: 100, maximum: 100) }
        fails(.maximumHeartRate) { try RiderProfileInputCore.validateHeartRates(resting: 101, maximum: 100) }
        print("\(count)/\(count) RiderProfile date and field validation assertions passed")
    }
}
