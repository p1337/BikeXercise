import Foundation

/// Calendar-only date: storage has no time zone or invented month/day.
struct RiderBirthDate: Codable, Equatable {
    let year: Int
    let month: Int
    let day: Int

    private static var utcGregorian: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }

    var dateUTC: Date? {
        guard (1900...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        let c = Self.utcGregorian
        guard let date = c.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        let parts = c.dateComponents([.year, .month, .day], from: date)
        guard parts.year == year, parts.month == month, parts.day == day else { return nil }
        return date
    }

    func isValid(on today: RiderBirthDate) -> Bool {
        guard let date = dateUTC, let limit = today.dateUTC else { return false }
        return date <= limit
    }

    static func localDay(_ date: Date = Date(), timeZone: TimeZone = .current) -> RiderBirthDate {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        let p = c.dateComponents([.year, .month, .day], from: date)
        return RiderBirthDate(year: p.year ?? 0, month: p.month ?? 0, day: p.day ?? 0)
    }

    var germanLabel: String { String(format: "%02d.%02d.%04d", day, month, year) }
}

enum RiderProfileInputField: String, CaseIterable {
    case name, weight, height, birthDate, ftp, restingHeartRate, maximumHeartRate, equipment
}

struct RiderProfileInputError: LocalizedError, Equatable {
    let field: RiderProfileInputField
    let message: String
    var errorDescription: String? { message }
}

/// Validates only explicit inputs; empty optional values are nil, never zero.
/// No grouping separators, exponent notation, or silently normalized dates.
enum RiderProfileInputCore {
    private static func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func decimal(_ raw: String, field: RiderProfileInputField, label: String, unit: String,
                        range: ClosedRange<Double>) throws -> Double? {
        let text = clean(raw)
        guard !text.isEmpty else { return nil }
        guard text.range(of: #"^[0-9]+([.,][0-9]+)?$"#, options: .regularExpression) != nil,
              let value = Double(text.replacingOccurrences(of: ",", with: ".")),
              value.isFinite, range.contains(value) else {
            throw RiderProfileInputError(field: field, message: "\(label): Bitte eine Zahl von \(range.lowerBound.formatted()) bis \(range.upperBound.formatted()) \(unit) eingeben (z. B. mit Dezimalkomma).")
        }
        return value
    }

    static func integer(_ raw: String, field: RiderProfileInputField, label: String, unit: String,
                        range: ClosedRange<Int>) throws -> Int? {
        let text = clean(raw)
        guard !text.isEmpty else { return nil }
        guard text.range(of: #"^[0-9]+$"#, options: .regularExpression) != nil,
              let value = Int(text), range.contains(value) else {
            throw RiderProfileInputError(field: field, message: "\(label): Bitte eine ganze Zahl von \(range.lowerBound) bis \(range.upperBound) \(unit) eingeben.")
        }
        return value
    }

    static func validateName(_ raw: String) throws -> String {
        let value = clean(raw)
        guard value.count <= 80 else { throw RiderProfileInputError(field: .name, message: "Name: maximal 80 Zeichen.") }
        return value
    }

    static func validateBirth(date: RiderBirthDate?, legacyYear: Int?, today: RiderBirthDate) throws {
        guard today.dateUTC != nil else {
            throw RiderProfileInputError(field: .birthDate, message: "Geburtsdatum: Systemdatum ungültig.")
        }
        if let legacyYear, !(1900...today.year).contains(legacyYear) {
            throw RiderProfileInputError(field: .birthDate, message: "Geburtsjahr: vierstellig von 1900 bis \(today.year).")
        }
        if let date, !date.isValid(on: today) || (legacyYear != nil && legacyYear != date.year) {
            throw RiderProfileInputError(field: .birthDate, message: "Geburtsdatum: gültiges Datum ab 01.01.1900 bis heute wählen.")
        }
    }

    static func validateHeartRates(resting: Int?, maximum: Int?) throws {
        if let resting, let maximum, resting >= maximum {
            throw RiderProfileInputError(field: .maximumHeartRate, message: "Maximalpuls muss größer als der Ruhepuls sein.")
        }
    }
}
