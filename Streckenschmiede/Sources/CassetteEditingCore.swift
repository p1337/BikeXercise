import Foundation

enum CassetteEditingCore {
    static func teeth(_ text: String) -> Int? {
        guard let n = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), (8...100).contains(n) else { return nil }
        return n
    }

    static func bounds(_ values: [String], at index: Int) -> ClosedRange<Int>? {
        guard values.indices.contains(index) else { return nil }
        var lower = 8, upper = 100
        if index > 0 {
            guard let previous = teeth(values[index - 1]) else { return nil }
            upper = previous - 1
        }
        if index + 1 < values.count {
            guard let next = teeth(values[index + 1]) else { return nil }
            lower = next + 1
        }
        guard lower <= upper else { return nil }
        return lower...upper
    }

    static func step(_ values: [String], at index: Int, by delta: Int) -> String? {
        guard delta == -1 || delta == 1, values.indices.contains(index),
              let current = teeth(values[index]), let range = bounds(values, at: index),
              range.contains(current + delta) else { return nil }
        return String(current + delta)
    }
}

extension CassetteEditingCore {
    static func insertionRange(_ values: [String], at index: Int, countRange: ClosedRange<Int>) -> ClosedRange<Int>? {
        guard countRange.contains(values.count), values.count < countRange.upperBound,
              (0...values.count).contains(index) else { return nil }
        let parsed = values.compactMap(teeth)
        guard parsed.count == values.count,
              zip(parsed, parsed.dropFirst()).allSatisfy({ $0.0 > $0.1 }) else { return nil }
        let lower = index == values.count ? 8 : parsed[index] + 1
        let upper = index == 0 ? 100 : parsed[index - 1] - 1
        return lower <= upper ? lower...upper : nil
    }

    static func inserting(_ values: [String], at index: Int, countRange: ClosedRange<Int>) -> [String]? {
        guard let range = insertionRange(values, at: index, countRange: countRange) else { return nil }
        var result = values
        result.insert(String(range.lowerBound + (range.upperBound - range.lowerBound) / 2), at: index)
        return result
    }

    static func removing(_ values: [String], at index: Int, countRange: ClosedRange<Int>) -> [String]? {
        guard countRange.contains(values.count), values.count > countRange.lowerBound,
              values.indices.contains(index) else { return nil }
        var result = values
        result.remove(at: index)
        return result
    }
}
