import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var confirmDelete = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Account") {
                    LabeledContent("Name", value: appState.name)
                    LabeledContent("Email", value: appState.email)
                }
                Section("Rates") {
                    LabeledContent("Mileage (default)", value: "£0.45 / mile")
                    LabeledContent("Waiting", value: "£13.40 / hour")
                }
                Section {
                    Link("Privacy policy", destination: API.baseURL.appendingPathComponent("privacy"))
                    #if DEBUG
                    LabeledContent("Server", value: API.baseURL.absoluteString)
                    #endif
                }
                Section {
                    Button("Sign out") {
                        Task {
                            await appState.signOut()
                            dismiss()
                        }
                    }
                    Button("Delete account", role: .destructive) { confirmDelete = true }
                } footer: {
                    if let error { Text(error).foregroundStyle(.red) }
                    else { Text("Your notes stay on this phone. Deleting your account removes your details and usage history from the server.") }
                }
            }
            .disabled(busy)
            .scrollContentBackground(.hidden)
            .background(Color.cream.ignoresSafeArea())
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete account", role: .destructive) { Task { await delete() } }
            } message: {
                Text("This permanently removes your name, email, phone number and run history from the server. It can't be undone.")
            }
        }
    }

    private func delete() async {
        busy = true
        defer { busy = false }
        do {
            try await appState.deleteAccount()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
