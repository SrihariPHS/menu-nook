import Foundation

/// Local, bounded arithmetic for the notch search field. Never evaluate arbitrary code.
public enum QuickAnswer {
    public static func result(_ query: String) -> String? {
        guard query.utf8.count <= 160 else { return nil }
        let text = query.lowercased().replacingOccurrences(of: "−", with: "-")
        let parts = text.components(separatedBy: " to ")
        if parts.count == 2 {
            let target = parts[1].trimmingCharacters(in: .whitespaces)
            let source = String(parts[0].reversed().prefix { $0.isLetter }.reversed())
            guard !source.isEmpty, let value = Double(parts[0].dropLast(source.count).trimmingCharacters(in: .whitespaces)) else { return nil }
            let converted: Double
            switch (source, target) {
            case ("c", "f"): converted = value * 1.8 + 32
            case ("f", "c"): converted = (value - 32) / 1.8
            default:
                guard let group = units.first(where: { $0[source] != nil && $0[target] != nil }),
                      let from = group[source], let to = group[target] else { return nil }
                converted = value * from / to
            }
            return format(converted).map { $0 + " " + (["c", "f"].contains(target) ? "°" + target.uppercased() : target) }
        }
        var parser = Parser(chars: Array(text))
        guard let value = parser.expression(), parser.peek() == nil, parser.operated else { return nil }
        return format(value)
    }

    private static let units: [[String: Double]] = [
        ["km": 1000, "m": 1, "cm": 0.01, "mm": 0.001, "mi": 1609.344, "ft": 0.3048, "in": 0.0254],
        ["g": 1, "kg": 1000, "lb": 453.59237, "oz": 28.349523125],
        ["s": 1, "min": 60, "h": 3600, "day": 86400],
        ["ml": 1, "l": 1000]
    ]

    private static func format(_ value: Double) -> String? {
        guard value.isFinite else { return nil }
        return value == 0 ? "0" : String(format: "%.12g", value)
    }

    private struct Parser {
        let chars: [Character]
        var index = 0
        var operated = false

        mutating func peek() -> Character? {
            while index < chars.count && chars[index].isWhitespace { index += 1 }
            return index < chars.count ? chars[index] : nil
        }

        mutating func expression(_ minimum: Int = 0) -> Double? {
            guard let first = peek() else { return nil }
            let negative = first == "-"
            if negative { index += 1 }
            var value: Double
            if peek() == "(" {
                index += 1
                guard let inner = expression(), peek() == ")" else { return nil }
                index += 1
                value = inner
            } else {
                let start = index
                while index < chars.count && (chars[index].isNumber || chars[index] == ".") { index += 1 }
                guard let number = Double(String(chars[start..<index])) else { return nil }
                value = number
            }
            if negative { value = -value }
            if peek() == "%" { index += 1; operated = true; value /= 100 }
            while let op = peek(), "+-*/×÷".contains(op) {
                let priority = "+-".contains(op) ? 1 : 2
                if priority < minimum { break }
                index += 1
                operated = true
                guard let rhs = expression(priority + 1) else { return nil }
                switch op {
                case "+": value += rhs
                case "-": value -= rhs
                case "*", "×": value *= rhs
                default: value /= rhs
                }
            }
            return value
        }
    }
}
