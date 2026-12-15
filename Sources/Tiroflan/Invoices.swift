import Foundation
import PDFKit

/// Ce que Tiroflan a lu dans le PDF d'une facture, en attente de validation.
struct ParsedInvoice: Equatable {
    var number: String
    var periodStart: Date
    var periodEnd: Date
    var days: Double
    /// Client reconnu à son nom dans la facture ; nil = à choisir.
    var clientID: UUID?
    var source: URL
}

/// Lecture d'une facture PDF : numéro (« 2026-003 »), période (« du 02/11/2026 au 30/11/2026 »)
/// et jours facturés (lignes « 11 jour … » ; les autres lignes, comme un billet de train, sont ignorées).
enum InvoiceReader {
    enum Failure: Error, Equatable {
        case unreadable, noPeriod, noDays

        var message: String {
            switch self {
            case .unreadable: return "Ce PDF ne contient pas de texte lisible."
            case .noPeriod: return "Période introuvable (« du JJ/MM/AAAA au JJ/MM/AAAA »)."
            case .noDays: return "Aucune ligne en jours trouvée (ex. « 11 jour »)."
            }
        }
    }

    static func read(_ url: URL, clients: [Client]) -> Result<ParsedInvoice, Failure> {
        guard let doc = PDFDocument(url: url), let text = doc.string, !text.isEmpty else { return .failure(.unreadable) }
        return parse(text, fallbackNumber: url.deletingPathExtension().lastPathComponent, clients: clients, source: url)
    }

    static func parse(_ text: String, fallbackNumber: String, clients: [Client], source: URL) -> Result<ParsedInvoice, Failure> {
        guard let period = matches(#"du (\d{2}/\d{2}/\d{4}) au (\d{2}/\d{2}/\d{4})"#, in: text).first,
              let start = date(period[1]), let end = date(period[2]) else { return .failure(.noPeriod) }
        let days = matches(#"(?m)^\s*(\d+(?:[.,]\d+)?)\s+jours?\b"#, in: text)
            .compactMap { Double($0[1].replacingOccurrences(of: ",", with: ".")) }
            .reduce(0, +)
        guard days > 0 else { return .failure(.noDays) }
        let number = matches(#"\b(20\d{2}-\d{3,4})\b"#, in: text).first?[1] ?? fallbackNumber
        return .success(ParsedInvoice(number: number, periodStart: start, periodEnd: end, days: days,
                                      clientID: guessClient(in: text, clients: clients), source: source))
    }

    /// Le seul client dont le nom figure dans la facture (« SAS TAMTAM » → Tamtam) ; nil si aucun ou plusieurs.
    static func guessClient(in text: String, clients: [Client]) -> UUID? {
        let haystack = normalized(text)
        let hits = clients.filter { c in
            let name = normalized(c.name)
            guard name.count >= 3 else { return false }
            let pattern = "\\b" + NSRegularExpression.escapedPattern(for: name) + "\\b"
            return haystack.range(of: pattern, options: .regularExpression) != nil
        }
        return hits.count == 1 ? hits[0].id : nil
    }

    private static func normalized(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Fmt.fr)
    }

    private static func date(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Fmt.fr
        f.calendar = Calendar.fr
        f.dateFormat = "dd/MM/yyyy"
        return f.date(from: s)
    }

    /// Groupes capturés de chaque correspondance (indice 0 = correspondance entière).
    private static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { m in
            (0..<m.numberOfRanges).map { i in
                Range(m.range(at: i), in: text).map { String(text[$0]) } ?? ""
            }
        }
    }
}
