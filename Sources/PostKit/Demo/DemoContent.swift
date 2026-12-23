import Foundation

extension DemoMailService {
    /// Builds the demo mailboxes. Every name, address and company is made up.
    struct Builder {
        let me: String
        let now = Date()

        struct Built {
            var messages: [GmailMessage] = []
            var labels: [GmailLabel] = []
            var attachments: [String: Data] = [:]
            var drafts: [(String, String)] = []
        }

        struct File { var name: String; var mime: String; var data: Data }

        func label(_ id: String, _ name: String, _ bg: String) -> GmailLabel {
            GmailLabel(id: id, name: name, type: "user", labelListVisibility: "labelShow",
                       color: GmailLabelColor(textColor: "#ffffff", backgroundColor: bg))
        }

        // swiftlint:disable:next function_parameter_count
        func message(_ b: inout Built, id: String, thread: String, from: String, to: String, cc: String? = nil,
                     subject: String, minutesAgo: Double, labels: [String], text: String? = nil, html: String? = nil,
                     files: [File] = [], extra: [GmailHeader] = [], auth: String = "pass") {
            let date = now.addingTimeInterval(-minutesAgo * 60)
            let domain = MailAddress.parse(from)?.domain ?? ""
            var headers = [
                GmailHeader("From", from), GmailHeader("To", to), GmailHeader("Subject", subject),
                GmailHeader("Date", MessageBuilder.rfc2822(date)),
                GmailHeader("Message-ID", "<\(id)@demo.post>"),
                GmailHeader("Authentication-Results",
                            "mx.google.com; dkim=\(auth == "pass" ? "pass" : "none") header.i=@\(domain); spf=\(auth) smtp.mailfrom=\(domain); dmarc=\(auth) header.from=\(domain)"),
            ]
            if let cc { headers.append(GmailHeader("Cc", cc)) }
            headers += extra

            func part(_ pid: String, _ mime: String, _ body: String) -> GmailMessagePart {
                GmailMessagePart(partId: pid, mimeType: mime, filename: "",
                                 headers: [GmailHeader("Content-Type", "\(mime); charset=\"UTF-8\"")],
                                 body: GmailPartBody(size: body.utf8.count, data: Data(body.utf8).base64URLEncodedString()))
            }
            var bodyParts: [GmailMessagePart] = []
            if let text { bodyParts.append(part("0.0", "text/plain", text)) }
            if let html { bodyParts.append(part("0.1", "text/html", html)) }
            var top: GmailMessagePart
            if bodyParts.count == 1 { top = bodyParts[0] }
            else { top = GmailMessagePart(partId: "0", mimeType: "multipart/alternative", filename: "", body: GmailPartBody(size: 0), parts: bodyParts) }

            if !files.isEmpty {
                var parts = [top]
                for (i, f) in files.enumerated() {
                    let attId = "att-\(id)-\(i)"
                    b.attachments[attId] = f.data
                    parts.append(GmailMessagePart(
                        partId: "\(i + 1)", mimeType: f.mime, filename: f.name,
                        headers: [GmailHeader("Content-Disposition", "attachment; filename=\"\(f.name)\"")],
                        body: GmailPartBody(attachmentId: attId, size: f.data.count)))
                }
                top = GmailMessagePart(partId: "", mimeType: "multipart/mixed", filename: "", body: GmailPartBody(size: 0), parts: parts)
                headers.append(GmailHeader("Content-Type", "multipart/mixed; boundary=\"demo\""))
            }
            top.headers = (top.headers ?? []) + headers

            let snippetSource = text ?? html.map(HTMLText.toPlainText) ?? ""
            let snippet = snippetSource.replacingOccurrences(of: "\n", with: " ").prefix(160)
            b.messages.append(GmailMessage(
                id: id, threadId: thread, labelIds: labels, snippet: HTMLText.escape(String(snippet)),
                historyId: "1000", internalDate: String(Int(date.timeIntervalSince1970 * 1000)),
                payload: top, sizeEstimate: (text?.utf8.count ?? 0) + (html?.utf8.count ?? 0) + files.reduce(0) { $0 + $1.data.count }
            ))
        }

