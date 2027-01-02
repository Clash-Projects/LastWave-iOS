import SwiftUI

/// Loads once, then shows the content, a spinner, or an error with a retry button.
struct LoadingView<Value: Sendable, Content: View>: View {
    let load: @Sendable () async throws -> Value
    @ViewBuilder let content: (Value) -> Content

    @State private var result: Result<Value, any Error>?
    @State private var attempt = 0

    var body: some View {
        Group {
            switch result {
            case nil:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .success(let value):
                content(value)
            case .failure(let error):
                ContentUnavailableView {
                    Label("Couldn't Load This", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(Self.friendly(error))
                } actions: {
                    Button("Try Again") {
                        result = nil
                        attempt += 1
                    }
                    .secondaryAction()
                }
            }
        }
        .task(id: attempt) {
            if case .success = result { return }
            do {
                result = .success(try await load())
            } catch {
                if !Task.isCancelled { result = .failure(error) }
            }
        }
    }

    /// Raw URLError text ("A TLS error caused the secure connection to
    /// fail") tells the listener nothing they can act on.
    static func friendly(_ error: any Error) -> String {
        guard let urlError = error as? URLError else { return error.localizedDescription }
        return switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            "You appear to be offline. Check your connection and try again."
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
             .clientCertificateRejected, .clientCertificateRequired:
            "A secure connection could not be made. This is usually the network — try again, or switch Wi-Fi/mobile data."
        case .timedOut:
            "The connection timed out. Try again."
        default:
            error.localizedDescription
        }
    }
}
