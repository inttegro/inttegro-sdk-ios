import PassKit
@preconcurrency import StripeApplePay
@preconcurrency import StripeCore
@preconcurrency import StripePayments
@preconcurrency import StripePaymentsUI
@preconcurrency import StripePaymentSheet
import SwiftUI

extension PaymentSheet {
    /// Forward incoming URLs here when your app receives them through a delegate.
    /// SwiftUI presentations also handle these URLs through onOpenURL.
    @discardableResult
    public static func handleStripeReturn(_ url: URL) -> Bool {
        guard let expected = NativeStripe.returnURL, url.scheme == URL(string: expected)?.scheme,
              url.host == "stripe-return" else { return false }
        return StripeAPI.handleURLCallback(with: url)
    }
}

// Capture the actual sheet's presenter, including in multi-window host apps.
struct StripePresentationAnchor: UIViewControllerRepresentable {
    let stripe: NativeStripe
    func makeUIViewController(context: Context) -> UIViewController {
        let anchor = UIViewController()
        stripe.anchor = anchor
        return anchor
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {
        stripe.anchor = controller
    }
}

@MainActor
final class NativeStripe: NSObject, ObservableObject, STPAuthenticationContext, ApplePayContextDelegate {
    private typealias Sheet = StripePaymentSheet.PaymentSheet
    private static var authenticating = false
    weak var anchor: UIViewController?
    @Published private var params: STPPaymentMethodParams?
    private var appleAttempt: StripeAttempt?
    private var appleCompletion: CheckedContinuation<StripeCollectionResult, Never>?
    private var appleContext: STPApplePayContext?

    static var returnURL: String? {
        guard let id = Bundle.main.bundleIdentifier?.lowercased() else { return nil }
        return "inttegro-\(id)://stripe-return"
    }

    var hasCard: Bool { params != nil }
    func clearCard() { params = nil }

    var cardInput: some View {
        STPPaymentCardTextField.Representable(paymentMethodParams: Binding(
            get: { self.params }, set: { self.params = $0 }
        ))
        .frame(maxWidth: .infinity, minHeight: 52)
    }

    func authenticationPresentingViewController() -> UIViewController {
        var controller = anchor ?? UIViewController()
        while let parent = controller.parent { controller = parent }
        return controller
    }

    func appleRequest(_ session: PaymentSheetSession) -> PKPaymentRequest? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "InttegroApplePayMerchantID") as? String,
              id.hasPrefix("merchant."),
              let country = Bundle.main.object(forInfoDictionaryKey: "InttegroMerchantCountryCode") as? String,
              country.range(of: "^[A-Z]{2}$", options: .regularExpression) != nil else { return nil }
        let currency = session.amount.currency.uppercased()
        let request = StripeAPI.paymentRequest(withMerchantIdentifier: id, country: country, currency: currency)
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        let amount = NSDecimalNumber(value: session.amount.value)
            .multiplying(byPowerOf10: Int16(-formatter.maximumFractionDigits))
        request.paymentSummaryItems = [PKPaymentSummaryItem(label: session.merchant.displayName, amount: amount)]
        return request
    }

    func collect(_ attempt: StripeAttempt) async -> StripeCollectionResult {
        guard let account = attempt.method.stripe, let type = attempt.method.stripeType,
              let url = Self.returnURL, anchor?.view.window != nil else { return .failed }
        let client = STPAPIClient(publishableKey: account.publishableKey)
        client.stripeAccount = account.accountID
        let session = attempt.session
        if attempt.wallet {
            guard let request = appleRequest(session), let context = STPApplePayContext(paymentRequest: request, delegate: self)
            else { return .failed }
            context.apiClient = client
            appleContext = context
            appleAttempt = attempt
            return await withCheckedContinuation { completion in
                appleCompletion = completion
                context.presentApplePay(from: anchor?.view.window)
            }
        }
        if attempt.method.source == .saved || type == "card" {
            do {
                let reference: String
                if attempt.method.source == .saved {
                    reference = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
                } else {
                    guard let params else { return .failed }
                    reference = try await withCheckedThrowingContinuation { completion in
                        client.createPaymentMethod(with: params) { method, _ in
                            if let id = method?.stripeId { completion.resume(returning: id) }
                            else { completion.resume(throwing: PaymentSheetError.checkoutUnavailable) }
                        }
                    }
                    clearCard()
                }
                guard let secret = try await attempt.submit(reference, returnURL: url) else { return .completed }
                // Stripe exposes a shared handler for custom card collection. Serialize SDK
                // authentications and restore the host's client as soon as the challenge ends.
                guard !Self.authenticating else { return .failed }
                Self.authenticating = true
                let handler = STPPaymentHandler.shared()
                let previous = handler.apiClient
                handler.apiClient = client
                defer {
                    handler.apiClient = previous
                    Self.authenticating = false
                }
                return await withCheckedContinuation { completion in
                    handler.handleNextAction(paymentIntentClientSecret: secret, authenticationContext: self, returnURL: url) {
                        status, _, _ in
                        completion.resume(returning: status == .succeeded ? .completed : status == .canceled ? .canceled : .failed)
                    }
                }
            } catch { return .failed }
        }

        // Stripe owns the selected method's native form and any bank authorization.
        // Never allow dynamic methods to substitute a different choice.
        var config = Sheet.Configuration()
        config.apiClient = client
        config.merchantDisplayName = session.merchant.displayName
        config.returnURL = url
        config.allowsDelayedPaymentMethods = true
        if type != "link" { config.link.display = .never }
        let intent = Sheet.IntentConfiguration(
            mode: .payment(amount: session.amount.value, currency: session.amount.currency.lowercased(), captureMethod: .automatic),
            allowedPaymentMethodTypes: [type],
            confirmationTokenConfirmHandler: { token in
                guard let secret = try await attempt.submit(token.stripeId, returnURL: url) else {
                    throw PaymentSheetError.checkoutUnavailable
                }
                return secret
            }
        )
        let sheet = Sheet(intentConfiguration: intent, configuration: config)
        switch await sheet.present(from: authenticationPresentingViewController()) {
        case .completed: return .completed
        case .canceled: return .canceled
        case .failed: return .failed
        }
    }

    func applePayContext(_ context: STPApplePayContext, didCreatePaymentMethod paymentMethod: StripeAPI.PaymentMethod,
                         paymentInformation: PKPayment) async throws -> String {
        guard context === appleContext, let url = Self.returnURL,
              let secret = try await appleAttempt?.submit(paymentMethod.id, returnURL: url)
        else { throw PaymentSheetError.checkoutUnavailable }
        return secret
    }

    func applePayContext(_ context: STPApplePayContext, didCompleteWith status: STPApplePayContext.PaymentStatus,
                         error: Error?) {
        guard context === appleContext else { return }
        appleCompletion?.resume(returning: status == .success ? .completed : status == .userCancellation ? .canceled : .failed)
        appleCompletion = nil
        appleContext = nil
        appleAttempt = nil
    }
}
