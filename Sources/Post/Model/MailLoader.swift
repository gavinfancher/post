import Foundation
import PostKit

/// Loads each account's recent mail ahead of time (`cache.loadDays`), and says how far along it is.
/// One download per account, newest first. What's done is remembered in the cache, so quitting halfway
/// or going offline only pauses it.
@MainActor @Observable
final class MailLoader {
    struct Progress: Equatable { var done: Int; var total: Int }

    private(set) var progress: [String: Progress] = [:]
    /// The last download stopped because the cache was nearly full.
    private(set) var full = false

    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var again: Set<String> = []
    @ObservationIgnored private var retryAt: [String: Date] = [:]
    /// Raised by `stop`, so a download that was cancelled can't touch what its replacement is doing.
    @ObservationIgnored private var run = 0

    /// Every account together, or nil when nothing is loading.
    var overall: Progress? {
        guard !progress.isEmpty else { return nil }
        return Progress(done: progress.values.reduce(0) { $0 + $1.done }, total: progress.values.reduce(0) { $0 + $1.total })
    }

    /// Loads what's missing for an account. While it's already loading, it goes once more afterwards, for
    /// mail that arrived meanwhile.
    func load(_ account: String, from service: MailService, into cache: MailCache, days: Int, concurrency: Int,
              finished: @escaping @MainActor () -> Void) {
        guard days > 0 else { return }
        guard tasks[account] == nil else { again.insert(account); return }
        if let t = retryAt[account], t > Date() { return }
        let run = self.run
        tasks[account] = Task(priority: .utility) { [weak self] in
            repeat {
                self?.again.remove(account)
                await self?.once(account, service, cache, days, concurrency, run)
            } while !Task.isCancelled && self?.again.contains(account) == true
            guard let self, self.run == run else { return }
            self.tasks[account] = nil
            // The count covers every account, so one that's finished stays in it until they all are.
            if self.tasks.isEmpty { self.progress = [:] }
            finished()
        }
    }

    /// Whether an account's last download failed and is due another go.
    func wantsRetry(_ account: String) -> Bool { retryAt[account].map { $0 <= Date() } ?? false }

    func stop(_ account: String? = nil) {
        if let account {
            tasks.removeValue(forKey: account)?.cancel()
            progress[account] = nil
            retryAt[account] = nil
            again.remove(account)
            return
        }
        run += 1
        tasks.values.forEach { $0.cancel() }
        tasks = [:]; progress = [:]; again = []; retryAt = [:]
        full = false
    }

    private func once(_ account: String, _ s: MailService, _ cache: MailCache, _ days: Int, _ concurrency: Int, _ run: Int) async {
        let started = Date()
        let since = Calendar.current.startOfDay(for: started).addingTimeInterval(-Double(days) * 86_400)
        // "from until": this stretch is all here already, so only look at what came after it (and two days
        // before, for mail that was slow to arrive).
        let key = "loaded:\(account)"
        let covered = await cache.meta(key)?.split(separator: " ").compactMap { Double($0) } ?? []
        let isCovered = covered.count == 2 && covered[0] <= since.timeIntervalSince1970
        let from = isCovered ? max(since, Date(timeIntervalSince1970: covered[1] - 2 * 86_400)) : since
        do {
            let d = try await MailSync.download(s, cache: cache, account: account, since: from, concurrency: concurrency,
                                                rowsNeverChange: s is MessageModeService) { [weak self] d in
                await self?.note(account, d, run)
            }
            guard self.run == run, !Task.isCancelled else { return }
            full = d.full
            retryAt[account] = d.failed > 0 ? started.addingTimeInterval(120) : nil
            if d.complete {
                await cache.setMeta(key, "\(isCovered ? covered[0] : since.timeIntervalSince1970) \(started.timeIntervalSince1970)")
            }
        } catch {
            guard self.run == run, !GmailError.isCancelled(error) else { return }
            retryAt[account] = Date().addingTimeInterval(60)
        }
    }

    /// A handful of new emails isn't worth a progress bar.
    private func note(_ account: String, _ d: MailSync.Download, _ run: Int) {
        guard self.run == run, !Task.isCancelled else { return }
        guard progress[account] != nil || d.total - d.done > 20 else { return }
        progress[account] = Progress(done: d.done, total: d.total)
    }
}
