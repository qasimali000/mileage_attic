import Foundation
import Observation

@MainActor
@Observable
final class AppState {
    enum Phase { case loading, signedOut, signedIn }

    var phase: Phase = .loading
    var token: String?
    var email = ""
    var name = ""

    private let nameKey = "accountName"
    private let emailKey = "accountEmail"

    func bootstrap() async {
        guard let saved = Keychain.load() else {
            phase = .signedOut
            return
        }
        token = saved
        name = UserDefaults.standard.string(forKey: nameKey) ?? ""
        email = UserDefaults.standard.string(forKey: emailKey) ?? ""
        phase = .signedIn
        // Refresh in the background; only a 401 signs the user out (offline is fine).
        do {
            let me = try await API.me(token: saved)
            email = me.email
            if let n = me.name, !n.isEmpty { name = n }
            persistProfile()
        } catch let failure as API.Failure where failure.status == 401 {
            clear()
        } catch {}
    }

    func signIn(password: String, name: String, email: String, phone: String) async throws {
        let result = try await API.register(password: password, name: name, email: email, phone: phone)
        Keychain.save(result.token)
        token = result.token
        self.email = result.email
        self.name = result.name
        persistProfile()
        phase = .signedIn
    }

    func signOut() async {
        if let token { await API.logout(token: token) }
        clear()
    }

    func deleteAccount() async throws {
        guard let token else { return }
        try await API.deleteAccount(token: token)
        clear()
    }

    func sessionExpired() {
        clear()
    }

    private func persistProfile() {
        UserDefaults.standard.set(name, forKey: nameKey)
        UserDefaults.standard.set(email, forKey: emailKey)
    }

    private func clear() {
        Keychain.delete()
        token = nil
        email = ""
        name = ""
        UserDefaults.standard.removeObject(forKey: nameKey)
        UserDefaults.standard.removeObject(forKey: emailKey)
        phase = .signedOut
    }
}
