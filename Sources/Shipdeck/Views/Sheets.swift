import ShipdeckCore
import SwiftUI

// MARK: - Confirm

/// Asked before anything that is hard to take back: what will change, and how to undo it.
struct ConfirmSheet: View {
    @Environment(\.dismiss) private var dismiss
    let ask: DeckStore.Confirmation

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(ask.title).font(.system(size: 16, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Text(ask.message).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 6).padding(.bottom, 14)
            ForEach(ask.points, id: \.self) { point in
                HStack(alignment: .top, spacing: 10) {
                    IconView(icon: ask.isRisky ? .alert : .arrow).foregroundStyle(ask.isRisky ? Theme.red : Theme.secondary).padding(.top, 1)
                    Text(point).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            }
            Text(ask.reversal).fontWeight(.medium).fixedSize(horizontal: false, vertical: true).padding(.top, ask.points.isEmpty ? 0 : 12).padding(.bottom, 20)
            HStack(spacing: 8) {
                Spacer()
                // Return stays with Cancel when the change can't be undone.
                if ask.isRisky {
                    Button("Cancel") { dismiss() }.buttonStyle(DeckButton()).keyboardShortcut(.defaultAction)
                    Button(ask.button) { dismiss(); ask.run() }.buttonStyle(DeckButton(kind: .risk))
                } else {
                    Button("Cancel") { dismiss() }.buttonStyle(DeckButton()).keyboardShortcut(.cancelAction)
                    Button(ask.button) { dismiss(); ask.run() }.buttonStyle(DeckButton(kind: .go)).keyboardShortcut(.defaultAction)
                }
            }
        }
        .onExitCommand { dismiss() }
        .padding(24).frame(width: 440)
        .background(Theme.solidMuted).foregroundStyle(Theme.text).font(.system(size: 13)).tint(Theme.accent)
    }
}

// MARK: - Add account

