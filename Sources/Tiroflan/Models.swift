import Foundation

/// Dossier de l'app : ~/Library/Application Support/Tiroflan.
/// Global (et non membre du Store) pour être lisible depuis un thread de fond.
let supportDir: URL = {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Tiroflan", isDirectory: true)
    try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    return base
}()

/// Un client (ou un projet perso) auquel on rattache des séances.
struct Client: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    /// Domaine e-mail des participants (ex. « tamtam.ai ») pour reconnaître ses RDV dans l'agenda.
    var emailDomain: String
    /// Agenda où écrire ses séances (sa couleur fait le code couleur) ; nil = automatique.
    var calendarID: String?
    /// Heures à faire par semaine (ex. 21 pour Tamtam) ; nil = pas d'objectif, pas de décompte.
    var weeklyHours: Double?
    /// Paliers de l'objectif hebdo dans le temps (ex. 21 h à partir du 6 oct., puis 14 h), pour cumuler
    /// l'avance ou le retard semaine par semaine. Vide = l'objectif actuel vaut depuis la première séance.
    var targetHistory: [WeeklyTarget]
    /// Plafond des semaines variables (ex. 2 à 3 jours : objectif 14 h, jusqu'à 21 h). Pour les soldes, une semaine
    /// compte une journée (7 h) de plus par journée pleine faite au-delà de l'objectif, sans dépasser ce plafond.
    /// nil = objectif fixe.
    var weeklyMaxHours: Double?

    init(id: UUID = UUID(), name: String, emailDomain: String = "", calendarID: String? = nil, weeklyHours: Double? = nil) {
        self.id = id
        self.name = name
        self.emailDomain = emailDomain
        self.calendarID = calendarID
        self.weeklyHours = weeklyHours
        self.targetHistory = []
        self.weeklyMaxHours = nil
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        emailDomain = try c.decodeIfPresent(String.self, forKey: .emailDomain) ?? ""
        calendarID = try c.decodeIfPresent(String.self, forKey: .calendarID)
        weeklyHours = try c.decodeIfPresent(Double.self, forKey: .weeklyHours)
        targetHistory = try c.decodeIfPresent([WeeklyTarget].self, forKey: .targetHistory) ?? []
        weeklyMaxHours = try c.decodeIfPresent(Double.self, forKey: .weeklyMaxHours)
    }
}

/// Palier de l'objectif hebdo : `hours` heures par semaine à partir de la semaine qui commence à `from`.
struct WeeklyTarget: Codable, Hashable {
    /// Lundi 00:00 de la première semaine concernée.
    var from: Date
    /// 0 = pas d'objectif cette semaine-là (vacances) : la semaine ne creuse pas de retard.
    var hours: Double
}

/// Facture déposée dans Tiroflan : les jours facturés à un client, pour comparer aux heures faites.
struct InvoiceRecord: Codable, Identifiable, Hashable {
    /// Numéro de la facture (ex. « 2026-003 ») : déposer deux fois la même la remplace.
    var id: String
    var clientID: UUID
    var periodStart: Date
    var periodEnd: Date
    var days: Double
    /// Copie du PDF dans le dossier factures/ de Tiroflan.
    var fileName: String?
    var added: Date
}

/// État d'un objectif tel que Claude le déduit d'une séance.
enum ObjectiveStatus: String, Codable, CaseIterable {
    case avance, bloque, termine

    /// Lecture tolérante de ce que renvoie Claude (accents, majuscules).
    init(loose: String) {
        let s = loose.lowercased().folding(options: .diacriticInsensitive, locale: .current)
        if s.hasPrefix("bloq") { self = .bloque }
        else if s.hasPrefix("termin") || s.hasPrefix("fait") { self = .termine }
        else { self = .avance }
    }

    init(from decoder: Decoder) throws {
        self.init(loose: try decoder.singleValueContainer().decode(String.self))
    }

    var label: String {
        switch self {
        case .avance: return "avance"
        case .bloque: return "bloqué"
        case .termine: return "terminé"
        }
    }
}

/// Un objectif mentionné dans le résumé d'une séance.
struct ObjectiveMention: Codable, Hashable {
    var title: String
    var status: ObjectiveStatus
    var detail: String
}

