import SwiftUI

struct SignInScreen: View {
    @Environment(Model.self) private var model
    @State private var server = API.shared.server
    @State private var email = UserDefaults.standard.string(forKey: "email") ?? ""
    @State private var password = ""
    @State private var error = ""
    @State private var busy = false

    var body: some View {
        VStack(spacing: 14) {
            Text("TAXI").font(.system(size: 24, weight: .heavy)).tracking(4).foregroundStyle(Color.onTaxi)
                .padding(.horizontal, 18).padding(.vertical, 8).background(Color.taxi, in: .rect(cornerRadius: 8))
            Text("Sign in").font(.title2.bold())
            Group {
                TextField("Server, e.g. taxi.example.co.uk", text: $server).keyboardType(.URL).textContentType(.URL)
                TextField("Email", text: $email).keyboardType(.emailAddress).textContentType(.username)
                SecureField("Password", text: $password).textContentType(.password)
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(12).background(Color.surface2, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line))
            if let message = error.isEmpty ? model.notice : error { Text(message).foregroundStyle(Color.bad).font(.subheadline.bold()) }
            BigButton(busy ? "Signing in…" : "Sign in", .taxi, ink: .onTaxi, action: signIn)
                .disabled(busy || server.isEmpty || email.isEmpty || password.isEmpty)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.bg)
    }

    private func signIn() {
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                try await model.signIn(server: server, email: email, password: password)
                UserDefaults.standard.set(email, forKey: "email")
            } catch { self.error = error.localizedDescription }
        }
    }
}
