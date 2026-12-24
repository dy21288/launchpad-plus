import Foundation

/// 只在金额和两个币种都明确时查汇率。普通单位换算仍然离线。
struct CurrencyQuery {
    let amount: Double
    let from, to: String

    private static let codes = Set(Locale.Currency.isoCurrencies.map(\.identifier))
    private static let aliases = ["美元": "USD", "美金": "USD", "新币": "SGD", "新加坡元": "SGD",
                                  "人民币": "CNY", "rmb": "CNY", "港币": "HKD", "日元": "JPY",
                                  "欧元": "EUR", "英镑": "GBP"]
    private static let pattern = try! NSRegularExpression(
        pattern: #"^([+-]?[\d.,٫٬]+)\s*([a-z]{3}|[\p{Han}]{1,5})(?:\s+|\s*(?:to|in|→|->|=|换成|转成|转)\s*)([a-z]{3}|[\p{Han}]{1,5})$"#)

    init?(_ text: String) {
        guard text.count <= 60, let first = text.first, first.isNumber || "+-.,".contains(first) else { return nil }
        let s = searchFold(text) as NSString
        guard let m = Self.pattern.firstMatch(in: s as String, range: NSRange(location: 0, length: s.length)) else { return nil }
        func code(_ i: Int) -> String {
            let token = s.substring(with: m.range(at: i))
            return Self.aliases[token] ?? token.uppercased()
        }
        from = code(2)
        to = code(3)
        guard from != to, Self.codes.contains(from), Self.codes.contains(to),
              let n = Double(Calc.normalize(s.substring(with: m.range(at: 1)))), n.isFinite else { return nil }
        amount = n
    }
}

struct CurrencyTable: Decodable {
    struct Source: Decodable { let name: String }
    struct Conversions: Decodable { let conversionsByTo: [String: [String: Double]] }
    let source: Source
    let conversions: Conversions
    let createdAt, staleAt: Date

    func isCurrent(at now: Date) -> Bool { createdAt <= now && now < staleAt }

    func hit(_ query: CurrencyQuery, at now: Date = Date()) -> ConvertHit? {
        let byTarget = conversions.conversionsByTo
        guard isCurrent(at: now),
              let from = byTarget[query.from]?["USD"], from > 0, from.isFinite,
              let to = byTarget[query.to]?["USD"], to > 0, to.isFinite else { return nil }
        let value = query.amount * (to / from)
        guard value.isFinite else { return nil }
        let amount = Calc.format(query.amount, grouping: true)
        let time = DateFormatter.localizedString(from: createdAt, dateStyle: .short, timeStyle: .short)
        return ConvertHit(id: "fx-" + query.to, input: "\(amount) \(query.from) · \(source.name) · \(time)",
                          value: value, unit: query.to, isCurrency: true)
    }
}

/// 搜索框只需最近一次请求的结果。输入变化时复用取表任务，不向子进程传递任何搜索内容。
final class CurrencyService {
    private var table: CurrencyTable?
    private var retryAfter = Date.distantPast
    private var pending: ((CurrencyTable?) -> Void)?

    func fetch(_ completion: @escaping (CurrencyTable?) -> Void) {
        if let table, table.isCurrent(at: Date()) { completion(table); return }
        if Date() < retryAfter { completion(nil); return }
        let loading = pending != nil
        pending = completion
        guard !loading else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let rates = Self.load()
            DispatchQueue.main.async {
                self.table = rates
                if rates == nil { self.retryAfter = Date().addingTimeInterval(30) }
                let deliver = self.pending
                self.pending = nil
                deliver?(rates)
            }
        }
    }

    private static func load() -> CurrencyTable? {
        guard let exe = Bundle.main.executableURL else { return nil }
        let process = Process(), output = Pipe()
        process.executableURL = exe.deletingLastPathComponent().appendingPathComponent("FetchRates")
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let table = try? JSONDecoder().decode(CurrencyTable.self, from: data),
              table.isCurrent(at: Date()) else { return nil }
        return table
    }
}
