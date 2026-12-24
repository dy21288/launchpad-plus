// 单独的进程，系统私有框架缺失或 ABI 改变也不影响启动台。只取整张表，不接收查询或金额。
import Foundation
import StocksKit

@main struct FetchRates {
    static func main() async {
        alarm(15)
        let service = StockService.shared
        for policy in [StockService.CachePolicy.cachedOnly, .ignoreCache] {
            guard let table = try? await service.fetchCurrencyConversions(cachePolicy: policy, timeout: .seconds(6)),
                  table.createdAt <= Date(), Date() < table.staleAt,
                  let data = try? JSONEncoder().encode(table) else { continue }
            FileHandle.standardOutput.write(data)
            return
        }
        exit(1)
    }
}
