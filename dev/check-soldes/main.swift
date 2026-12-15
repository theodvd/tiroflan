import Foundation

// Contrôle des soldes sur de vraies données, sans lancer l'app ni rien écrire.
// Arguments : data.json, client, paliers « AAAA-MM-JJ=heures » et plafond « max=heures » (facultatifs),
// puis les factures PDF.
// Exemple : dev/check-soldes.sh ~/Library/Application\ Support/Tiroflan/data.json Tamtam 2026-10-05=21 2026-10-12=14 max=21 ~/PRO/Micro/factures/*.pdf

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else { print("usage : data.json client [AAAA-MM-JJ=heures…] [max=heures] [factures.pdf…]"); exit(1) }
let decoder = JSONDecoder()
decoder.dateDecodingStrategy = .iso8601
var data = try decoder.decode(AppData.self, from: Data(contentsOf: URL(fileURLWithPath: args[0])))
guard let ci = data.clients.firstIndex(where: { $0.name.lowercased() == args[1].lowercased() }) else {
    print("client introuvable : \(args[1]) (clients : \(data.clients.map(\.name)))"); exit(1)
}
let day = DateFormatter()
day.locale = Fmt.fr
day.calendar = Calendar.fr
day.dateFormat = "yyyy-MM-dd"

var history: [WeeklyTarget] = []
for a in args.dropFirst(2) {
    if a.hasSuffix(".pdf") {
        switch InvoiceReader.read(URL(fileURLWithPath: a), clients: data.clients) {
        case .success(let p):
            let who = data.clients.first { $0.id == p.clientID }?.name ?? "client non reconnu"
            print("Facture \(p.number) · \(who) · \(Fmt.dayShort(p.periodStart)) → \(Fmt.dayShort(p.periodEnd)) · \(Fmt.days(p.days))")
            if let id = p.clientID {
                data.invoices.append(InvoiceRecord(id: p.number, clientID: id, periodStart: p.periodStart,
                                                   periodEnd: p.periodEnd, days: p.days, fileName: nil, added: Date()))
            }
        case .failure(let f):
            print("Facture illisible \(a) : \(f.message)")
        }
    } else if a.hasPrefix("max="), let h = Double(a.dropFirst(4)) {
        data.clients[ci].weeklyMaxHours = h > 0 ? h : nil
    } else if let eq = a.firstIndex(of: "="), let d = day.date(from: String(a[..<eq])), let h = Double(a[a.index(after: eq)...]) {
        history.append(WeeklyTarget(from: Balances.weekStart(of: d), hours: h))
    }
}
if !history.isEmpty { data.clients[ci].targetHistory = history }

// Règle des semaines variables, sur des cas connus (2 à 3 jours : 14 h, jusqu'à 21 h).
for (done, expected) in [(13.0, -1.0), (14, 0), (20, 6), (21, 0), (22, 1), (30, 9)] {
    let target = Balances.countedTarget(done: done * 3600, hours: 14, maxHours: 21)
    if done * 3600 - target != expected * 3600 { print("ÉCHEC règle 2 à 3 jours : \(done) h donne \(Fmt.signed(done * 3600 - target))"); exit(1) }
}
for (hours, maxHours) in [(0.0, 21.0 as Double?), (21, 21), (14, nil)] where Balances.countedTarget(done: 25 * 3600, hours: hours, maxHours: maxHours) != hours * 3600 {
    print("ÉCHEC objectif fixe : palier \(hours) h, plafond \(maxHours.map { "\($0)" } ?? "aucun")"); exit(1)
}
print("Règle 2 à 3 jours : cas connus OK")
let client = data.clients[ci]
let now = Date()

print("\n== \(client.name) · objectif hebdo")
if let o = Balances.objective(client: client, sessions: data.sessions, running: nil, at: now) {
    for w in o.weeks { print("  \(Fmt.week(w.start))  \(Fmt.hm(w.done)) / \(Fmt.hours(w.target))  \(Fmt.signed(w.gap))") }
    print("  en cours \(Fmt.week(o.current.start))  \(Fmt.hm(o.current.done)) / \(Fmt.hours(o.current.target))")
    print("  AVANCE CUMULÉE \(Fmt.signed(o.carried)) · encore \(Fmt.words(o.stillNeeded)) cette semaine avec l'avance")
} else { print("  pas d'objectif") }

print("\n== \(client.name) · facturé (1 j = \(Int(hoursPerBilledDay)) h)")
if let b = Balances.billing(client: client, sessions: data.sessions, invoices: data.invoices, running: nil, at: now) {
    for m in b.months {
        if let d = m.billedDays, let g = m.gap { print("  \(Fmt.monthYear(m.start))  \(Fmt.hm(m.done)) / \(Fmt.days(d))  \(Fmt.signed(g))") }
        else { print("  \(Fmt.monthYear(m.start))  \(Fmt.hm(m.done))  à facturer \(Fmt.days(m.doneDays))") }
    }
    print("  AVANCE CUMULÉE \(Fmt.signed(b.carried))")
} else { print("  aucune facture pour ce client") }
