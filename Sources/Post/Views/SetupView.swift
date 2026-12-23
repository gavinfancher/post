import PostKit
import SwiftUI

/// First run: bring your own Google OAuth client, then add an account. Or look around in the demo.
struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var clientId = ""
    @State private var clientSecret = ""
    @State private var error: String?
    /// Opens the "your own Google client" step when post has a built-in one.
    @State private var ownClient = false
    private let builtIn = OAuthClientConfig.bundled()
    /// With a built-in client and no wish for your own, setup is one button.
    private var simple: Bool { builtIn != nil && !ownClient && (model.oauthConfig == nil || model.oauthConfig == builtIn) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 14) {
                    PixelArt(rows: PixelArt.envelope, size: 44)
                    Text("post").font(.system(size: 28, weight: .semibold)).foregroundStyle(Theme.text)
                    Text("A quiet Gmail client that talks to Google and nobody else. No servers in between, mail kept on this Mac is encrypted, remote images and trackers blocked until you say otherwise.")
                        .font(.system(size: 14)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }

                if let e = model.prefs.fileError {
                    Notice(tone: .danger, symbol: "exclamationmark.triangle",
                           text: "post can't read your settings, so your accounts aren't here. \(e)") { EmptyView() }
                }

                if !simple {
                step(1, "Make your own Google OAuth client", done: model.oauthConfig != nil && model.oauthConfig != builtIn) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("post doesn't ship with a Google client of its own, so no developer can ever see your mail or revoke your access. You make one in your own Google Cloud project; it takes about five minutes and is free.")
                            .fixedSize(horizontal: false, vertical: true)
                        VStack(alignment: .leading, spacing: 4) {
                            bullet("Create a project at console.cloud.google.com and enable the Gmail API.")
                            bullet("OAuth consent screen: External, add yourself as a test user.")
                            bullet("Credentials → Create OAuth client ID → Desktop app.")
                            bullet("Paste its client ID and secret here. They're kept in your keychain.")
                        }
                        HStack(spacing: 10) {
                            Link("Open Google Cloud console", destination: URL(string: "https://console.cloud.google.com/apis/credentials")!)
                                .font(.system(size: 12.5, weight: .medium))
                            Text("·").foregroundStyle(Theme.faint)
                            Text("docs/google-setup.md has every step").font(.system(size: 12.5)).foregroundStyle(Theme.faint)
                        }
                        if model.oauthConfig == nil || model.oauthConfig == builtIn {
                            VStack(spacing: 8) {
                                TextField("Client ID (….apps.googleusercontent.com)", text: $clientId)
                                SecureField("Client secret", text: $clientSecret)
                            }
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13))
                            .padding(.top, 4)
                            Button("Save client") { saveClient() }
                                .buttonStyle(QuietButtonStyle(prominent: true))
                                .disabled(clientId.isEmpty || clientSecret.isEmpty)
                        } else {
                            HStack {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok)
                                Text(model.oauthConfig!.clientId).font(Theme.mono(11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button("Change") { OAuthClientConfig.remove(); model.oauthConfig = builtIn }.buttonStyle(QuietButtonStyle())
                            }
                        }
                    }
                }

                }

                step(simple ? 1 : 2, "Choose how much mail to load", done: false) {
                    @Bindable var prefs = model.prefs
                    VStack(alignment: .leading, spacing: 10) {
                        Text("After you sign in, post downloads your recent mail in the background, newest first, so it opens at once. Anything older loads as you scroll. It's encrypted on this Mac, and you can change this in Settings › Storage.")
                            .fixedSize(horizontal: false, vertical: true)
                        Segmented(options: LoadPeriod.choices, selection: $prefs.cacheLoadDays)
                            .fixedSize()
                    }
                }

                step(simple ? 2 : 3, simple ? "Sign in to Gmail" : "Add your Gmail account", done: model.hasAccounts) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Your browser opens Google's sign-in page. post asks to read, send and organize your mail, and to manage your Gmail filters (that's how rules run; untick it if you don't want rules). It can move mail to Trash but can't delete it for good, and it can't see your contacts.")
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            GoogleButton(waiting: model.signingIn) { model.signIn() }
                            .disabled(model.oauthConfig == nil || model.signingIn)
                            if model.signingIn {
                                ProgressView().controlSize(.small)
                                Button("Cancel") { model.cancelSignIn() }.buttonStyle(QuietButtonStyle())
                            }
                        }
                    }
                }

                if builtIn != nil {
                    Button(ownClient ? "Use post's built-in Google client" : "Use your own Google Cloud client instead…") {
                        ownClient.toggle()
                        if !ownClient, OAuthClientConfig.load() == nil { model.oauthConfig = builtIn }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.faint)
                }

                if let e = error ?? model.signInError {
                    Notice(tone: .danger, symbol: "exclamationmark.triangle", text: e) { EmptyView() }
                }

                Rectangle().fill(Theme.border).frame(height: 1)
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Just looking?").font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text)
                        Text("The demo has two made-up accounts and runs entirely offline.").font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button("Explore the demo") { Task { await model.startDemo() } }.buttonStyle(QuietButtonStyle())
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.ink)
            .padding(40)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.bg)
    }

    private func step<C: View>(_ n: Int, _ title: String, done: Bool, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(done ? Theme.accent : Theme.panel2)
                Circle().strokeBorder(done ? .clear : Theme.border, lineWidth: 1)
                if done { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.accentInk) }
                else { Text("\(n)").font(Theme.mono(12, .semibold)).foregroundStyle(Theme.muted) }
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                content()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Theme.border, lineWidth: 1))
    }

    private func bullet(_ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("–").foregroundStyle(Theme.faint)
            Text(s).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func saveClient() {
        let c = OAuthClientConfig(clientId: clientId, clientSecret: clientSecret)
        guard c.looksValid else {
            error = c.clientSecret.isEmpty
                ? "Paste the client secret too."
                : "That client ID doesn't look right. It's numbers, a dash, letters, then .apps.googleusercontent.com (no https://)."
            return
        }
        do {
            try model.saveOAuthConfig(c)
            error = nil
            clientSecret = ""
        } catch { self.error = error.localizedDescription }
    }
}
