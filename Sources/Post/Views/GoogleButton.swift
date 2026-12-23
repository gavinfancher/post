import AppKit
import SwiftUI

/// "Sign in with Google" in post's own colors: the G is one color, like the words next to it.
///
/// Google's branding rules want the G in its four colors on a neutral button, and check for that when an
/// app asks to be verified. Before submitting post for that, this has to change.
/// https://developers.google.com/identity/branding-guidelines
struct GoogleButton: View {
    var waiting = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(nsImage: Self.logo).renderingMode(.template).resizable().frame(width: 14, height: 14).accessibilityHidden(true)
                Text(waiting ? "Waiting for your browser…" : "Sign in with Google").lineLimit(1).fixedSize()
            }
        }
        .buttonStyle(QuietButtonStyle(prominent: true))
    }

    private static let logo = NSImage(data: Data("""
    <svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 48 48">
    <path d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"/>
    <path d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/>
    <path d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/>
    <path d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/>
    </svg>
    """.utf8)) ?? NSImage()
}
