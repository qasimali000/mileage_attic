import Foundation
import Observation
import SwiftUI   // remove(atOffsets:) / move(fromOffsets:toOffset:) for List editing

/// One logged stop. Stops on the same day chain in order: each is a journey from the stop before it.
struct LogStop: Codable, Identifiable, Hashable {
    var id = UUID()
    var postcode: String    // normalised, e.g. "GL1 1YF"
    var note: String        // e.g. "30 min wait" — counts towards the journey leaving this stop
}

/// One journey sent to `/calculate` as `journeys` (miles nil = let the server work it out).
struct JourneyInput: Hashable {
    let date: String        // "2 Nov"
    let from: String
    let to: String
    let note: String
    let miles: Double?

    var json: [String: Any] {
        ["date": date, "from": from, "to": to, "note": note, "miles": miles.map { $0 as Any } ?? NSNull()]
    }
}

/// The daily log: postcodes entered on the go, saved on this phone. Separate from the bulk notes (`NotesStore`).
@MainActor
@Observable
final class LogStore {
    private struct File: Codable {
        var days: [String: [LogStop]] = [:]   // "2026-11-02" -> stops in order
        var legs: [String: Double] = [:]      // "GL1 1YF|GL4 6AU" -> driving miles
    }

    private var file = File()

    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("dailylog.json")
    }()

    init() {
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode(File.self, from: data) {
            file = saved
        }
    }

    // MARK: Keys and labels

    static let dayFormatter = formatter("yyyy-MM-dd")
    static let monthFormatter = formatter("yyyy-MM")
    private static let labelFormatter = formatter("d MMM")          // "2 Nov", what the CSV shows
    private static let dayTitleFormatter = formatter("EEE d MMM")   // "Mon 2 Nov"
    private static let monthTitleFormatter = formatter("MMMM yyyy") // "November 2026"

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = format
        return f
    }

    static func dayKey(_ date: Date) -> String { dayFormatter.string(from: date) }
    static func monthKey(_ date: Date) -> String { monthFormatter.string(from: date) }

    static func label(forDay key: String) -> String {
        dayFormatter.date(from: key).map(labelFormatter.string(from:)) ?? key
    }

    static func title(forDay key: String) -> String {
        dayFormatter.date(from: key).map(dayTitleFormatter.string(from:)) ?? key
    }

    static func title(forMonth key: String) -> String {
        monthFormatter.date(from: key).map(monthTitleFormatter.string(from:)) ?? key
    }

    /// "gl11yf" -> "GL1 1YF"; nil if it isn't a UK postcode.
    static func normalise(_ raw: String) -> String? {
        let s = raw.uppercased().filter { !$0.isWhitespace }
        guard s.range(of: #"^[A-Z]{1,2}\d[A-Z\d]?\d[A-Z]{2}$"#, options: .regularExpression) != nil else { return nil }
        return "\(s.dropLast(3)) \(s.suffix(3))"
    }

    static func legKey(_ from: String, _ to: String) -> String { "\(from)|\(to)" }

    // MARK: Reading

    func stops(on day: String) -> [LogStop] { file.days[day] ?? [] }

    func miles(from: String, to: String) -> Double? { file.legs[Self.legKey(from, to)] }

    /// Consecutive stop pairs on a day that have no miles yet.
    func missingLegs(on day: String) -> [(from: String, to: String)] {
        let s = stops(on: day)
        guard s.count > 1 else { return [] }
        return (1..<s.count).compactMap { i in
            miles(from: s[i - 1].postcode, to: s[i].postcode) == nil ? (from: s[i - 1].postcode, to: s[i].postcode) : nil
        }
    }

    /// Miles known so far and how many legs are still pending.
    func total(on day: String) -> (miles: Double, pending: Int) {
        let s = stops(on: day)
        guard s.count > 1 else { return (0, 0) }
        var miles = 0.0, pending = 0
        for i in 1..<s.count {
            if let m = self.miles(from: s[i - 1].postcode, to: s[i].postcode) { miles += m } else { pending += 1 }
        }
        return (miles, pending)
    }

    /// Months that have stops, newest first.
    var loggedMonths: [String] {
        Set(file.days.filter { !$0.value.isEmpty }.keys.map { String($0.prefix(7)) }).sorted(by: >)
    }

    /// Days in a month ("2026-11") that have stops, oldest first.
    func days(inMonth month: String) -> [String] {
        file.days.filter { $0.key.hasPrefix(month + "-") && !$0.value.isEmpty }.keys.sorted()
    }

    func journeys(inMonth month: String) -> [JourneyInput] {
        days(inMonth: month).flatMap { day -> [JourneyInput] in
            let s = stops(on: day)
            guard s.count > 1 else { return [] }
            return (1..<s.count).map { i in
                JourneyInput(date: Self.label(forDay: day), from: s[i - 1].postcode, to: s[i].postcode,
                             note: s[i - 1].note, miles: miles(from: s[i - 1].postcode, to: s[i].postcode))
            }
        }
    }

    /// The month as notes text in the format the bulk notes screen and `parse_notes` read.
    func notesText(inMonth month: String) -> String {
        days(inMonth: month).map { day in
            ([Self.label(forDay: day)] + stops(on: day).map { $0.note.isEmpty ? $0.postcode : "\($0.postcode) - \($0.note)" })
                .joined(separator: "\n")
        }
        .joined(separator: "\n\n")
    }

    // MARK: Editing

    func add(_ postcode: String, note: String, on day: String) {
        file.days[day, default: []].append(LogStop(postcode: postcode, note: note))
        save()
    }

    func delete(at offsets: IndexSet, on day: String) {
        file.days[day]?.remove(atOffsets: offsets)
        if file.days[day]?.isEmpty == true { file.days[day] = nil }
        save()
    }

    func move(from source: IndexSet, to destination: Int, on day: String) {
        file.days[day]?.move(fromOffsets: source, toOffset: destination)
        save()
    }

    func updateNote(_ note: String, for stopID: UUID, on day: String) {
        guard let i = file.days[day]?.firstIndex(where: { $0.id == stopID }) else { return }
        file.days[day]?[i].note = note
        save()
    }

    /// Adds "1 hour 10 minutes wait" to the day's last stop. False if the day has no stops.
    @discardableResult
    func appendWait(minutes: Int, on day: String) -> Bool {
        guard minutes > 0, let last = file.days[day]?.indices.last else { return false }
        let phrase = NotesStore.waitPhrase(minutes)
        let note = file.days[day]![last].note
        file.days[day]![last].note = note.isEmpty ? phrase : "\(note), \(phrase)"
        save()
        return true
    }

    func setMiles(_ miles: Double, from: String, to: String) {
        file.legs[Self.legKey(from, to)] = miles
        save()
    }

    func clearMonth(_ month: String) {
        for day in days(inMonth: month) { file.days[day] = nil }
        save()
    }

    // MARK: Persistence

    private func save() {
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
    }
}
