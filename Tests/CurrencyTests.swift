import Foundation

@main struct CurrencyTests {
    static func main() {
        // 固定样本，仅验证算法，不依赖当天的报价。
        let fixture = #"{"createdAt":100,"staleAt":200,"source":{"name":"Test"},"conversions":{"conversionsByTo":{"USD":{"USD":1},"SGD":{"USD":1.25},"CNY":{"USD":7},"JPY":{"USD":0}}}}"#
        let table = try! JSONDecoder().decode(CurrencyTable.self, from: Data(fixture.utf8))
        let now = Date(timeIntervalSinceReferenceDate: 150)
        let q = CurrencyQuery("100 usd sgd")!
        for s in ["100 usd sgd", "100USD to SGD", "100 USD in sgd", "１００美元转新加坡元", "100美金 换成 新币", "100usd→sgd"] {
            let hit = table.hit(CurrencyQuery(s)!, at: now)!
            precondition(hit.withUnit == "125 SGD" && hit.isCurrency && hit.input.contains("Test"), s)
        }
        precondition(table.hit(CurrencyQuery("125 sgd usd")!, at: now)?.value == 100)
        precondition(table.hit(CurrencyQuery("125 sgd rmb")!, at: now)?.value == 700)
        precondition(table.hit(CurrencyQuery("0 usd sgd")!, at: now)?.value == 0)
        precondition(table.hit(CurrencyQuery("1 usd jpy")!, at: now) == nil)
        precondition(table.hit(CurrencyQuery("1 usd eur")!, at: now) == nil)
        precondition(table.hit(q, at: table.staleAt) == nil && table.hit(q, at: .distantPast) == nil)
        precondition(table.hit(q, at: table.createdAt) != nil)
        for s in ["100 usd", "100 usd sg", "100 usd usd", "100 xyz sgd", "100 usd sgd abc", "5km to mi", "1+2", ""] {
            precondition(CurrencyQuery(s) == nil, s)
        }
        precondition(Calc.evaluate("100 * 2")?.value == 200)
        precondition(Convert.evaluate("5 km to mi").first?.id == "mi")
        print("PASS currency parsing, conversion, freshness, invalid rates, calculator and units")
        let live = CommandLine.arguments.contains("--live")
        let service = CurrencyService()
        service.fetch { _ in fatalError("Superseded request should not deliver") }
        service.fetch { result in
            if live {
                guard let table = result, let hit = table.hit(q) else { fatalError("No fresh StocksKit result") }
                print("PASS",hit.input,"≈",hit.display, "expires",table.staleAt)
            } else {
                precondition(result == nil)
                print("PASS missing helper")
            }
            var immediate = false
            service.fetch { next in
                precondition(next?.createdAt == result?.createdAt)
                immediate = true
            }
            precondition(immediate)
            print("PASS coalescing and memory cache / retry cooldown")
            exit(0)
        }
        alarm(20)
        dispatchMain()
    }
}