        func personal() -> Built {
            var b = Built()
            b.labels = [
                label("Label_1", "org/homelab", "#16a766"),
                label("Label_5", "org/homelab/ghaction", "#16a766"),
                label("Label_6", "org/homelab/alerts", "#16a766"),
                label("Label_7", "org", "#16a766"),
                label("Label_2", "receipts", "#a479e2"),
                label("Label_3", "newsletters", "#3c78d8"),
                label("Label_4", "career", "#e66550"),
            ]
            let me = "Alex Morgan <\(self.me)>"

            message(&b, id: "p1", thread: "tp1", from: "lab alerts <alerts@lab.example.com>", to: me,
                    subject: "[warning] disk usage above 85% on pve1", minutesAgo: 12,
                    labels: ["INBOX", "UNREAD", "Label_1", "IMPORTANT"],
                    text: """
                    Alert: DiskUsageHigh
                    Host: pve1 (10.0.10.2)
                    Volume: local-lvm
                    Used: 86.4% (412 GiB of 477 GiB)
                    Since: 09:41 local time

                    Biggest consumers:
                      vm-104-disk-0   128 GiB   (postgres)
                      vm-110-disk-0    96 GiB   (k3s-worker-2)
                      backups          74 GiB

                    Runbook: https://docs.lab.example.com/runbooks/disk-usage?utm_source=alertmanager&utm_medium=email

                    You're getting this because you're on the homelab on-call list.
                    """)

            message(&b, id: "p2", thread: "tp2", from: "The Weekly Byte <hello@news.weeklybyte.example>", to: me,
                    subject: "Issue #212: the quiet joy of boring infrastructure", minutesAgo: 95,
                    labels: ["INBOX", "UNREAD", "Label_3", "CATEGORY_UPDATES"],
                    html: """
                    <html><head><style>.wrap{max-width:600px;margin:0 auto;font-family:Georgia,serif}.btn{display:inline-block;padding:10px 18px;background:#1f6feb;color:#fff;border-radius:6px;text-decoration:none}</style></head>
                    <body><div class="wrap">
                    <img src="https://img.weeklybyte.example/header.png" width="600" height="160" alt="The Weekly Byte">
                    <h1 style="font-size:26px">The quiet joy of boring infrastructure</h1>
                    <p>This week: why the best on-call rotation is the one nobody talks about, a short guide to reading
                    <code>iostat</code> without panicking, and three reader homelabs.</p>
                    <p><a class="btn" href="https://weeklybyte.example/212?utm_source=newsletter&utm_medium=email&utm_campaign=212&mc_eid=4f2a9">Read the issue</a></p>
                    <h2 style="font-size:18px">Reader homelabs</h2>
                    <p><img src="https://img.weeklybyte.example/labs.jpg" width="560" alt="three small servers on a shelf"></p>
                    <p>Have a setup to share? <a href="https://weeklybyte.list-manage.com/track/click?u=9a1&id=77&e=4f2a9">Send us a photo</a>.</p>
                    <p style="font-size:12px;color:#888">You signed up at weeklybyte.example.
                    <a href="https://weeklybyte.example/unsubscribe?u=9a1&fbclid=IwAR0abc">Unsubscribe</a></p>
                    <img src="https://weeklybyte.list-manage.com/track/open.php?u=9a1&id=77&e=4f2a9" width="1" height="1" alt="">
                    <img src="https://open.mailstat.example/o.gif?m=212" style="width:1px;height:1px;display:none">
                    </div></body></html>
                    """,
                    extra: [GmailHeader("List-Unsubscribe", "<mailto:unsubscribe@news.weeklybyte.example?subject=unsubscribe>, <https://weeklybyte.example/unsub/one-click/4f2a9>"),
                            GmailHeader("List-Unsubscribe-Post", "List-Unsubscribe=One-Click")])

            message(&b, id: "p3a", thread: "tp3", from: "Sam Rivera <sam.rivera@example.net>", to: me,
                    cc: "Jordan Lee <jordan@example.org>",
                    subject: "Saturday hike?", minutesAgo: 60 * 26, labels: ["INBOX"],
                    text: """
                    Hey! Forecast looks clear for Saturday. Thinking the ridge loop, about 9 miles, start at 8.

                    I can drive. Who's in?

                    Sam
                    """)
            message(&b, id: "p3b", thread: "tp3", from: me, to: "Sam Rivera <sam.rivera@example.net>",
                    cc: "Jordan Lee <jordan@example.org>",
                    subject: "Re: Saturday hike?", minutesAgo: 60 * 25, labels: ["SENT"],
                    text: """
                    I'm in. I'll bring the water filter and snacks. 8 works.

                    On Tue, Sam Rivera <sam.rivera@example.net> wrote:
                    > Hey! Forecast looks clear for Saturday. Thinking the ridge loop, about 9 miles, start at 8.
                    >
                    > I can drive. Who's in?
                    """)
            message(&b, id: "p3c", thread: "tp3", from: "Jordan Lee <jordan@example.org>", to: "Sam Rivera <sam.rivera@example.net>",
                    cc: me, subject: "Re: Saturday hike?", minutesAgo: 60 * 3, labels: ["INBOX", "UNREAD", "STARRED"],
                    text: """
                    Count me in too. Can we push to 8:30? I'm coming from across town.

                    Also, trail report says the creek crossing is high, so bring shoes you don't mind getting wet.

                    — J

                    On Tue, Alex Morgan <\(self.me)> wrote:
                    > I'm in. I'll bring the water filter and snacks. 8 works.
                    """)

            message(&b, id: "p4", thread: "tp4", from: "Corner Hardware <orders@cornerhardware.example>", to: me,
                    subject: "Your receipt for order #48213", minutesAgo: 60 * 30,
                    labels: ["INBOX", "Label_2"],
                    html: """
                    <div style="font-family:Helvetica,Arial,sans-serif;max-width:520px">
                    <h2 style="margin:0 0 4px">Thanks for your order</h2>
                    <p style="color:#666;margin:0 0 16px">Order #48213, picked up in store</p>
                    <table width="100%" cellpadding="6" style="border-collapse:collapse;font-size:14px">
                    <tr style="border-bottom:1px solid #ddd"><td>Cat6 patch cable, 3 ft (x6)</td><td align="right">$29.94</td></tr>
                    <tr style="border-bottom:1px solid #ddd"><td>Rack shelf, 1U vented</td><td align="right">$34.00</td></tr>
                    <tr style="border-bottom:1px solid #ddd"><td>Velcro cable ties (50)</td><td align="right">$8.49</td></tr>
                    <tr><td><b>Total</b></td><td align="right"><b>$72.43</b></td></tr>
                    </table>
                    <p style="font-size:12px;color:#888">A copy of your receipt is attached.</p></div>
                    """,
                    files: [File(name: "receipt-48213.csv", mime: "text/csv",
                                 data: Data("item,qty,price\nCat6 patch cable 3ft,6,4.99\nRack shelf 1U,1,34.00\nVelcro ties,1,8.49\n".utf8))])

            message(&b, id: "p5", thread: "tp5", from: "\"security@yourbank.example\" <alerts@secure-verify-login.example>", to: me,
                    subject: "Action required: verify your account within 24 hours", minutesAgo: 60 * 5,
                    labels: ["INBOX", "UNREAD"],
                    html: """
                    <div style="font-family:Arial,sans-serif">
                    <p>Dear customer,</p>
                    <p>We noticed unusual sign-in activity on your account. To avoid suspension, please confirm your
                    details within 24 hours:</p>
                    <p><a href="http://secure-verify-login.example/session/confirm?id=88213">https://www.yourbank.example/verify</a></p>
                    <p>Thank you,<br>Account Security</p>
                    <img src="http://secure-verify-login.example/px.gif?id=88213" width="1" height="1">
                    </div>
                    """, auth: "fail")

            message(&b, id: "p6", thread: "tp6", from: me, to: "Priya Shah <priya@work.example.org>",
                    subject: "Notes from Tuesday's meeting", minutesAgo: 60 * 50, labels: ["SENT"],
                    text: """
                    Hi Priya,

                    Quick notes from Tuesday:

                    - Move the nightly backup window to 02:00 so it stops overlapping the report job
                    - I'll write up the DNS failover test by Friday
                    - Next check-in is the 14th

                    Thanks,
                    Alex
                    """)

            message(&b, id: "p7", thread: "tp7", from: "Maple Street Apartments <leasing@maplestreet.example>", to: me,
                    subject: "Lease renewal for unit 4B", minutesAgo: 60 * 24 * 4, labels: ["INBOX"],
                    text: """
                    Hello Alex,

                    Your lease for unit 4B ends on the last day of next month. Renewal terms are attached; please let us
                    know by the 20th whether you plan to renew.

                    Maple Street Apartments leasing office
                    """,
                    files: [File(name: "renewal-terms-4B.txt", mime: "text/plain",
                                 data: Data("Renewal term: 12 months\nMonthly rent: unchanged\nParking: included\n".utf8))])

            message(&b, id: "p8", thread: "tp8", from: "Riverside Climbing <hello@riversideclimb.example>", to: me,
                    subject: "Welcome to Riverside Climbing", minutesAgo: 60 * 24 * 12, labels: ["Label_3"],
                    text: "Welcome! Your membership is active. Bring this email to the front desk for your first-day orientation.")

            message(&b, id: "p9", thread: "tp9", from: "Taylor Kim <taylor.kim@recruiting.example>", to: me,
                    subject: "Re: Infrastructure engineer role", minutesAgo: 60 * 24 * 9, labels: ["INBOX", "Label_4", "STARRED"],
                    text: """
                    Hi Alex,

                    Thanks for sending your resume over. The team would love to set up a 30 minute call next week to
                    talk through your homelab and the on-call work you've been doing. Does Tuesday or Wednesday
                    afternoon work?

                    Best,
                    Taylor
                    """)

            message(&b, id: "p10", thread: "tp10", from: "Ticket Hall <no-reply@tickethall.example>", to: me,
                    subject: "Your tickets: The Long Weekends, Friday", minutesAgo: 60 * 24 * 21, labels: ["Label_2"],
                    text: "Your order is confirmed. 2 tickets, general admission. Doors at 7pm.")

            message(&b, id: "p11", thread: "tp11", from: "Prize Desk <winner@prizes.example>", to: me,
                    subject: "You've been selected!!!", minutesAgo: 60 * 24 * 2, labels: ["SPAM", "UNREAD"],
                    text: "Claim your prize now by replying with your address.", auth: "fail")

            message(&b, id: "p12", thread: "tp12", from: "Old Service <noreply@oldservice.example>", to: me,
                    subject: "We've updated our terms", minutesAgo: 60 * 24 * 6, labels: ["TRASH"],
                    text: "We've updated our terms of service. No action is needed.")

            message(&b, id: "p13", thread: "tp13", from: me, to: "Taylor Kim <taylor.kim@recruiting.example>",
                    subject: "Re: Infrastructure engineer role", minutesAgo: 60 * 2, labels: ["DRAFT"],
                    text: "Hi Taylor,\n\nTuesday afternoon works well for me. ")
            b.drafts.append(("d1", "p13"))
            return b
        }

