# Setting up your own Google OAuth client

post has no Google client of its own and no server. You make a client in your own Google Cloud
project, so the only parties involved are you and Google. It's free and takes about five minutes.

1. **Make a project.** Go to <https://console.cloud.google.com>, open the project picker and choose
   **New project**. Any name works (`post-mail`).
2. **Turn on the Gmail API.** APIs & Services → Library → search "Gmail API" → **Enable**.
3. **Set up the consent screen.** APIs & Services → OAuth consent screen (Google Auth Platform →
   Branding / Audience in the newer console):
   - User type: **External**.
   - App name: `post`. Your own email for support and developer contact.
   - Audience → **Test users** → add every Gmail address you'll use in post.
   - Leave the app in **Testing**. You don't need to publish it or go through verification for
     your own accounts.
4. **Add the scopes** (Data access → Add or remove scopes; paste them under "Manually add scopes"):
   - `https://www.googleapis.com/auth/gmail.modify`: read, send, label and move mail to Trash.
     It can't delete mail for good or read contacts.
   - `https://www.googleapis.com/auth/gmail.settings.basic`: Gmail's filters, which is how post's
     rules run. Optional: untick it at sign-in and everything but rules still works.
5. **Make the client.** APIs & Services → Credentials → **Create credentials → OAuth client ID** →
   Application type **Desktop app** → name it `post` → Create.
6. Copy the **Client ID** and **Client secret** into post's setup screen. post keeps them in your
   login keychain (item "post: oauth-client").

## Things to know

- **Refresh tokens in Testing mode expire after 7 days.** Google does this for apps whose
  consent screen is in Testing with an External user type. When it happens post says it lost the
  account's sign-in; remove the account and add it again. Publishing the app "In production" (it's
  only you who'll use it, so Google won't ask for verification as long as you stay under 100 users
  and accept the "unverified app" warning) removes the 7-day limit.
- Google labels Desktop-app secrets "not confidential". post treats it as a secret anyway.
- Sign-in happens in your own browser, never a web view in post. Google redirects back to
  `http://127.0.0.1:<random port>`, which post listens on only for that moment and only on loopback.
- To cut post off from an account at any time: <https://myaccount.google.com/permissions>.
  Removing an account in post's Settings also revokes the token at Google.
