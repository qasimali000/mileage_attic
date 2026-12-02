import SwiftUI

struct SignInView: View {
    @Environment(AppState.self) private var appState

    @State private var password = ""
    @State private var name = ""
    @State private var email = ""
    @State private var phone = ""
    @State private var busy = false
    @State private var error: String?

    private var canSubmit: Bool {
        !password.isEmpty && name.count >= 2 && email.contains("@") && phone.count >= 10 && !busy
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("The Mileage Attic")
                        .font(.display(34))
                    Text("Postcodes in, claim-ready CSV out.")
                        .font(.mono(13))
                }
                .padding(.top, 40)

                Checkerboard()

                VStack(alignment: .leading, spacing: 14) {
                    field("Access password") {
                        SecureField("Shared password", text: $password)
                            .textContentType(.password)
                    }
                    field("Your name") {
                        TextField("As it should appear on the claim", text: $name)
                            .textContentType(.name)
                    }
                    field("Email") {
                        TextField("Email address", text: $email)
                            .textContentType(.emailAddress)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    field("UK mobile") {
                        TextField("07123 456789", text: $phone)
                            .textContentType(.telephoneNumber)
                            .keyboardType(.phonePad)
                    }

                    if let error {
                        Text(error)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.red)
                    }

                    Button {
                        Task { await submit() }
                    } label: {
                        if busy { ProgressView().tint(.ink) } else { Text("Let me in") }
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(!canSubmit)
                    .opacity(canSubmit ? 1 : 0.5)
                    .padding(.top, 6)
                }
                .padding(18)
                .chunkyCard()

                Link("Privacy policy", destination: API.baseURL.appendingPathComponent("privacy"))
                    .font(.mono(12))
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(text: label)
            content().chunkyField()
        }
    }

    private func submit() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await appState.signIn(password: password, name: name, email: email, phone: phone)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
