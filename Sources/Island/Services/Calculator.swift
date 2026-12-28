import Foundation

/// A small, safe arithmetic evaluator for the search field: + − × ÷ ^ %, parentheses,
/// unary minus, decimals, pi and e. (NSExpression raises Objective-C exceptions on bad
/// input, which Swift can't catch, so it isn't used.)
enum Calculator {
    static func evaluate(_ input: String) -> Double? {
        let text = input
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: ",", with: "")
            .lowercased()
        // Require an operator so a bare number or a word isn't treated as a sum.
        guard text.contains(where: { "+-*/^%()".contains($0) }) || text.contains("pi") else { return nil }
        var parser = Parser(Array(text.filter { !$0.isWhitespace }))
        guard let value = parser.expression(), parser.atEnd, value.isFinite else { return nil }
        return value
    }

    static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int64(value))
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumSignificantDigits = 12
        formatter.usesGroupingSeparator = false
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private struct Parser {
        let chars: [Character]
        var index = 0

        init(_ chars: [Character]) { self.chars = chars }

        var atEnd: Bool { index >= chars.count }

        mutating func peek() -> Character? { atEnd ? nil : chars[index] }

        mutating func expression() -> Double? {
            guard var value = term() else { return nil }
            while let op = peek(), op == "+" || op == "-" {
                index += 1
                guard let rhs = term() else { return nil }
                value = op == "+" ? value + rhs : value - rhs
            }
            return value
        }

        mutating func term() -> Double? {
            guard var value = power() else { return nil }
            while let op = peek(), op == "*" || op == "/" || op == "%" {
                index += 1
                guard let rhs = power() else { return nil }
                switch op {
                case "*": value *= rhs
                case "/": value /= rhs
                default: value = value.truncatingRemainder(dividingBy: rhs)
                }
            }
            return value
        }

        mutating func power() -> Double? {
            guard let base = unary() else { return nil }
            if peek() == "^" {
                index += 1
                guard let exponent = power() else { return nil }   // right-associative
                return pow(base, exponent)
            }
            return base
        }

        mutating func unary() -> Double? {
            if peek() == "-" {
                index += 1
                return unary().map { -$0 }
            }
            if peek() == "+" {
                index += 1
                return unary()
            }
            return primary()
        }

        mutating func primary() -> Double? {
            if peek() == "(" {
                index += 1
                guard let value = expression(), peek() == ")" else { return nil }
                index += 1
                return value
            }
            if matchWord("pi") { return .pi }
            if matchWord("e") { return M_E }
            let start = index
            while let c = peek(), c.isNumber || c == "." { index += 1 }
            guard index > start else { return nil }
            return Double(String(chars[start..<index]))
        }

        mutating func matchWord(_ word: String) -> Bool {
            let w = Array(word)
            guard index + w.count <= chars.count, Array(chars[index..<index + w.count]) == w else { return false }
            index += w.count
            return true
        }
    }
}
