import Foundation
import Observation

/// One month of raw notes, in exactly the format the web app parses.
struct MonthNotes: Codable, Identifiable, Hashable {
    let id: String          // "2026-11"
    var text: String
    var ratePerMile: Double

    var title: String {     // "November 2026"
        guard let date = MonthNotes.keyFormatter.date(from: id) else { return id }
        return MonthNotes.titleFormatter.string(from: date)
    }

    var monthName: String { // "November", sent to the server for the CSV header
        guard let date = MonthNotes.keyFormatter.date(from: id) else { return id }
        return MonthNotes.monthFormatter.string(from: date)
    }

    static let keyFormatter = formatter("yyyy-MM")
    static let titleFormatter = formatter("MMMM yyyy")
    static let monthFormatter = formatter("MMMM")

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = format
        return f
    }
}

@MainActor
@Observable
final class NotesStore {
    static let defaultRate = 0.45

    private(set) var months: [MonthNotes] = []
    var selectedID: String

    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("notes.json")
    }()

    init() {
        selectedID = MonthNotes.keyFormatter.string(from: Date())
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([MonthNotes].self, from: data) {
            months = saved
        }
        ensureMonth(selectedID)
    }

    var selected: MonthNotes {
        get { months.first { $0.id == selectedID } ?? MonthNotes(id: selectedID, text: "", ratePerMile: Self.defaultRate) }
        set {
            if let i = months.firstIndex(where: { $0.id == newValue.id }) {
                months[i] = newValue
            } else {
                months.append(newValue)
            }
            save()
        }
    }

    /// Months newest first, for the picker.
    var sortedMonths: [MonthNotes] { months.sorted { $0.id > $1.id } }

    func select(_ id: String) {
        ensureMonth(id)
        selectedID = id
    }

    func addPreviousMonth() {
        let oldest = months.map(\.id).min() ?? selectedID
        guard let date = MonthNotes.keyFormatter.date(from: oldest),
              let prev = Calendar.current.date(byAdding: .month, value: -1, to: date) else { return }
        select(MonthNotes.keyFormatter.string(from: prev))
    }

    // MARK: Editing helpers (keep output parseable by webapp/app.py parse_notes)

    private static let dayHeaderFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMMM"   // "24 November", matches DATE_RE
        return f
    }()

    /// Appends a postcode as today's next stop, adding today's date header if it isn't the latest one.
    func appendStop(_ postcode: String, on date: Date = Date()) {
        var notes = selected
        let header = Self.dayHeaderFormatter.string(from: date)
        var text = notes.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.lastDateHeader(in: text)?.caseInsensitiveCompare(header) != .orderedSame {
            text += text.isEmpty ? header : "\n\n\(header)"
        }
        text += "\n\(postcode)\n"
        notes.text = text
        selected = notes
    }

    /// Appends "- 1 hour 10 minutes wait" to the last postcode line (the wait attaches to the journey leaving that stop).
    @discardableResult
    func appendWait(minutes: Int) -> Bool {
        guard minutes > 0 else { return false }
        var notes = selected
        var lines = notes.text.components(separatedBy: "\n")
        guard let i = lines.lastIndex(where: { Self.isPostcodeLine($0) }) else { return false }
        lines[i] = lines[i].trimmingCharacters(in: .whitespaces) + " - " + Self.waitPhrase(minutes)
        notes.text = lines.joined(separator: "\n")
        selected = notes
        return true
    }

    static func waitPhrase(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        var parts: [String] = []
        if h > 0 { parts.append("\(h) \(h == 1 ? "hour" : "hours")") }
        if m > 0 { parts.append("\(m) \(m == 1 ? "minute" : "minutes")") }
        return parts.joined(separator: " ") + " wait"
    }

    private static let postcodeRegex = try! NSRegularExpression(pattern: #"^\s*[A-Z]{1,2}\d[A-Z\d]?\s*\d[A-Z]{2}\b"#, options: .caseInsensitive)
    private static let dateRegex = try! NSRegularExpression(
        pattern: #"^\d{1,2}(?:st|nd|rd|th)?\s+(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\.?$"#,
        options: .caseInsensitive)

    static func isPostcodeLine(_ line: String) -> Bool {
        postcodeRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }

    static func lastDateHeader(in text: String) -> String? {
        text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { dateRegex.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
    }

    // MARK: Persistence

    private func ensureMonth(_ id: String) {
        guard !months.contains(where: { $0.id == id }) else { return }
        months.append(MonthNotes(id: id, text: "", ratePerMile: Self.defaultRate))
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(months) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
    }
}
