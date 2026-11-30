import SwiftUI

/// Ajout d'une séance oubliée, ou correction d'une séance existante.
struct EditView: View {
    @ObservedObject var store: Store
    let sessionID: UUID?

    @State private var clientID: UUID = UUID()
    @State private var day = Date()
    @State private var startTime = Date()
    @State private var endTime = Date()
    @State private var title = ""
    @State private var note = ""
    @State private var confirmDelete = false
    @State private var loaded = false
    /// « Régénérer » : rédaction en cours, résultat gardé pour ses objectifs, légende sous la note.
    @State private var generating = false
    @State private var suggestion: SummaryResult?
    @State private var summaryCaption: String?
    @State private var summaryFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            BackHeader(title: sessionID == nil ? "Ajouter une séance" : mirrored ? "Séance d'un autre Mac" : "Modifier la séance") {
                store.route = .history
            }

            HStack(spacing: 16) {
                ForEach(store.clients) { c in
                    ClientRadio(name: c.name, selected: c.id == clientID) { clientID = c.id }
                }
            }
            .disabled(mirrored)

            VStack(alignment: .leading, spacing: 10) {
                row("Jour") {
                    DatePicker("Jour", selection: $day, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.field)
                }
                row("Début") {
                    DatePicker("Début", selection: $startTime, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .datePickerStyle(.field)
                }
                row("Fin") {
                    DatePicker("Fin", selection: $endTime, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .datePickerStyle(.field)
                }
            }
            .disabled(mirrored)

            HStack(alignment: .firstTextBaseline) {
                MicroLabel(text: "Durée")
                Spacer()
                Text(valid ? Fmt.hm(range.end.timeIntervalSince(range.start)) : "fin avant début")
                    .font(.mono(valid ? 24 : 13))
                    .tracking(valid ? -1 : 0)
                    .foregroundStyle(valid ? Theme.ink : Theme.accent)
            }
            .padding(.vertical, 8)
            .overlay(alignment: .top) { Hairline() }
            .overlay(alignment: .bottom) { Hairline() }

            VStack(alignment: .leading, spacing: 8) {
                MicroLabel(text: "Titre dans l'agenda")
                TextField("Titre de la séance", text: $title)
                    .textFieldStyle(.plain)
                    .font(.geist(14, .medium))
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .fieldBox()
                HStack {
                    MicroLabel(text: "Ce que j'ai fait")
                    Spacer()
                    if !mirrored {
                        Button("Régénérer", action: regenerate)
                            .buttonStyle(CapsuleStyle(kind: .outline, height: 28))
                            .disabled(generating || !valid)
                            .opacity(generating || !valid ? 0.4 : 1)
                            .help("Rédige le titre et la note d'après tes sessions Claude Code de ce créneau")
                    }
                }
                .padding(.top, 6)
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $note)
                        .font(.geist(13))
                        .lineSpacing(3)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                    if generating {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Je relis tes sessions Claude Code…").font(.geist(13)).foregroundStyle(Theme.muted)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(Color.white)
                    }
                }
                .frame(height: 96)
                .fieldBox()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                if let summaryCaption {
                    Text(summaryCaption)
                        .font(.geist(12))
                        .foregroundStyle(summaryFailed ? Theme.ink : Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .disabled(mirrored)

            if mirrored {
                HStack(spacing: 10) {
                    Text("Notée sur ton autre Mac et reprise depuis l'agenda : elle se modifie là-bas.")
                        .font(.geist(12))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Fermer") { store.route = .history }.buttonStyle(CapsuleStyle(kind: .outline, height: 44))
                }
            } else {
                editButtons
            }
        }
        .onAppear(perform: load)
    }

    /// Séance notée sur un autre Mac : lecture seule.
    private var mirrored: Bool {
        sessionID.flatMap { store.session($0) }?.imported ?? false
    }

    private var editButtons: some View {
        HStack(spacing: 10) {
            if let id = sessionID {
                Button(confirmDelete ? "Confirmer" : "Supprimer") {
                    if confirmDelete {
                        store.deleteSession(id)
                        store.route = .history
                    } else {
                        confirmDelete = true
                    }
                }
                .buttonStyle(CapsuleStyle(kind: .ghost, height: 44))
                .foregroundStyle(confirmDelete ? Theme.accent : Theme.muted)
            }
            Spacer()
            Button("Annuler") { store.route = .history }.buttonStyle(CapsuleStyle(kind: .outline, height: 44))
            Button("Enregistrer") {
                store.upsertSession(id: sessionID, clientID: clientID, start: range.start, end: range.end, title: title, note: note,
                                    suggestion: suggestion)
                store.route = .history
            }
            .buttonStyle(CapsuleStyle(kind: .ink, height: 44))
            .disabled(!valid)
            .opacity(valid ? 1 : 0.4)
        }
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            MicroLabel(text: label).frame(width: 60, alignment: .leading)
            content()
            Spacer()
        }
    }

    /// Début et fin complets, à partir du jour et des heures choisis.
    private var range: (start: Date, end: Date) {
        (combine(day, startTime), combine(day, endTime))
    }

    private var valid: Bool { range.end > range.start }

    private func combine(_ day: Date, _ time: Date) -> Date {
        let cal = Calendar.fr
        let t = cal.dateComponents([.hour, .minute], from: time)
        return cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0, second: 0, of: day) ?? day
    }

    /// Demande à Claude le titre et la note du créneau saisi (client, jour, heures du formulaire).
    /// Le résultat remplace le titre et la note ; rien n'est enregistré avant « Enregistrer ».
    private func regenerate() {
        let (start, end) = range
        let client = clientID
        generating = true
        summaryFailed = false
        summaryCaption = "Je relis les échanges de ce créneau, ça prend quelques secondes."
        Task { @MainActor in
            let result = await store.suggestSummary(clientID: client, start: start, end: end)
            generating = false
            switch result {
            case .success(let r):
                if !r.title.isEmpty { title = r.title }
                note = r.text
                suggestion = r
                summaryCaption = Self.caption(r)
            case .failure(let f):
                summaryFailed = true
                summaryCaption = f.message
            }
        }
    }

    /// Légende sous la note : nombre de sessions lues et heures réelles des échanges trouvés,
    /// pour vérifier d'un coup d'œil que le créneau saisi est le bon.
    private static func caption(_ r: SummaryResult) -> String {
        let sessions = r.sourceCount > 1 ? "\(r.sourceCount) sessions" : "1 session"
        var range = ""
        if let a = r.firstAt, let b = r.lastAt { range = " (\(Fmt.time(a)) → \(Fmt.time(b)))" }
        return "Suggéré d'après \(sessions) Claude Code\(range). Corrige-le avant d'enregistrer."
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let id = sessionID, let s = store.session(id) {
            clientID = s.clientID
            day = s.start
            startTime = s.start
            endTime = s.end
            title = s.title
            note = s.note
        } else {
            clientID = store.currentClientID
            let now = Date()
            day = now
            endTime = now
            startTime = now.addingTimeInterval(-3600)
        }
    }
}
