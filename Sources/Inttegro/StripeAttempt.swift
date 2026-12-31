import Foundation

enum StripeCollectionResult { case completed, canceled, failed }

@MainActor
final class StripeAttempt {
    let session: PaymentSheetSession
    let method: PaymentSheetSession.PaymentMethod
    let wallet: Bool
    private let checkout: CheckoutPaymentSheetAdapter
    private(set) var submitted = false

    init(session: PaymentSheetSession, method: PaymentSheetSession.PaymentMethod,
         wallet: Bool, checkout: CheckoutPaymentSheetAdapter) {
        self.session = session
        self.method = method
        self.wallet = wallet
        self.checkout = checkout
    }

    func submit(_ reference: String?, returnURL: String) async throws -> String? {
        guard !submitted else { throw PaymentSheetError.checkoutUnavailable }
        submitted = true
        return try await checkout.submitStripe(
            session: session, method: method, reference: reference, returnURL: returnURL,
            requiresSecret: wallet || reference?.hasPrefix("ctoken_") == true
        )
    }
}
