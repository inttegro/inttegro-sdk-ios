# Get started with Checkout

Create a finalized Order on your backend, hand its public ID to iOS, and present
Inttegro's native payment sheet.

## Before you begin

Your backend owns merchant authentication and Order creation. Never return an
Inttegro API key to the application. The value passed to
``PaymentSheetConfiguration/init(orderID:title:returnURL:appearance:telemetry:features:)``
is the public Order ID for Checkout, not a merchant credential.

Add the Inttegro package to your application, link the `Inttegro` product, and
import the module:

```swift
import Inttegro
```

## Configure app returns and Apple Pay

Use Swift 6.1 or later and target iOS 16 or later. Register the URL scheme
`inttegro-<lowercase-bundle-id>` in the target's URL Types. For the bundle ID
`org.example.Store`, register `inttegro-org.example.store`. Keep the merchant's
`returnURL` separate from this callback.

SwiftUI handles payment returns in the sheet. In UIKit, give each incoming app
or scene URL to ``PaymentSheet/handleStripeReturn(_:)`` before normal routing.
Stop routing when the method returns `true`.

For Apple Pay, enable the capability and configure the merchant ID with Stripe.
In `Info.plist` set `InttegroApplePayMerchantID` to that ID and
`InttegroMerchantCountryCode` to the merchant's uppercase two-letter country
code. The order must accept cards and the device needs an eligible wallet card.

## Create configuration

Construct configuration as close as practical to presentation. The initializer
rejects empty Order IDs, malformed return URLs, invalid color values, unsupported
corner radii, and malformed W3C trace context before UI appears.

```swift
let configuration = try PaymentSheetConfiguration(
    orderID: checkout.orderID,
    returnURL: URL(string: "merchant-app://inttegro-return"),
    appearance: .init(primaryColor: "#0C4A3E"),
    features: .init(
        showLineItems: true,
        showInvoiceDownload: true,
        showReceiptDownload: true
    )
)
```

Feature options affect presentation only. Amount, currency, merchant identity,
line-item totals, saved payment methods, and shipping details remain controlled
by Checkout.

For a Buy link, initialize the same sheet using just the public Purchase
Intent ID.

```swift
let configuration = try PaymentSheetConfiguration(
    purchaseIntentID: buyLink.purchaseIntentID
)
```

On **Continue**, the SDK prepares a finalized Order from the payer's choices
before resolving payment methods. The payer can still leave without submitting
payment. **Pay** starts the payment attempt.

## Present from SwiftUI

Keep presentation state in the host view and handle the terminal result once.

```swift
struct CheckoutButton: View {
    @State private var isPresentingPayment = false
    let configuration: PaymentSheetConfiguration

    var body: some View {
        Button("Pay") {
            isPresentingPayment = true
        }
        .inttegroPaymentSheet(
            isPresented: $isPresentingPayment,
            configuration: configuration
        ) { result in
            handle(result)
        }
    }
}
```

## Present from UIKit

Keep the sheet alive until its completion callback runs:

```swift
let sheet = PaymentSheet(configuration: configuration)
self.paymentSheet = sheet

sheet.present(from: self) { [weak self] result in
    self?.paymentSheet = nil
    self?.handle(result)
}
```

Recoverable failures, confirmation codes, and provider authorization remain
inside the native sheet. The callback runs only for completion, customer
cancellation, or a terminal SDK failure.

## Verify before fulfillment

When the result is `.completed`, send the Order ID to your backend and retrieve
the owner-scoped Order with server credentials. Fulfill only when that
authoritative resource reports the expected successful payment state. This
protects fulfillment from a modified application, stale callback, or replayed
client result.
