import SwiftUI

/// Log postcodes as you go. Each stop is saved on the phone and each leg's miles are worked out
/// as soon as it's added, so the month's CSV exports straight away.
struct DailyLogView: View {
    /// Switches to the Bulk Notes tab (after "Copy to bulk notes").
    var openBulk: () -> Void = {}

    @Environment(AppState.self) private var appState
    @Environment(LogStore.self) private var log
    @Environment(NotesStore.self) private var notes

    @AppStorage("logWaitStartedAt") private var waitStartedAt: Double = 0
    @AppStorage("logWaitDay") private var waitDay = ""
    @AppStorage("logRatePerMile") private var ratePerMile = NotesStore.defaultRate

    @State private var date = Date()
    @State private var postcode = ""
    @State private var note = ""
    @State private var newTrip = false
    @State private var month = LogStore.monthKey(Date())
    @State private var didPickMonth = false
    @State private var locating = false
    @State private var alert: String?
    @State private var showSettings = false
    @State private var run: RunRequest?
    @State private var legFails: [String: String] = [:]   // leg key -> reason, this session only
    @State private var fetching: Set<String> = []
    @State private var confirmClear = false
    @State private var confirmReplaceNotes = false
    @State private var editingStop: LogStop?
    @State private var noteDraft = ""
    @State private var location = LocationService()
    @FocusState private var focus: Field?

    private enum Field { case postcode, note }

    private var day: String { LogStore.dayKey(date) }