/// Une séance de travail terminée.
struct Session: Codable, Identifiable, Hashable {
    var id: UUID
    var clientID: UUID
    var start: Date
    var end: Date
    /// Temps retiré sans que l'agenda le montre (anciennes séances, avant le 14/11/2026). Depuis, retirer
    /// une absence coupe la séance et ce champ reste à 0 : la durée de la séance est celle de son bloc d'agenda.
    var excludedSeconds: Double
    /// Titre court de la séance (titre de l'événement d'agenda).
    var title: String
    var note: String
    var objectives: [ObjectiveMention]
    var calendarEventID: String?
    /// Faux tant que le résumé n'a pas été validé ou ignoré.
    var reviewed: Bool
    var claudeSessionCount: Int
    /// Séance notée sur un autre Mac, reprise depuis l'agenda : un miroir qui suit son événement
    /// et ne se modifie que sur le Mac où elle a été notée.
    var imported: Bool

    var duration: TimeInterval { max(0, end.timeIntervalSince(start) - excludedSeconds) }

    init(id: UUID = UUID(), clientID: UUID, start: Date, end: Date, excludedSeconds: Double = 0,
         title: String = "", note: String = "", objectives: [ObjectiveMention] = [], calendarEventID: String? = nil,
         reviewed: Bool = false, claudeSessionCount: Int = 0, imported: Bool = false) {
        self.id = id
        self.clientID = clientID
        self.start = start
        self.end = end
        self.excludedSeconds = excludedSeconds
        self.title = title
        self.note = note
        self.objectives = objectives
        self.calendarEventID = calendarEventID
        self.reviewed = reviewed
        self.claudeSessionCount = claudeSessionCount
        self.imported = imported
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        clientID = try c.decode(UUID.self, forKey: .clientID)
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decode(Date.self, forKey: .end)
        excludedSeconds = try c.decodeIfPresent(Double.self, forKey: .excludedSeconds) ?? 0
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        objectives = try c.decodeIfPresent([ObjectiveMention].self, forKey: .objectives) ?? []
        calendarEventID = try c.decodeIfPresent(String.self, forKey: .calendarEventID)
        reviewed = try c.decodeIfPresent(Bool.self, forKey: .reviewed) ?? true
        claudeSessionCount = try c.decodeIfPresent(Int.self, forKey: .claudeSessionCount) ?? 0
        imported = try c.decodeIfPresent(Bool.self, forKey: .imported) ?? false
    }
}

/// Suivi d'un objectif dans le temps, pour repérer ce qui bloque plusieurs séances de suite.
struct ObjectiveRecord: Codable, Hashable {
    var title: String
    var clientID: UUID
    var status: ObjectiveStatus
    var detail: String
    var blockedStreak: Int
    var lastSeen: Date
}

/// Chrono en cours, sauvegardé pour survivre à un redémarrage.
struct RunningTimer: Codable {
    var clientID: UUID
    var start: Date
    /// Ancien fonctionnement (temps retiré sans couper la séance) : reste à 0 sur les nouveaux chronos.
    var excludedSeconds: Double
    /// Dernier signe de vie de l'app, pour détecter une veille ou un arrêt du Mac.
    var lastSeen: Date
    /// Vrai quand le chrono est reparti au retour d'une absence retirée : un reste de moins de 5 min
    /// n'est pas noté (c'est juste le temps d'arrêter le chrono).
    var resumedAfterAbsence: Bool

    init(clientID: UUID, start: Date) {
        self.clientID = clientID
        self.start = start
        self.excludedSeconds = 0
        self.lastSeen = start
        self.resumedAfterAbsence = false
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clientID = try c.decode(UUID.self, forKey: .clientID)
        start = try c.decode(Date.self, forKey: .start)
        excludedSeconds = try c.decodeIfPresent(Double.self, forKey: .excludedSeconds) ?? 0
        lastSeen = try c.decodeIfPresent(Date.self, forKey: .lastSeen) ?? start
        resumedAfterAbsence = try c.decodeIfPresent(Bool.self, forKey: .resumedAfterAbsence) ?? false
    }
}