struct AddAccountSheet: View {
    @Environment(DeckStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private enum Way { case code, token }
    private enum Phase: Equatable { case loading, code(DeviceFlow.Code), finishing, already(String), failed(String) }

    @State private var way: Way = AppInfo.clientID == nil && !AppInfo.isSnapshot ? .token : .code
    @State private var phase: Phase = .loading
    @State private var copied = false
    @State private var token = ""
    @State private var host = "github.com"
    @State private var problem: String?
    @State private var isChecking = false
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(store.signingIn.map { "Sign in to \($0.login) again" } ?? "Add a GitHub account").font(.system(size: 16, weight: .semibold)).padding(.bottom, 4)
            if way == .code { codeWay } else { tokenWay }
        }
        .padding(24).frame(width: 480)
        .background(Theme.solidMuted).foregroundStyle(Theme.text).font(.system(size: 13)).tint(Theme.accent)
        .onExitCommand { dismiss() }
        .onAppear { if let again = store.signingIn, again.host != "github.com" { way = .token; host = again.host } }
        .onDisappear { store.signingIn = nil }
        .task(id: "\(way)\(attempt)") { if AppInfo.isSnapshot { phase = .code(Self.sample) } else if way == .code { await runCode() } }
    }

    private static let sample = DeviceFlow.Code(userCode: "WDJB-MJHT", verificationURL: URL(string: "https://github.com/login/device")!, deviceCode: "", interval: 5, expiresAt: .distantFuture)

    // MARK: With a code

    @ViewBuilder private var codeWay: some View {
        Text("Enter this code at github.com/login/device. You sign in on GitHub, so Shipdeck never sees your password.")
            .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 20)

        let code: DeviceFlow.Code? = if case .code(let c) = phase { c } else { nil }
        HStack(spacing: 12) {
            Text(code?.userCode ?? "••••-••••").font(.system(size: 28, weight: .medium, design: .monospaced)).tracking(1.5).textSelection(.enabled)
                .foregroundStyle(code == nil ? Theme.secondary : Theme.text)
            Spacer()
            Button { copy(code?.userCode) } label: { HStack(spacing: 6) { IconView(icon: copied ? .check : .copy, size: 14); Text(copied ? "Copied" : "Copy") } }
                .buttonStyle(DeckButton()).disabled(code == nil)
        }
        .padding(.leading, 20).padding(.trailing, 14).padding(.vertical, 14)
        .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) }

        HStack(spacing: 8) {
            switch phase {
            case .loading: RunningIcon(size: 16); Text("Getting a code from GitHub.")
            case .code: RunningIcon(size: 16); Text("Waiting for GitHub. The code works for 15 minutes.")
            case .finishing: RunningIcon(size: 16); Text("Approved. Signing in.")
            case .already(let name):
                IconView(icon: .alert).foregroundStyle(Theme.amber)
                Text("\(name) is already in Shipdeck. Switch to your other account on GitHub, then get a new code.").foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Get New Code") { phase = .loading; attempt += 1 }.buttonStyle(DeckButton())
            case .failed(let why):
                IconView(icon: .alert).foregroundStyle(Theme.red)
                Text(why).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Get New Code") { phase = .loading; attempt += 1 }.buttonStyle(DeckButton())
            }
        }
        .foregroundStyle(Theme.secondary).padding(.top, 14).padding(.bottom, 18)

        if let again = store.signingIn {
            Text("If GitHub asks which account to use, pick \(again.login).").foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 16)
        } else if !store.accounts.isEmpty, !store.isDemo || AppInfo.isSnapshot {
            Text("To add another account, pick it when GitHub asks which one to use.").foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 16)
        }
        access
        HStack(spacing: 8) {
            Button("Use a Token…") { way = .token }.buttonStyle(DeckButton())
            Spacer()
            Button("Cancel") { dismiss() }.buttonStyle(DeckButton()).keyboardShortcut(.cancelAction)
            Button("Copy and Open GitHub") {
                copy(code?.userCode)
                if let code { NSWorkspace.shared.open(code.verificationURL) }
            }
            .buttonStyle(DeckButton(kind: .go)).disabled(code == nil).keyboardShortcut(.defaultAction)
        }
    }

    private var access: some View {
        Text("Shipdeck reads repositories, pull requests, Actions and settings. It changes something only when you press the button for it. The sign-in is kept in your Mac’s Keychain.")
            .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 16).hairline(.top).padding(.bottom, 20)
    }

    private func copy(_ text: String?) {
        guard let text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
    }

    private func runCode() async {
        guard let id = AppInfo.clientID else { return }
        let flow = DeviceFlow(clientID: id)
        // The browser is in front now, and macOS slows down apps behind it.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Waiting for the sign-in on GitHub")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        do {
            let code = try await flow.start()
            phase = .code(code)
            let token = try await flow.wait(for: code)
            phase = .finishing
            let added = try await store.add(token: token, host: "github.com")
            NSApp.activate()
            if added.wasHere { phase = .already(added.account.login) } else { dismiss() }
        } catch is CancellationError {
        } catch { phase = .failed(error.localizedDescription) }
    }

    // MARK: With a token

    @ViewBuilder private var tokenWay: some View {
        Text("Create a classic token on GitHub with the scopes repo, workflow and read:org, then paste it here. This also works for GitHub Enterprise Server.")
            .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 16)
        field("Server", TextField("github.com", text: $host))
        field("Token", SecureField("ghp_…", text: $token)).padding(.top, 10)
        if let problem {
            HStack(alignment: .top, spacing: 8) { IconView(icon: .alert).foregroundStyle(Theme.red); Text(problem).fixedSize(horizontal: false, vertical: true) }.padding(.top, 10)
        }
        Button("Create Token on GitHub") {
            if let url = URL(string: "https://\(server)/settings/tokens/new?scopes=repo,workflow,read:org&description=Shipdeck") { NSWorkspace.shared.open(url) }
        }
        .buttonStyle(.plain).foregroundStyle(Theme.accent).padding(.top, 10).padding(.bottom, 16)
        access
        HStack(spacing: 8) {
            if AppInfo.clientID != nil { Button("Use a Code") { way = .code }.buttonStyle(DeckButton()) }
            Spacer()
            Button("Cancel") { dismiss() }.buttonStyle(DeckButton()).keyboardShortcut(.cancelAction)
            Button(isChecking ? "Checking…" : "Add Account") { addToken() }.buttonStyle(DeckButton(kind: .go)).disabled(isChecking).keyboardShortcut(.defaultAction)
        }
    }

    private var server: String {
        let text = host.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "https://", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return text.isEmpty ? "github.com" : text
    }

    private func field(_ name: String, _ input: some View) -> some View {
        HStack(spacing: 10) {
            Text(name).frame(width: 52, alignment: .leading)
            input.textFieldStyle(.plain).labelsHidden().padding(.horizontal, 10).frame(height: 30)
                .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
        }
    }

    private func addToken() {
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else { problem = "Paste a token first."; return }
        problem = nil
        isChecking = true
        Task {
            defer { isChecking = false }
            do { try await store.add(token: secret, host: server); dismiss() }
            catch GitHubError.signedOut { problem = "GitHub does not accept this token. Check that all of it was copied and that it has not expired." }
            catch { problem = error.localizedDescription }
        }
    }
}

// MARK: - First launch

struct Welcome: View {
    @Environment(DeckStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112).padding(.bottom, 18).accessibilityHidden(true)
            Text("Every repo, pull request and build in one window").font(.system(size: 24, weight: .semibold)).multilineTextAlignment(.center)
            Text("Add a GitHub account and Shipdeck keeps the picture live.").font(.system(size: 14)).foregroundStyle(Theme.secondary).padding(.top, 8).padding(.bottom, 24)
            HStack(spacing: 8) {
                Button("Add Account…") { store.isAddingAccount = true }.buttonStyle(DeckButton(kind: .go)).keyboardShortcut(.defaultAction)
                Button("Look Around with Sample Data") { withAnimation { SampleData.fill(store, now: Date()) } }.buttonStyle(DeckButton())
            }
        }
        .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