    var body: some View {
        NavigationStack {
            List {
                addSection
                stopsSection
                monthSection
            }
            .scrollContentBackground(.hidden)
            .background(Color.cream.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .toolbar { toolbar }
            .toolbarBackground(Color.cream, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(item: $run) { RunView(request: $0) }
            .alert("Heads up", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alert ?? "")
            }
            .alert("Note for \(editingStop?.postcode ?? "")",
                   isPresented: Binding(get: { editingStop != nil }, set: { if !$0 { editingStop = nil } })) {
                TextField("e.g. 30 min wait", text: $noteDraft)
                Button("Save") {
                    if let stop = editingStop { log.updateNote(noteDraft.trimmingCharacters(in: .whitespaces), for: stop.id, on: day) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete every stop logged in \(LogStore.title(forMonth: month))?",
                                isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear month", role: .destructive) { log.clearMonth(month) }
            } message: {
                Text("Export the CSV first. This can't be undone.")
            }
            .confirmationDialog("Replace the bulk notes for \(LogStore.title(forMonth: month))?",
                                isPresented: $confirmReplaceNotes, titleVisibility: .visible) {
                Button("Replace notes", role: .destructive) { copyToBulkNotes() }
            } message: {
                Text("That month already has notes. They'll be replaced with this log.")
            }
            .task(id: [day] + log.stops(on: day).map { $0.postcode + ($0.newTrip ? "|new" : "") }) { await fetchMissingLegs() }
            .onAppear(perform: pickDefaultMonth)
        }
    }

    // MARK: Add a stop

    private var addSection: some View {
        Section {
            DatePicker("Date", selection: $date, in: ...Date.now.addingTimeInterval(86_400), displayedComponents: .date)
                .font(.system(size: 16, weight: .semibold))

            HStack {
                TextField("Postcode, e.g. GL1 1YF", text: $postcode)
                    .font(.mono(17).weight(.bold))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focus, equals: .postcode)
                    .onSubmit { focus = .note }
                Button {
                    Task { await locate() }
                } label: {
                    Image(systemName: locating ? "location.circle" : "location.fill")
                        .font(.system(size: 18, weight: .bold))
                }
                .buttonStyle(.borderless)
                .disabled(locating)
                .accessibilityLabel("Use my location")
            }

            TextField("Note, e.g. 30 min wait (optional)", text: $note)
                .font(.mono(15))
                .submitLabel(.done)
                .focused($focus, equals: .note)
                .onSubmit(addStop)

            if !log.stops(on: day).isEmpty {
                Toggle(isOn: $newTrip) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Start a new trip").font(.system(size: 15, weight: .semibold))
                        Text("No journey from the previous stop").font(.system(size: 12)).foregroundStyle(Color.ink.opacity(0.6))
                    }
                }
                .tint(.atticGreen)
            }

            HStack(spacing: 12) {
                Button(action: addStop) { Label("Add stop", systemImage: "plus") }
                    .buttonStyle(PillButtonStyle(fill: .atticGreen))
                waitButton
            }
            .labelStyle(.titleAndIcon)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 4))
        } header: {
            FieldLabel(text: "Add a stop")
        }
    }

    @ViewBuilder
    private var waitButton: some View {
        if waitStartedAt > 0 {
            Button(action: stopWait) {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Label(NotesView.clock(ctx.date.timeIntervalSince1970 - waitStartedAt), systemImage: "stop.fill")
                        .monospacedDigit()
                }
            }
            .buttonStyle(PillButtonStyle(fill: .atticOrange))
        } else {
            Button(action: startWait) { Label("Wait", systemImage: "timer") }
                .buttonStyle(PillButtonStyle(fill: .white))
        }
    }

    // MARK: The day's stops

    private var stopsSection: some View {
        let stops = log.stops(on: day)
        return Section {
            if stops.isEmpty {
                Text("No stops logged for this day yet.")
                    .font(.mono(13))
                    .foregroundStyle(Color.ink.opacity(0.6))
            } else {
                ForEach(Array(stops.enumerated()), id: \.element.id) { i, stop in
                    stopRow(stop, previous: i > 0 ? stops[i - 1] : nil)
                        .swipeActions(edge: .leading) {
                            Button {
                                noteDraft = stop.note
                                editingStop = stop
                            } label: { Label("Note", systemImage: "square.and.pencil") }
                            .tint(.atticOrange)
                            if i > 0 {
                                Button {
                                    log.toggleNewTrip(for: stop.id, on: day)
                                } label: {
                                    Label(stop.newTrip ? "Join trip" : "New trip",
                                          systemImage: stop.newTrip ? "arrow.up.to.line" : "arrow.down.to.line")
                                }
                                .tint(.ink)
                            }
                        }
                }
                .onDelete { log.delete(at: $0, on: day) }
                .onMove { log.move(from: $0, to: $1, on: day) }
            }
        } header: {
            HStack {
                FieldLabel(text: "Stops · \(LogStore.title(forDay: day))")
                Spacer()
                if stops.count > 1 { EditButton().font(.system(size: 13, weight: .bold)).textCase(nil) }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if log.total(on: day).journeys > 0 {
                    let t = log.total(on: day)
                    Text(String(format: "Day total: %.2f mi", t.miles) + (t.pending > 0 ? " (+\(t.pending) pending)" : ""))
                        .font(.mono(13).weight(.bold))
                        .foregroundStyle(Color.ink)
                }
                Text("Stops are chained in order: each one is a journey from the stop above. A wait note counts towards the journey leaving that stop. Swipe right to edit a note or start a new trip from a stop, left to delete.")
                    .font(.system(size: 12))
            }
        }
    }

    private func stopRow(_ stop: LogStop, previous: LogStop?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if previous != nil && stop.newTrip {
                Text("— new trip —")
                    .font(.mono(11).weight(.bold))
                    .textCase(.uppercase)
                    .foregroundStyle(Color.ink.opacity(0.65))
            } else if let previous {
                legLine(from: previous.postcode, to: stop.postcode)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(stop.postcode).font(.mono(16).weight(.bold))
                if !stop.note.isEmpty {
                    Text(stop.note).font(.mono(12)).foregroundStyle(Color.ink.opacity(0.7)).lineLimit(2)
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func legLine(from: String, to: String) -> some View {
        let key = LogStore.legKey(from, to)
        Group {
            if let miles = log.miles(from: from, to: to) {
                Text(String(format: "↑ %.2f mi", miles))
            } else if let reason = legFails[key] {
                HStack(spacing: 8) {
                    Text("↑ \(reason)").foregroundStyle(.red)
                    Button("Retry") {
                        legFails[key] = nil
                        Task { await fetchMissingLegs() }
                    }
                    .buttonStyle(.borderless)
                    .font(.mono(11).weight(.bold))
                }
            } else if fetching.contains(key) {
                Text("↑ working out miles…")
            } else {
                Text("↑ miles pending (worked out when online)")
            }
        }
        .font(.mono(11))
        .foregroundStyle(Color.ink.opacity(0.65))
    }

    // MARK: Month export

    private var monthOptions: [String] {
        Set(log.loggedMonths + [LogStore.monthKey(Date()), month]).sorted(by: >)
    }

    private var monthSection: some View {
        let days = log.days(inMonth: month)
        let totals = days.map { log.total(on: $0) }
        let miles = totals.reduce(0.0) { $0 + $1.miles }
        let pending = totals.reduce(0) { $0 + $1.pending }
        return Section {
            Picker("Month", selection: $month) {
                ForEach(monthOptions, id: \.self) { Text(LogStore.title(forMonth: $0)).tag($0) }
            }
            .pickerStyle(.menu)
            .font(.system(size: 16, weight: .semibold))

            if days.isEmpty {
                Text("Nothing logged for \(LogStore.title(forMonth: month)) yet.")
                    .font(.mono(13))
                    .foregroundStyle(Color.ink.opacity(0.6))
            } else {
                ForEach(days, id: \.self) { d in
                    let t = log.total(on: d)
                    Button {
                        if let picked = LogStore.dayFormatter.date(from: d) { date = picked }
                    } label: {
                        HStack {
                            Text(LogStore.title(forDay: d)).font(.system(size: 14, weight: .heavy)).textCase(.uppercase)
                            Spacer()
                            Text(dayDetail(d, t)).font(.mono(12))
                        }
                    }
                    .foregroundStyle(Color.ink)
                }
                HStack {
                    Text("Total so far").font(.system(size: 14, weight: .heavy)).textCase(.uppercase)
                    Spacer()
                    Text(String(format: "%.2f mi", miles) + (pending > 0 ? " (+\(pending))" : ""))
                        .font(.mono(13).weight(.bold))
                }
            }

            HStack {
                FieldLabel(text: "£ / mile")
                Spacer()
                TextField("0.45", value: $ratePerMile, format: .number.precision(.fractionLength(2)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(.mono(16))
                    .frame(width: 80)
            }

            VStack(spacing: 12) {
                Button(action: export) { Label("Export CSV", systemImage: "square.and.arrow.up") }
                    .buttonStyle(PillButtonStyle())
                    .disabled(days.isEmpty)
                Button {
                    if notes.months.first(where: { $0.id == month })?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                        confirmReplaceNotes = true
                    } else {
                        copyToBulkNotes()
                    }
                } label: { Label("Copy to bulk notes", systemImage: "doc.on.doc") }
                    .buttonStyle(PillButtonStyle(fill: .white))
                    .disabled(days.isEmpty)
                Button("Clear month", role: .destructive) { confirmClear = true }
                    .font(.system(size: 14, weight: .bold))
                    .buttonStyle(.borderless)
                    .disabled(days.isEmpty)
            }
            .labelStyle(.titleAndIcon)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 10, leading: 0, bottom: 10, trailing: 4))
        } header: {
            FieldLabel(text: "Month export")
        }
    }

    private func dayDetail(_ day: String, _ t: (miles: Double, pending: Int, journeys: Int)) -> String {
        let count = log.stops(on: day).count
        if t.journeys == 0 { return "\(count) stop\(count == 1 ? "" : "s") · needs 2+" }
        return "\(count) stops · " + String(format: "%.2f mi", t.miles) + (t.pending > 0 ? " (+\(t.pending))" : "")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Text("Daily Log").font(.system(size: 18, weight: .black))
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { showSettings = true } label: { Image(systemName: "person.crop.circle") }
        }
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Done") { focus = nil }
        }
    }

    // MARK: Actions

    private func addStop() {
        guard let pc = LogStore.normalise(postcode) else {
            alert = postcode.trimmingCharacters(in: .whitespaces).isEmpty
                ? "Type a postcode or tap the location button."
                : "\"\(postcode)\" doesn't look like a UK postcode."
            return
        }
        log.add(pc, note: note.trimmingCharacters(in: .whitespaces), newTrip: newTrip, on: day)
        postcode = ""
        note = ""
        newTrip = false
        month = String(day.prefix(7))
        focus = .postcode
    }

    private func locate() async {
        locating = true
        defer { locating = false }
        do {
            postcode = try await location.currentPostcode()
            focus = .note
        } catch {
            alert = error.localizedDescription
        }
    }

    private func startWait() {
        guard !log.stops(on: day).isEmpty else {
            alert = "Add the stop you're waiting at first."
            return
        }
        waitDay = day
        waitStartedAt = Date().timeIntervalSince1970
    }

    private func stopWait() {
        let minutes = Int((Date().timeIntervalSince1970 - waitStartedAt) / 60)
        waitStartedAt = 0
        if minutes < 1 {
            alert = "Wait was under a minute, so nothing was added."
        } else {
            log.appendWait(minutes: minutes, on: waitDay.isEmpty ? day : waitDay)
        }
    }

    /// Works out miles for any of the day's legs that don't have them yet, one at a time.
    private func fetchMissingLegs() async {
        guard let token = appState.token else { return }
        for leg in log.missingLegs(on: day) {
            let key = LogStore.legKey(leg.from, leg.to)
            guard legFails[key] == nil, !fetching.contains(key) else { continue }
            fetching.insert(key)
            defer { fetching.remove(key) }
            do {
                let r = try await API.distance(token: token, from: leg.from, to: leg.to)
                if let miles = r.miles {
                    log.setMiles(miles, from: leg.from, to: leg.to)
                } else {
                    legFails[key] = Self.reason(r.status)
                }
            } catch let failure as API.Failure where failure.status == 401 {
                appState.sessionExpired()
                return
            } catch {
                return   // offline or cancelled: leave it pending, export works it out
            }
        }
    }

    static func reason(_ status: String) -> String {
        if status.hasPrefix("invalid_postcode("), let pc = status.split(separator: "(").last?.dropLast() {
            return "\(pc) not found"
        }
        return "couldn't work out miles"
    }

    private func pickDefaultMonth() {
        guard !didPickMonth else { return }
        didPickMonth = true
        let current = LogStore.monthKey(Date())
        // At the start of a month, open on last month if this one is still empty.
        if log.days(inMonth: current).isEmpty, let latest = log.loggedMonths.first {
            month = latest
        }
    }

    private func export() {
        let journeys = log.journeys(inMonth: month)
        guard !journeys.isEmpty else {
            alert = "No journeys yet. Each day needs at least two stops."
            return
        }
        let store = log
        run = RunRequest(
            input: .journeys(journeys),
            ratePerMile: ratePerMile > 0 ? ratePerMile : NotesStore.defaultRate,
            name: appState.name,
            month: LogStore.title(forMonth: month),
            onDone: { result in
                // Keep any miles the server just worked out (pending legs).
                for row in result.rows {
                    if let miles = row.miles { store.setMiles(miles, from: row.from, to: row.to) }
                }
            }
        )
    }

    private func copyToBulkNotes() {
        notes.select(month)
        var m = notes.selected
        m.text = log.notesText(inMonth: month) + "\n"
        m.ratePerMile = ratePerMile > 0 ? ratePerMile : NotesStore.defaultRate
        notes.selected = m
        openBulk()
    }
}