        func work() -> Built {
            var b = Built()
            b.labels = [label("Label_10", "ops/on-call", "#e66550"), label("Label_11", "ops/incidents", "#f2a60c")]
            let me = "Alex Morgan <\(self.me)>"

            message(&b, id: "w1", thread: "tw1", from: "Priya Shah <priya@work.example.org>", to: "infra-team@work.example.org",
                    subject: "Q1 on-call rotation", minutesAgo: 40, labels: ["INBOX", "UNREAD", "Label_10"],
                    text: """
                    Team,

                    Draft rotation for Q1 is below. Swap requests by Friday please.

                      Jan 6   Alex
                      Jan 13  Devon
                      Jan 20  Priya
                      Jan 27  Marcus

                    Priya
                    """)
            message(&b, id: "w2", thread: "tw2", from: "Devon Ellis <devon@work.example.org>", to: me,
                    subject: "Incident review: internal DNS outage", minutesAgo: 60 * 7, labels: ["INBOX", "Label_11"],
                    text: """
                    Attached is the timeline for Monday's DNS outage. Root cause was the forwarders pointing at a
                    decommissioned resolver after the subnet move. Can you review the action items before Thursday?
                    """,
                    files: [File(name: "dns-outage-timeline.md", mime: "text/markdown",
                                 data: Data("# DNS outage\n\n- 09:12 alerts fire\n- 09:20 forwarders identified\n- 09:31 resolved\n".utf8))])
            message(&b, id: "w3", thread: "tw3", from: "Help Desk <helpdesk@work.example.org>", to: me,
                    subject: "Ticket #4471 assigned to you: printer on 3rd floor offline", minutesAgo: 60 * 28,
                    labels: ["INBOX"],
                    text: "Ticket #4471 has been assigned to you.\n\nRequester: Marcus Bell\nPriority: normal\n\n\"The printer by the kitchen on 3 says offline since this morning.\"")
            return b
        }
    }
}
