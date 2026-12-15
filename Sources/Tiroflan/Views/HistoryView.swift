import SwiftUI

/// Historique : séances par jour, suivi des objectifs (ce qui avance, ce qui bloque) et soldes d'heures.
struct HistoryView: View {
    @ObservedObject var store: Store
    @State private var tab = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            BackHeader(title: "Historique") { store.route = .main }
            HStack(spacing: 18) {
                tabButton("Séances", index: 0)
                tabButton("Objectifs", index: 1)
                tabButton("Soldes", index: 2)
                Spacer()
                if tab == 0 {
                    Button("+ Ajouter") { store.route = .edit(nil) }.buttonStyle(CapsuleStyle(kind: .outline, height: 30))
                } else if tab == 2 {
                    Button("+ Facture") { store.chooseInvoiceFile() }
                        .buttonStyle(CapsuleStyle(kind: .outline, height: 30))
                        .help("Déposer une facture envoyée (PDF). Tu peux aussi glisser le PDF sur l'icône de la barre des menus.")
                }
            }
            ScrollView {
                switch tab {
                case 0: sessions
                case 1: objectives
                default: balances
                }
            }
            .frame(height: 440)
        }
    }

    private func tabButton(_ title: String, index: Int) -> some View {
        Button { tab = index } label: {
            VStack(spacing: 5) {
                Text(title)
                    .font(.geist(13, tab == index ? .semibold : .medium))
                    .foregroundStyle(tab == index ? Theme.ink : Theme.muted)
                Rectangle().fill(tab == index ? Theme.ink : Color.clear).frame(height: 1.5)
            }
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Séances

    private var groupedDays: [(day: Date, sessions: [Session])] {
        let cal = Calendar.fr
        let groups = Dictionary(grouping: store.data.sessions) { cal.startOfDay(for: $0.start) }
        return groups.keys.sorted(by: >).prefix(60).map { day in
            (day, groups[day, default: []].sorted { $0.start > $1.start })
        }
    }

    @ViewBuilder private var sessions: some View {
        if store.data.sessions.isEmpty {
            Text("Aucune séance pour l'instant. Lance le chrono ou ajoute une séance.")
                .font(.geist(13))
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(groupedDays, id: \.day) { group in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            MicroLabel(text: Fmt.dayShort(group.day))
                            Spacer()
                            Text(Fmt.hm(group.sessions.reduce(0) { $0 + $1.duration }))
                                .font(.mono(11))
                                .foregroundStyle(Theme.muted)
                        }
                        .padding(.bottom, 4)
                        ForEach(group.sessions) { s in
                            SessionRow(store: store, session: s)
                        }
                    }
                }
            }
        }
    }

    // MARK: Objectifs

    @ViewBuilder private var objectives: some View {
        if store.data.objectives.isEmpty {
            Text("Les objectifs apparaîtront ici au fil des séances, déduits par Claude de tes conversations.")
                .font(.geist(13))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(store.clients) { c in
                    let list = store.data.objectives.filter { $0.clientID == c.id }.sorted(by: order)
                    if !list.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            MicroLabel(text: c.name)
                            ForEach(list, id: \.self) { o in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 10) {
                                        Text(o.title)
                                            .font(.geist(13, .medium))
                                            .foregroundStyle(o.status == .termine ? Theme.faint : Theme.ink)
                                            .lineLimit(1)
                                        Spacer(minLength: 6)
                                        StatusTag(status: o.status, streak: o.blockedStreak)
                                    }
                                    Text((o.detail.isEmpty ? "" : o.detail + " · ") + "vu le " + Fmt.dayShort(o.lastSeen))
                                        .font(.geist(12))
                                        .foregroundStyle(Theme.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Soldes

    @ViewBuilder private var balances: some View {
        let shown = store.clients.filter { c in
            store.objectiveBalance(for: c.id, at: Date()) != nil || store.billingBalance(for: c.id, at: Date()) != nil
        }
        if shown.isEmpty {
            Text("Règle un objectif d'heures par semaine dans les Réglages, ou dépose une facture envoyée (+ Facture), pour voir ton avance ou ton retard.")
                .font(.geist(13))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            LazyVStack(alignment: .leading, spacing: 26) {
                ForEach(shown) { c in ClientBalances(store: store, client: c) }
            }
        }
    }

    /// Les blocages d'abord (les plus anciens en tête), puis ce qui avance, puis ce qui est terminé.
    private func order(_ a: ObjectiveRecord, _ b: ObjectiveRecord) -> Bool {
        func rank(_ s: ObjectiveStatus) -> Int { s == .bloque ? 0 : s == .avance ? 1 : 2 }
        if rank(a.status) != rank(b.status) { return rank(a.status) < rank(b.status) }
        if a.blockedStreak != b.blockedStreak { return a.blockedStreak > b.blockedStreak }
        return a.lastSeen > b.lastSeen
    }
}

/// Une séance dans l'historique ; clic pour la modifier.
struct SessionRow: View {
    @ObservedObject var store: Store
    let session: Session

    var body: some View {
        Button {
            if session.reviewed { store.route = .edit(session.id) } else { store.beginReview(session.id) }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    Text("\(Fmt.time(session.start))–\(Fmt.time(session.end))")
                        .font(.mono(12))
                        .foregroundStyle(Theme.muted)
                    Text(store.client(session.clientID)?.name ?? "?")
                        .font(.geist(13, .medium))
                        .foregroundStyle(Theme.ink)
                    if !session.reviewed {
                        Circle().fill(Theme.accent).frame(width: 6, height: 6).help("À valider")
                    }
                    if session.imported {
                        Text("autre Mac").font(.mono(10)).foregroundStyle(Theme.muted).help("Notée sur ton autre Mac, reprise depuis l'agenda")
                    }
                    Spacer()
                    Text(Fmt.hm(session.duration)).font(.mono(12)).foregroundStyle(Theme.ink)
                }
                if let first = session.title.isEmpty ? session.note.split(separator: "\n").first.map(String.init) : session.title {
                    Text(first.trimmingCharacters(in: CharacterSet(charactersIn: "• ")))
                        .font(.geist(12))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Hairline() }
    }
}

/// Soldes d'un client : objectif hebdo (semaine par semaine, paliers modifiables) et facturé (mois par mois).
struct ClientBalances: View {
    @ObservedObject var store: Store
    let client: Client
    @State private var editingTargets = false

    var body: some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 14) {
            MicroLabel(text: client.name)
            if let o = store.objectiveBalance(for: client.id, at: now) { objective(o) }
            if let b = store.billingBalance(for: client.id, at: now) { billing(b) }
        }
    }

    // MARK: Objectif hebdo

    private func objective(_ o: ObjectiveBalance) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text("Objectif hebdo").font(.geist(13, .medium)).foregroundStyle(Theme.ink)
                    .help(client.weeklyMaxHours == nil
                          ? "Chaque semaine terminée : heures faites moins l'objectif."
                          : "Chaque semaine terminée compte une journée (7 h) de plus par journée pleine faite au-delà de "
                            + "l'objectif, jusqu'au plafond « Jusqu'à » des Réglages : avec 14 h jusqu'à 21 h, "
                            + "20 h font +6 h et 22 h font +1 h.")
                Text("avance \(Fmt.signed(o.carried))").font(.mono(12)).foregroundStyle(o.carried < -60 ? Theme.accent : Theme.ink)
                Spacer()
                Button(editingTargets ? "Fermer" : "Paliers") { editingTargets.toggle() }
                    .buttonStyle(CapsuleStyle(kind: .ghost, height: 26))
                    .help("Objectif hebdo dans le temps (ex. 21 h puis 14 h, 0 h pour des vacances)")
            }
            .padding(.bottom, 4)
            if editingTargets { targetEditor.padding(.bottom, 8) }
            row(Fmt.week(o.current.start) + " · en cours", "\(Fmt.hm(o.current.done)) / \(Fmt.hours(o.current.target))",
                o.current.target > 0 ? (o.stillNeeded == 0 ? "couverte" : "encore \(Fmt.words(o.stillNeeded))") : "", negative: false)
            ForEach(o.weeks.suffix(16).reversed()) { w in
                row(Fmt.week(w.start), "\(Fmt.hm(w.done)) / \(Fmt.hours(w.target))", Fmt.signed(w.gap), negative: w.gap < -60)
            }
        }
    }

    /// Paliers : « dès le [date] · 21 h », un par changement d'objectif.
    private var targetEditor: some View {
        let history = store.targetHistory(for: client.id)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(history.enumerated()), id: \.offset) { i, t in
                HStack(spacing: 6) {
                    Text("dès le").font(.geist(12)).foregroundStyle(Theme.muted)
                    DatePicker("Début du palier", selection: Binding(get: { t.from }, set: { d in
                        var h = history; h[i].from = d; store.setTargetHistory(client.id, h)
                    }), displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .environment(\.locale, Fmt.fr)
                        .frame(width: 96)
                    Spacer(minLength: 4)
                    IconCircleButton(symbol: "minus", label: "Moins") {
                        var h = history; h[i].hours = max(0, h[i].hours - 1); store.setTargetHistory(client.id, h)
                    }
                    Text("\(Int(t.hours)) h").font(.mono(12)).foregroundStyle(Theme.ink).frame(width: 36)
                    IconCircleButton(symbol: "plus", label: "Plus") {
                        var h = history; h[i].hours += 1; store.setTargetHistory(client.id, h)
                    }
                    Button {
                        var h = history; h.remove(at: i); store.setTargetHistory(client.id, h)
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.muted)
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Supprimer ce palier")
                }
            }
            Button("+ Palier cette semaine") {
                var h = history
                h.append(WeeklyTarget(from: Balances.weekStart(of: Date()), hours: h.last?.hours ?? 0))
                store.setTargetHistory(client.id, h)
            }
            .buttonStyle(CapsuleStyle(kind: .outline, height: 28))
        }
        .padding(10)
        .fieldBox()
    }

    // MARK: Facturé

    private func billing(_ b: BillingBalance) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text("Facturé").font(.geist(13, .medium)).foregroundStyle(Theme.ink)
                Text("avance \(Fmt.signed(b.carried))").font(.mono(12)).foregroundStyle(b.carried < -60 ? Theme.accent : Theme.ink)
                Spacer()
                Text("1 j = \(Int(hoursPerBilledDay)) h").font(.mono(11)).foregroundStyle(Theme.faint)
            }
            .padding(.bottom, 4)
            ForEach(b.months.reversed()) { m in
                if let days = m.billedDays, let gap = m.gap {
                    row(Fmt.monthYear(m.start), "\(Fmt.hm(m.done)) / \(Fmt.days(days))", Fmt.signed(gap), negative: gap < -60)
                    ForEach(m.invoices) { inv in invoiceRow(inv) }
                } else {
                    row(Fmt.monthYear(m.start) + (m.isCurrent ? " · en cours" : ""), Fmt.hm(m.done),
                        "à facturer \(Fmt.days(m.doneDays))", negative: false)
                }
            }
        }
    }

    private func invoiceRow(_ inv: InvoiceRecord) -> some View {
        HStack(spacing: 8) {
            Button { store.openInvoice(inv.id) } label: {
                Text("Facture \(inv.id) · \(Fmt.days(inv.days))").font(.geist(12)).foregroundStyle(Theme.muted).underline(inv.fileName != nil)
            }
            .buttonStyle(.plain)
            .disabled(inv.fileName == nil)
            .help("Ouvrir le PDF")
            Spacer()
            Button { store.deleteInvoice(inv.id) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.faint)
                    .frame(width: 20, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Retirer la facture \(inv.id)")
            .help("Retirer cette facture du solde")
        }
        .padding(.leading, 12)
    }

    private func row(_ label: String, _ value: String, _ trailing: String, negative: Bool) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.geist(12)).foregroundStyle(Theme.muted).lineLimit(1)
            Spacer(minLength: 4)
            Text(value).font(.mono(12)).foregroundStyle(Theme.ink)
            Text(trailing).font(.mono(12)).foregroundStyle(negative ? Theme.accent : Theme.muted)
                .frame(width: 96, alignment: .trailing)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.vertical, 4)
        .overlay(alignment: .bottom) { Hairline() }
    }
}
