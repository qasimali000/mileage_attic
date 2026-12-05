import SwiftUI

struct NotesView: View {
    @Environment(AppState.self) private var appState
    @Environment(NotesStore.self) private var store

    @AppStorage("waitStartedAt") private var waitStartedAt: Double = 0
    @State private var locating = false
    @State private var alert: String?
    @State private var showSettings = false
    @State private var run: RunRequest?
    @State private var location = LocationService()
    @FocusState private var editorFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                editor
                actionRow
                calculateRow
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .background(Color.cream.ignoresSafeArea())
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
        }
    }

    // MARK: Sections

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                FieldLabel(text: "Notes · one postcode per line")
                Spacer()
                if editorFocused {
                    Button("Done") { editorFocused = false }
                        .font(.system(size: 14, weight: .bold))
                }
            }
            TextEditor(text: Binding(
                get: { store.selected.text },
                set: { var m = store.selected; m.text = $0; store.selected = m }
            ))
            .focused($editorFocused)
            .font(.mono(15))
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .scrollContentBackground(.hidden)
            .padding(10)
            .overlay(alignment: .topLeading) {
                if store.selected.text.isEmpty {
                    Text("24 November\nGL1 1YF\nGL1 4SY - 30 min wait\nGL4 6HG")
                        .font(.mono(15))
                        .foregroundStyle(Color.ink.opacity(0.3))
                        .padding(.horizontal, 15)
                        .padding(.vertical, 18)
                        .allowsHitTesting(false)
                }
            }
            .chunkyCard()
        }
        .padding(.top, 8)
    }

    private var actionRow: some View {
        HStack(spacing: 12) {
            Button {
                Task { await addCurrentStop() }
            } label: {
                Label(locating ? "Locating…" : "Add stop here", systemImage: "location.fill")
            }
            .buttonStyle(PillButtonStyle(fill: .white))
            .disabled(locating)

            waitButton
        }
        .labelStyle(.titleAndIcon)
    }

    @ViewBuilder
    private var waitButton: some View {
        if waitStartedAt > 0 {
            Button { stopWait() } label: {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Label(Self.clock(ctx.date.timeIntervalSince1970 - waitStartedAt), systemImage: "stop.fill")
                        .monospacedDigit()
                }
            }
            .buttonStyle(PillButtonStyle(fill: .atticGreen))
        } else {
            Button { startWait() } label: {
                Label("Start wait", systemImage: "timer")
            }
            .buttonStyle(PillButtonStyle(fill: .white))
        }
    }

    private var calculateRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                FieldLabel(text: "£/mile")
                TextField("0.45", value: Binding(
                    get: { store.selected.ratePerMile },
                    set: { var m = store.selected; m.ratePerMile = $0; store.selected = m }
                ), format: .number.precision(.fractionLength(2)))
                .keyboardType(.decimalPad)
                .font(.mono(16))
                .frame(width: 70)
                .chunkyField()
            }
            Button {
                editorFocused = false
                startRun()
            } label: {
                Text("Calculate")
            }
            .buttonStyle(PillButtonStyle())
            .padding(.top, 18)
            .disabled(store.selected.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Menu {
                ForEach(store.sortedMonths) { m in
                    Button {
                        store.select(m.id)
                    } label: {
                        if m.id == store.selectedID { Label(m.title, systemImage: "checkmark") } else { Text(m.title) }
                    }
                }
                Divider()
                Button("Add earlier month", systemImage: "calendar.badge.plus") { store.addPreviousMonth() }
            } label: {
                HStack(spacing: 4) {
                    Text(store.selected.title).font(.system(size: 18, weight: .black))
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(Color.ink)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { showSettings = true } label: { Image(systemName: "person.crop.circle") }
        }
    }

    // MARK: Actions

    private func addCurrentStop() async {
        locating = true
        defer { locating = false }
        do {
            let pc = try await location.currentPostcode()
            store.appendStop(pc)
        } catch {
            alert = error.localizedDescription
        }
    }

    private func startWait() {
        guard store.selected.text.components(separatedBy: "\n").contains(where: NotesStore.isPostcodeLine) else {
            alert = "Add the stop you're waiting at first."
            return
        }
        waitStartedAt = Date().timeIntervalSince1970
    }

    private func stopWait() {
        let minutes = Int((Date().timeIntervalSince1970 - waitStartedAt) / 60)
        waitStartedAt = 0
        if minutes < 1 {
            alert = "Wait was under a minute, so nothing was added."
        } else {
            store.appendWait(minutes: minutes)
        }
    }

    private func startRun() {
        let m = store.selected
        run = RunRequest(input: .notes(m.text), ratePerMile: m.ratePerMile > 0 ? m.ratePerMile : NotesStore.defaultRate,
                         name: appState.name, month: m.monthName)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct RunRequest: Identifiable {
    let id = UUID()
    let input: API.Input
    let ratePerMile: Double
    let name: String
    let month: String
    /// Called with the finished result, e.g. so the daily log can keep miles the server worked out.
    var onDone: (@MainActor (CalcResult) -> Void)? = nil
}
