import BijeKit
import SwiftUI

extension View {
    /// « Impossible » alert showing `message` while it is non-nil (cleared on OK).
    func errorAlert(_ message: Binding<String?>) -> some View {
        alert("Impossible", isPresented: Binding(get: { message.wrappedValue != nil },
                                                 set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

/// Runs a server action; a failure lands in `error` as the user-facing French message
/// (shown by `errorAlert`).
@MainActor
func run(reportingTo error: Binding<String?>, _ action: @escaping @MainActor () async throws -> Void) {
    Task { @MainActor in
        do { try await action() } catch let failure { error.wrappedValue = UserFacingError.message(for: failure) }
    }
}