/// Réglages de l'app.
struct Preferences: Codable {
    var writeCalendarID: String?
    var writeToCalendar: Bool
    var idleMinutes: Int
    var longRunHours: Int
    var claudePath: String?

    init() {
        writeCalendarID = nil
        writeToCalendar = true
        idleMinutes = 15
        longRunHours = 4
        claudePath = nil
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        writeCalendarID = try c.decodeIfPresent(String.self, forKey: .writeCalendarID)
        writeToCalendar = try c.decodeIfPresent(Bool.self, forKey: .writeToCalendar) ?? true
        idleMinutes = try c.decodeIfPresent(Int.self, forKey: .idleMinutes) ?? 15
        longRunHours = try c.decodeIfPresent(Int.self, forKey: .longRunHours) ?? 4
        claudePath = try c.decodeIfPresent(String.self, forKey: .claudePath)
    }
}

/// Tout ce que l'app enregistre, dans un seul fichier JSON.
struct AppData: Codable {
    var clients: [Client]
    var sessions: [Session]
    var objectives: [ObjectiveRecord]
    var running: RunningTimer?
    var selectedClientID: UUID?
    var settings: Preferences
    /// Séances dont l'événement a été supprimé dans l'agenda : plus comptées, gardées ici en cas d'erreur.
    /// Une séance revient si son événement réapparaît.
    var trash: [Session]
    /// Factures déposées (jours facturés par client et par mois).
    var invoices: [InvoiceRecord]

    /// Données de départ : Tamtam (premier client freelance) et Perso.
    static func initial() -> AppData {
        let tamtam = Client(name: "Tamtam", emailDomain: "tamtam.ai")
        let perso = Client(name: "Perso")
        return AppData(clients: [tamtam, perso], sessions: [], objectives: [], running: nil,
                       selectedClientID: tamtam.id, settings: Preferences())
    }

    init(clients: [Client], sessions: [Session], objectives: [ObjectiveRecord], running: RunningTimer?,
         selectedClientID: UUID?, settings: Preferences, trash: [Session] = [], invoices: [InvoiceRecord] = []) {
        self.clients = clients
        self.sessions = sessions
        self.objectives = objectives
        self.running = running
        self.selectedClientID = selectedClientID
        self.settings = settings
        self.trash = trash
        self.invoices = invoices
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clients = try c.decodeIfPresent([Client].self, forKey: .clients) ?? []
        sessions = try c.decodeIfPresent([Session].self, forKey: .sessions) ?? []
        objectives = try c.decodeIfPresent([ObjectiveRecord].self, forKey: .objectives) ?? []
        running = try c.decodeIfPresent(RunningTimer.self, forKey: .running)
        selectedClientID = try c.decodeIfPresent(UUID.self, forKey: .selectedClientID)
        settings = try c.decodeIfPresent(Preferences.self, forKey: .settings) ?? Preferences()
        trash = try c.decodeIfPresent([Session].self, forKey: .trash) ?? []
        invoices = try c.decodeIfPresent([InvoiceRecord].self, forKey: .invoices) ?? []
    }
}

/// Un rendez-vous du jour lu dans l'agenda.
struct AgendaItem: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    /// Domaines e-mail des participants, pour deviner le client.
    let domains: [String]
}

/// Créneau de travail planifié dans l'agenda (ex. « tamtam » de 14:00 à 16:00), pas encore une séance.
struct PlannedSlot: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
}

/// Décompte de la semaine pour un client qui a un objectif d'heures.
struct WeekBalance: Equatable {
    let target: TimeInterval
    /// Séances de la semaine, chrono en cours compris.
    let done: TimeInterval
    /// Créneaux planifiés restants (la partie à venir seulement).
    let planned: TimeInterval

    /// Temps qui n'est ni fait ni planifié.
    var missing: TimeInterval { max(0, target - done - planned) }

    /// Écart entre fait + planifié et l'objectif : positif = planifié en trop, négatif = reste à caser.
    var gap: TimeInterval { done + planned - target }
}

/// Proposition d'allonger un créneau planifié pour tenir l'objectif de la semaine.
struct ExtensionProposal: Equatable {
    let clientID: UUID
    let slot: PlannedSlot
    let newEnd: Date
    let missing: TimeInterval
}
