import SwiftUI

struct RunView: View {
    let request: RunRequest

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var progress: [JourneyProgress] = []
    @State private var total = 0
    @State private var warnings: [String] = []
    @State private var result: CalcResult?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let result {
                        ResultsSection(result: result, request: request)
                    } else if let error {
                        Text(error)
                            .font(.system(size: 15, weight: .semibold))
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .chunkyCard(fill: .atticOrange.opacity(0.4))
                    } else {
                        progressSection
                    }
                    if !warnings.isEmpty { warningsSection }
                }
                .padding(20)
            }
            .background(Color.cream.ignoresSafeArea())
            .navigationTitle(result == nil ? "Calculating" : "Your claim")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.cream, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(result == nil && error == nil ? "Cancel" : "Close") { dismiss() }
                }
            }
        }
        .interactiveDismissDisabled(result == nil && error == nil)
        .task { await calculate() }
    }

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if total > 0 {
                Text("\(progress.count) of \(total) journeys")
                    .font(.display(22))
                ProgressView(value: Double(progress.count), total: Double(total))
                    .tint(.atticGreen)
                    .scaleEffect(x: 1, y: 2.5)
                    .padding(.vertical, 6)
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Reading your notes…").font(.display(20))
                }
            }
            Text("Journeys already worked out are instant. New ones take a moment each.")
                .font(.mono(12))
                .foregroundStyle(Color.ink.opacity(0.7))
            VStack(spacing: 0) {
                ForEach(Array(progress.reversed().prefix(30).enumerated()), id: \.offset) { _, p in
                    HStack {
                        Text("\(p.from) → \(p.to)").font(.mono(13))
                        Spacer()
                        Text(p.miles.map { String(format: "%.2f mi", $0) } ?? "—")
                            .font(.mono(13).weight(.bold))
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)
                    Divider().overlay(Color.rule)
                }
            }
            .chunkyCard()
        }
    }

    private var warningsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(text: "Skipped lines (\(warnings.count))")
            ForEach(Array(warnings.enumerated()), id: \.offset) { _, w in
                Text(w).font(.mono(12))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .chunkyCard(fill: .atticOrange.opacity(0.25), shadow: 3)
    }

    private func calculate() async {
        guard let token = appState.token else { return }
        do {
            for try await event in API.calculate(token: token, input: request.input, ratePerMile: request.ratePerMile,
                                                 name: request.name, month: request.month) {
                switch event {
                case .warning(let w): warnings.append(w)
                case .progress(let p):
                    total = p.total
                    progress.append(p)
                case .done(let r):
                    if r.rows.isEmpty {
                        error = "No journeys found. Each day needs a date line (e.g. \"24 November\") followed by at least two postcodes."
                    } else {
                        result = r
                        request.onDone?(r)
                    }
                }
            }
        } catch is CancellationError {
        } catch let failure as API.Failure where failure.status == 401 {
            dismiss()
            appState.sessionExpired()
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

struct ResultsSection: View {
    let result: CalcResult
    let request: RunRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let s = result.summary { summaryCard(s) }
            if let url = csvFile() {
                ShareLink(item: url) {
                    Label("Share CSV", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(PillButtonStyle(fill: .atticGreen))
            }
            dailyCard
            journeysCard
        }
    }

    private func summaryCard(_ s: Summary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(money(s.grandTotal)).font(.display(40))
            FieldLabel(text: "Grand total")
            Checkerboard().padding(.vertical, 4)
            line("Miles", String(format: "%.2f", s.totalMiles))
            line("Mileage @ \(money(s.ratePerMile))/mi", money(s.totalAmount))
            line("Waiting \(Self.duration(s.totalWaitMinutes))", money(s.totalWaitAmount))
        }
        .padding(18)
        .chunkyCard(fill: .atticOrange)
    }

    private var dailyCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            FieldLabel(text: "By day").padding(12)
            ForEach(Array(result.daily.enumerated()), id: \.offset) { _, d in
                HStack {
                    Text(d.date).font(.system(size: 14, weight: .heavy)).textCase(.uppercase)
                    Spacer()
                    Text(String(format: "%.2f mi", d.miles)).font(.mono(13))
                    Text(money(d.amount)).font(.mono(13).weight(.bold)).frame(width: 80, alignment: .trailing)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                Divider().overlay(Color.rule)
            }
        }
        .chunkyCard()
    }

    private var journeysCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            FieldLabel(text: "Journeys (\(result.rows.count))").padding(12)
            ForEach(Array(result.rows.enumerated()), id: \.offset) { _, r in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("\(r.from) → \(r.to)").font(.mono(13))
                        Spacer()
                        Text(r.miles.map { String(format: "%.2f", $0) } ?? "—").font(.mono(13).weight(.bold))
                    }
                    HStack(spacing: 8) {
                        Text(r.date)
                        if !r.waitTime.isEmpty { Text("wait \(r.waitTime) · \(r.waitAmount)") }
                        if r.miles == nil { Text(r.status).foregroundStyle(.red) }
                    }
                    .font(.mono(11))
                    .foregroundStyle(Color.ink.opacity(0.65))
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                Divider().overlay(Color.rule)
            }
        }
        .chunkyCard()
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 15, weight: .semibold))
            Spacer()
            Text(value).font(.mono(15).weight(.bold))
        }
    }

    private func money(_ v: Double) -> String { String(format: "£%.2f", v) }

    static func duration(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    /// Same naming as the web app: name_month_mileage.csv
    private func csvFile() -> URL? {
        let slug = { (s: String) in
            s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "_")
        }
        let parts = [slug(request.name), slug(request.month), "mileage"].filter { !$0.isEmpty }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(parts.joined(separator: "_") + ".csv")
        do {
            try result.csv.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
