import Foundation

/// Merging several accounts' pages into one list, and loading a stretch of mail ahead of time. No UI, so
/// both are tested against the demo mailbox.
extension MailSync {
    /// Splits rows from several accounts into the ones that can be shown and the ones that must wait.
    ///
    /// Each account loads a page at a time, and a busy account's page reaches back days while a quiet one's
    /// reaches back months. `ends` is the oldest date loaded so far for each account that has more. Older
    /// than the newest of those, some account's mail is missing, so showing the rest would leave a hole in
    /// the list that looks like there was no mail. Those rows wait until the account behind has caught up.
    public static func merge(_ rows: [ThreadSummary], ends: [String: Date]) -> (shown: [ThreadSummary], waiting: [ThreadSummary]) {
        // Mail arriving between two pages pushes a row onto both: it's still one row.
        var seen = Set<ThreadKey>()
        let sorted = rows.filter { seen.insert($0.key).inserted }.sorted { $0.date > $1.date }
        guard let edge = ends.values.max() else { return (sorted, []) }
        let cut = sorted.firstIndex { $0.date < edge } ?? sorted.count
        return (Array(sorted[..<cut]), Array(sorted[cut...]))
    }

    /// The accounts to load next: the ones whose loaded mail ends soonest, which hold the list back.
    public static func behind(_ ends: [String: Date]) -> [String] {
        guard let edge = ends.values.max() else { return [] }
        return ends.filter { $0.value == edge }.map(\.key).sorted()
    }

    public struct Download: Sendable, Equatable {
        /// Emails (or conversations) in the period, and how many of them are on this Mac.
        public var total = 0
        public var done = 0
        /// Some couldn't be fetched; worth another go later.
        public var failed = 0
        /// Stopped early because the cache is nearly full.
        public var full = false
        public var complete: Bool { !full && failed == 0 && done == total }
    }

    /// Downloads every email since a date into the cache, newest first, skipping what's already there, so
    /// it can stop at any point and carry on later. Costs one list request per 500 emails plus one per
    /// email that's missing.
    ///
    /// `rowsNeverChange`: each row is a single email (MessageModeService), so having it at all is enough.
    /// A conversation is fetched again when its history id has moved.
    public static func download(_ s: MailService, cache: MailCache, account: String, since: Date, concurrency: Int,
                                rowsNeverChange: Bool, progress: @Sendable (Download) async -> Void) async throws -> Download {
        var refs: [GmailThreadRef] = []
        var token: String?
        repeat {
            try Task.checkCancellation()
            let page = try await s.listThreads(labelIds: [], query: "after:\(Int(since.timeIntervalSince1970)) -in:spam -in:trash",
                                               pageToken: token, max: 500)
            refs += page.threads ?? []
            token = page.nextPageToken
        } while token != nil

        let have = await cache.withMessages(account: account, threads: refs.map(\.id))
        let known = rowsNeverChange ? [:] : await cache.histories(account: account, ids: refs.map(\.id))
        let missing = refs.filter { r in
            !have.contains(r.id) || (!rowsNeverChange && known[r.id] != r.historyId)
        }
        var state = Download(total: refs.count, done: refs.count - missing.count)
        await progress(state)

        for chunk in missing.chunked(24) {
            try Task.checkCancellation()
            if await cache.isNearlyFull() { state.full = true; break }
            let got = await boundedMap(Array(chunk), limit: concurrency) { ref -> Result<GmailThread, Error> in
                do { return .success(try await s.thread(id: ref.id, format: .full)) } catch { return .failure(error) }
            }
            try Task.checkCancellation()
            var rows: [(ThreadSummary, String?)] = []
            var messages: [GmailMessage] = []
            var firstError: Error?
            for r in got {
                switch r {
                case .success(let t):
                    state.done += 1
                    messages += t.messages ?? []
                    if let row = MessageParser.summary(t, accountId: account) { rows.append((row, t.historyId)) }
                case .failure(GmailError.http(404, _)): state.total -= 1 // deleted since it was listed
                case .failure(let e): firstError = firstError ?? e; state.failed += 1
                }
            }
            await cache.putSummaries(account: account, rows)
            await cache.putMessages(account: account, messages, asOld: true)
            await progress(state)
            // Offline, signed out or refused outright: stop here rather than try the rest one by one.
            if let e = firstError, GmailError.isOffline(e) || GmailError.isSignInEnded(e) || rows.isEmpty { throw e }
        }
        return state
    }
}
