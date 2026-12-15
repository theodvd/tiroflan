import Foundation

/// Heures que vaut une journée facturée (forfait jour), pour comparer heures faites et jours facturés.
let hoursPerBilledDay: Double = 7

/// Une semaine comparée à son objectif.
struct WeekGap: Identifiable, Equatable {
    /// Lundi 00:00.
    let start: Date
    let done: TimeInterval
    let target: TimeInterval
    var id: Date { start }
    /// Positif = avance, négatif = retard.
    var gap: TimeInterval { done - target }
}

/// Compteur 1 : cumul des écarts à l'objectif hebdo.
struct ObjectiveBalance: Equatable {
    /// Semaines terminées, de la plus ancienne à la plus récente.
    let weeks: [WeekGap]
    /// Semaine en cours.
    let current: WeekGap
    /// Avance (positive) ou retard (négatif) cumulé des semaines terminées.
    var carried: TimeInterval { weeks.reduce(0) { $0 + $1.gap } }
    /// Ce qu'il reste à faire cette semaine en puisant dans l'avance ; 0 = semaine déjà couverte.
    var stillNeeded: TimeInterval { max(0, current.target - current.done - carried) }
}

/// Un mois comparé aux jours facturés.
struct MonthGap: Identifiable, Equatable {
    /// Premier jour du mois, 00:00.
    let start: Date
    let done: TimeInterval
    /// Factures dont la période commence dans ce mois.
    let invoices: [InvoiceRecord]
    let isCurrent: Bool
    var id: Date { start }
    var billedDays: Double? { invoices.isEmpty ? nil : invoices.reduce(0) { $0 + $1.days } }
    var billed: TimeInterval? { billedDays.map { $0 * hoursPerBilledDay * 3600 } }
    /// nil tant que le mois n'est pas facturé.
    var gap: TimeInterval? { billed.map { done - $0 } }
    /// Heures faites, exprimées en jours facturables.
    var doneDays: Double { done / 3600 / hoursPerBilledDay }
}

/// Compteur 2 : cumul des écarts au facturé, mois par mois, depuis la première facture déposée.
struct BillingBalance: Equatable {
    /// Du plus ancien au mois en cours.
    let months: [MonthGap]
    /// Heures faites au-delà (positif) ou en deçà (négatif) des jours facturés, mois facturés seulement.
    var carried: TimeInterval { months.compactMap(\.gap).reduce(0, +) }
    /// Le plus ancien mois travaillé et pas encore facturé (souvent le mois en cours).
    var firstUnbilled: MonthGap? { months.first { $0.billed == nil && $0.done > 0 } }
}

/// Chrono en cours, tel que les soldes le comptent.
struct RunningSlice {
    let clientID: UUID
    let start: Date
    let elapsed: TimeInterval
}

/// Calculs des soldes, sans dépendance à l'agenda ni à l'interface (testables avec dev/check-soldes.sh).
enum Balances {
    /// Paliers de l'objectif, triés. Sans historique enregistré, l'objectif actuel vaut depuis la semaine
    /// de la première séance du client.
    static func targetHistory(for client: Client, sessions: [Session], now: Date) -> [WeeklyTarget] {
        if !client.targetHistory.isEmpty { return client.targetHistory.sorted { $0.from < $1.from } }
        guard let hours = client.weeklyHours, hours > 0 else { return [] }
        let first = sessions.filter { $0.clientID == client.id }.map(\.start).min() ?? now
        return [WeeklyTarget(from: weekStart(of: first), hours: hours)]
    }

    /// Objectif (en heures) de la semaine qui commence à `start`.
    static func targetHours(_ history: [WeeklyTarget], weekStarting start: Date) -> Double {
        history.last { $0.from <= start }?.hours ?? 0
    }

    static func weekStart(of date: Date) -> Date {
        Calendar.fr.dateInterval(of: .weekOfYear, for: date)?.start ?? Calendar.fr.startOfDay(for: date)
    }

    /// Temps des séances du client commencées dans l'intervalle, chrono en cours compris.
    static func worked(_ sessions: [Session], clientID: UUID, running: RunningSlice?, in interval: DateInterval) -> TimeInterval {
        var t = sessions.filter { $0.clientID == clientID && interval.contains($0.start) }.reduce(0) { $0 + $1.duration }
        if let r = running, r.clientID == clientID, interval.contains(r.start) { t += r.elapsed }
        return t
    }

    /// nil si le client n'a jamais eu d'objectif.
    static func objective(client: Client, sessions: [Session], running: RunningSlice?, at date: Date) -> ObjectiveBalance? {
        let history = targetHistory(for: client, sessions: sessions, now: date)
        guard let first = history.first, history.contains(where: { $0.hours > 0 }) else { return nil }
        let cal = Calendar.fr
        guard let currentWeek = cal.dateInterval(of: .weekOfYear, for: date) else { return nil }
        let mine = sessions.filter { $0.clientID == client.id }

        var weeks: [WeekGap] = []
        var cursor = weekStart(of: first.from)
        while cursor < currentWeek.start, let week = cal.dateInterval(of: .weekOfYear, for: cursor) {
            weeks.append(WeekGap(start: week.start,
                                 done: worked(mine, clientID: client.id, running: running, in: week),
                                 target: targetHours(history, weekStarting: week.start) * 3600))
            cursor = week.end
        }
        let current = WeekGap(start: currentWeek.start,
                              done: worked(mine, clientID: client.id, running: running, in: currentWeek),
                              target: targetHours(history, weekStarting: currentWeek.start) * 3600)
        return ObjectiveBalance(weeks: weeks, current: current)
    }

    /// nil tant qu'aucune facture n'est déposée pour ce client. Un mois est rattaché à une facture
    /// par le début de sa période : les week-ends hors période (ex. 31/10) restent dans leur mois.
    static func billing(client: Client, sessions: [Session], invoices: [InvoiceRecord], running: RunningSlice?,
                        at date: Date) -> BillingBalance? {
        let mine = invoices.filter { $0.clientID == client.id }
        let cal = Calendar.fr
        guard let earliest = mine.map(\.periodStart).min(),
              var month = cal.dateInterval(of: .month, for: earliest),
              let current = cal.dateInterval(of: .month, for: date) else { return nil }
        let worked = sessions.filter { $0.clientID == client.id }

        var months: [MonthGap] = []
        while month.start <= current.start {
            let span = month
            months.append(MonthGap(start: span.start,
                                   done: Balances.worked(worked, clientID: client.id, running: running, in: span),
                                   invoices: mine.filter { span.contains($0.periodStart) }.sorted { $0.id < $1.id },
                                   isCurrent: span.start == current.start))
            guard let next = cal.dateInterval(of: .month, for: span.end) else { break }
            month = next
        }
        return BillingBalance(months: months)
    }
}
